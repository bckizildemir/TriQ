#!/usr/bin/env bash
# Offline gate fixtures; no simulator, Firebase or GitHub calls.
set -euo pipefail

script_dir=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gate="$script_dir/evidence-gate.sh"
body="$tmp/body.md"
files="$tmp/files.json"
count=0

run() {
  local expected=$1 label=$2 input_files=$3 input_body=$4 result=0
  printf '%s\n' "$input_files" > "$files"
  printf '%s\n' "$input_body" > "$body"
  "$gate" --body-file "$body" --files-file "$files" > "$tmp/output" 2>&1 || result=$?
  if [[ "$result" -ne "$expected" ]]; then
    printf 'FAIL: %s (expected %s, got %s)\n' "$label" "$expected" "$result" >&2
    cat "$tmp/output" >&2
    exit 1
  fi
  count=$((count + 1))
}

pass=$'## Summary\nChanged app logic.\n\n## Verification\nResult: PASS\nEvidence: ~/verify-evidence/triq/2026-12-19-120000-a123/\n\n## Notes\nAdditional context'
skip=$'## Verification\nResult: not-needed\nReason: Documentation-only clarification.'
bare='["TTB/App/TTBApp.swift"]'

run 0 docs '["docs/feature-map.md"]' ''
run 0 boundary '["TTBish/App.swift","functions-old/index.js","docs/firestore.rules","storage.rules.md"]' ''
run 0 empty '[]' ''
run 0 app "$bare" "$pass"
run 0 function '["functions/share.js"]' "$pass"
run 0 firestore '["firestore.rules"]' "$pass"
run 0 storage '["storage.rules"]' "$skip"
run 0 mixed '["docs/feature-map.md", "functions/share.js"]' "$skip"
run 0 template-pass "$bare" $'## Verification\nResult: PASS\nEvidence: ~/verify-evidence/triq/sample/\nReason:'
run 0 template-not-needed "$bare" $'## Verification\nResult: not-needed\nEvidence:\nReason: Documentation-only clarification.'
run 1 duplicate-unused-field "$bare" "$skip"$'\nEvidence:\nEvidence:'
run 0 crlf "$bare" $'## Verification\r\nResult: not-needed\r\nReason: Test fixture.\r'
run 0 markdown "$bare" $'## Verification ##\n- Result: PASS\n- Evidence: \x60/Users/test/verify-evidence/triq/sample-01\x60'
run 0 commented-example "$bare" "$skip"$'\n<!--\nResult: PASS\nEvidence: example\n-->'
run 0 fenced-example "$bare" "$skip"$'\n~~~bash\nResult: FAIL\n~~~'
run 1 app-no-section "$bare" 'No verification'
run 1 function-no-section '["functions/share.js"]' ''
run 1 firestore-no-section '["firestore.rules"]' ''
run 1 storage-no-section '["storage.rules"]' ''
run 1 wrong-case "$bare" $'## Verification\nResult: pass\nEvidence: ~/verify-evidence/triq/sample/'
run 1 wrong-heading "$bare" $'### Verification\nResult: not-needed\nReason: Docs only'
run 1 empty-evidence "$bare" $'## Verification\nResult: PASS\nEvidence: \t '
run 1 wrong-evidence "$bare" $'## Verification\nResult: PASS\nEvidence: /tmp/unrelated'
run 1 root-only-evidence "$bare" $'## Verification\nResult: PASS\nEvidence: ~/verify-evidence/triq/'
run 1 placeholder-evidence "$bare" $'## Verification\nResult: PASS\nEvidence: ~/verify-evidence/triq/<run-folder>/'
run 1 wrong-section "$bare" $'## Verification\nResult: PASS\n## Notes\nEvidence: ~/verify-evidence/triq/sample/'
run 1 level-one-boundary "$bare" $'## Verification\nResult: not-needed\n# Notes\nReason: Docs only'
run 1 duplicate-section "$bare" "$skip"$'\n## Verification\nResult: PASS'
run 1 duplicate-result "$bare" "$skip"$'\nResult: FAIL'
run 1 incompatible-fields "$bare" "$skip"$'\nEvidence: ~/verify-evidence/triq/sample/'
run 1 blank-reason "$bare" $'## Verification\nResult: not-needed\nReason: \t '
run 1 placeholder-reason "$bare" $'## Verification\nResult: not-needed\nReason: <explain here>'
run 1 commented-out "$bare" $'<!--\n## Verification\nResult: not-needed\nReason: skipped\n-->'
run 1 fenced "$bare" $'\x60\x60\x60markdown\n## Verification\nResult: not-needed\nReason: sample\n\x60\x60\x60'
run 1 longer-fence "$bare" $'~~~~\n~~~\n## Verification\nResult: not-needed\nReason: sample\n~~~~'
run 2 invalid-json '{' "$pass"
run 2 invalid-root '{"path":"TTB/App.swift"}' "$pass"
run 2 invalid-entry '["docs/feature-map.md",null]' "$pass"
run 2 multiple-json '[] []' "$pass"

printf 'Evidence gate: %s fixture cases passed.\n' "$count"
