# evidence-run.sh - the evidence steps of a verify run. Sourced by vt.sh (TriQ) and vp.sh (Purrtine).
# Shared: keep both copies identical. The caller provides LOCK_DIR, REPO_ROOT, BUNDLE_ID, state, say,
# fail, need_run, next_evidence_name and cmd_doctor.
#
#   expect NAME --has TEXT [--missing TEXT]  read the app's tree (up to 8 s), record PASS or FAIL with a shot
#   mark NAME pass|fail|blocked [NOTE]       record what only an eye can judge, with a shot of the screen
#   finish                                   write and sign the evidence package; run it before cleanup

EVIDENCE_PY="$REPO_ROOT/Scripts/evidence.py"
VERIFY_BASE="${VERIFY_BASE:-main}"
CRASH_DIR="${VERIFY_CRASH_DIR:-$HOME/Library/Logs/DiagnosticReports}"

evidence_py() { python3 -I "$EVIDENCE_PY" "$@"; }
utc_now() { date -u '+%Y-%m-%dT%H:%M:%SZ'; }

evidence_started() { utc_now > "$LOCK_DIR/started_at"; }

# Name the code before the build, and again after it: an edit during the build would make the package
# speak for code that is not in the app. A run that cannot name its code still works for looking at the
# app; only `finish` refuses it.
evidence_name_code() {
  evidence_py code --repo "$REPO_ROOT" --base "origin/$VERIFY_BASE" > "$1" || { rm -f "$1"; return 1; }
}

evidence_before_build() {
  rm -f "$LOCK_DIR"/code.*
  git -C "$REPO_ROOT" fetch -q origin "$VERIFY_BASE" 2>/dev/null \
    || say "WARN could not fetch origin/$VERIFY_BASE; an old base can make the gate refuse this run"
  evidence_name_code "$LOCK_DIR/code.before" || say "WARN this run cannot name its code: no evidence package"
}

evidence_after_build() {
  [[ -s "$LOCK_DIR/code.before" ]] || return 0
  evidence_name_code "$LOCK_DIR/code.after" 2>/dev/null || return 0
  if cmp -s "$LOCK_DIR/code.before" "$LOCK_DIR/code.after"; then
    # Checks and crashes belong to the code that made them. A rebuild of the same code keeps them.
    if [[ -f "$LOCK_DIR/last_code" ]] && ! cmp -s "$LOCK_DIR/last_code" "$LOCK_DIR/code.after"; then
      if [[ -f "$(state evidence)/checks.jsonl" ]]; then
        mv "$(state evidence)/checks.jsonl" "$(state evidence)/checks-before-$(date '+%H%M%S').old"
        say "the code changed since the last build: its checks do not count any more, run them again"
      fi
      evidence_started
    fi
    cp "$LOCK_DIR/code.after" "$LOCK_DIR/last_code"
    mv "$LOCK_DIR/code.after" "$LOCK_DIR/code.json"
    utc_now > "$LOCK_DIR/built_at"
  else
    say "WARN the checkout changed during the build: no evidence package. Run build again"
  fi
}

# The app on the device is the one that gets checked, so remember which code was installed.
evidence_installed() {
  rm -f "$LOCK_DIR/installed_code"
  [[ ! -s "$LOCK_DIR/code.json" ]] || cp "$LOCK_DIR/code.json" "$LOCK_DIR/installed_code"
}

need_installed_build() {
  # A build without a name must not record checks: a later build would sign them for other code.
  { [[ -s "$LOCK_DIR/code.json" ]] && cmp -s "$LOCK_DIR/code.json" "$LOCK_DIR/installed_code"; } \
    || fail "the app on the device is not a build that names its code: run build, install and launch (ui, shot and tree still work)"
}

# axe waits on a hung app for over a minute: read the tree for 15 s at most.
read_tree() {
  local out="$1" pid i
  axe describe-ui --udid "$(state udid)" > "$out" 2>/dev/null &
  pid=$!
  for i in $(seq 1 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
  if kill -0 "$pid" 2>/dev/null; then
    { kill "$pid"; sleep 1; kill -9 "$pid"; } 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    return 1
  fi
  wait "$pid" 2>/dev/null
}

evidence_shot() {
  xcrun simctl io "$(state udid)" screenshot "$1" >/dev/null 2>&1 || fail "screenshot failed (run doctor)"
}

check_slug() { printf '%s' "$1" | LC_ALL=C tr -cs 'A-Za-z0-9' '-' | cut -c1-40 | sed 's/^-*//; s/-*$//'; }

cmd_expect() {
  need_run
  need_installed_build
  [[ $# -ge 3 ]] || fail "expect needs a name and at least one --has TEXT"
  local name="$1" folder slug tree shot i probe="$LOCK_DIR/probe.json"
  shift
  folder="$(state evidence)"; slug="$(check_slug "$name")"
  for i in 1 2 3 4; do
    if read_tree "$probe" && evidence_py expect --probe --folder "$LOCK_DIR" --tree probe.json "$@"; then break; fi
    sleep 2
  done
  shot="$(next_evidence_name "$folder" "${slug:-check}").png"; evidence_shot "$shot"
  # The verdict is read from the tree that is kept, not from the probe.
  tree="$(next_evidence_name "$folder" "${slug:-check}").json"
  read_tree "$tree" || { : > "$tree"; say "WARN the app did not answer; the check fails"; }
  evidence_py expect --folder "$folder" --name "$name" --tree "$(basename "$tree")" --shot "$(basename "$shot")" "$@"
}

cmd_mark() {
  need_run
  need_installed_build
  [[ $# -ge 2 ]] || fail "mark needs a name and pass, fail or blocked"
  local name="$1" result="$2" folder slug shot
  folder="$(state evidence)"; slug="$(check_slug "$name")"
  shot="$(next_evidence_name "$folder" "${slug:-check}").png"; evidence_shot "$shot"
  evidence_py mark --folder "$folder" --name "$name" --result "$result" --evidence "$(basename "$shot")" --note "${3:-}"
}

cmd_finish() {
  need_run
  [[ -s "$LOCK_DIR/code.json" && -s "$LOCK_DIR/built_at" ]] || fail "no build of this run names its code, so there is nothing to prove; run build"
  need_installed_build
  local udid app process running=no healthy=no crashes
  udid="$(state udid)"
  app="$(find "$LOCK_DIR/app" -maxdepth 1 -name '*.app' -print -quit)"
  process="$(basename "$app" .app)"
  if cmd_doctor; then healthy=yes; fi
  if xcrun simctl spawn "$udid" launchctl list 2>/dev/null \
      | awk -v b="UIKitApplication:$BUNDLE_ID" 'index($3, b) == 1 && $1 != "-" { found = 1 } END { exit !found }'; then
    running=yes
  fi
  # An app that runs but shows nothing is not healthy.
  read_tree "$LOCK_DIR/probe.json" && grep -q '"AXLabel" : "[^"]' "$LOCK_DIR/probe.json" || healthy=no
  crashes="$(find "$CRASH_DIR" -maxdepth 1 -name "$process-*.ips" -newer "$LOCK_DIR/started_at" -exec grep -l "$udid" {} + 2>/dev/null | wc -l | tr -d ' ' || true)"
  evidence_py pack --folder "$(state evidence)" --code-file "$LOCK_DIR/code.json" \
    --device "$(sed -n 's/^device=//p' "$(state evidence)/run.txt")" --os "$(state os)" --lang "$(state lang)" \
    --backend "$(state backend)" --started "$(state started_at)" --built "$(state built_at)" \
    --running "$running" --healthy "$healthy" --crashes "${crashes:-0}"
}
