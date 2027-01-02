#!/bin/sh
# Turns on .githooks/pre-commit (the secret scan) for this clone; all its worktrees share it.
# It adds one file beside the hooks that are already there. Do not set core.hooksPath instead: git then ignores
# every other hook in .git/hooks, such as a commit-msg guard.
# exit: 0 installed or already there, 1 the hooks folder or the pre-commit hook is not ours to change.
set -eu
cd "$(dirname "$0")/.."
hooks=$(git rev-parse --path-format=absolute --git-path hooks)
case "$hooks/" in
  "$(git rev-parse --path-format=absolute --git-common-dir)"/*) ;;
  *) echo "install-git-hook: hooks live outside this clone ($hooks) and may serve other repositories, so nothing
  was installed; add a call to .githooks/pre-commit there yourself" >&2; exit 1 ;;
esac
hook=$hooks/pre-commit
mark='# TriQ secret scan'
# A link may lead out of the clone, even a broken one.
if [ -L "$hook" ] || { [ -e "$hook" ] && ! grep -qF "$mark" "$hook"; }; then
  echo "install-git-hook: $hook exists and is not ours; add a call to .githooks/pre-commit to it" >&2
  exit 1
fi
mkdir -p "$(dirname "$hook")"
# A branch from before the scan has no .githooks/pre-commit: then there is nothing to run.
cat > "$hook" <<EOF
#!/bin/sh
$mark: runs the checkout's own .githooks/pre-commit. Written by Scripts/install-git-hook.sh.
hook="\$(git rev-parse --show-toplevel)/.githooks/pre-commit"
[ ! -x "\$hook" ] || exec "\$hook"
EOF
chmod +x "$hook"
echo "install-git-hook: secret scan before each commit is on"
