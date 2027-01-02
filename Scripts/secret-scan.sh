#!/usr/bin/env bash
# Secret scan with a pinned gitleaks. The pre-commit hook (.githooks/pre-commit) and the CI job `secrets` both run it.
#
# usage: Scripts/secret-scan.sh            every commit reachable from HEAD (CI)
#        Scripts/secret-scan.sh --staged   only what the next commit adds (hook)
# exit:  0 clean, 1 a finding, 2 gitleaks could not be installed.
#
# Values are always redacted. Config: .gitleaks.toml (default rules), then .gitleaks-own.toml. Known old findings: .gitleaksignore (fingerprints only).
# The first run downloads gitleaks into ~/.cache/triq-gitleaks/ and checks its sha256.
set -euo pipefail

version=8.30.1
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64)  platform=linux_x64;    sha=551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb ;;
  Darwin-arm64)  platform=darwin_arm64; sha=b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5 ;;
  Darwin-x86_64) platform=darwin_x64;   sha=dfe101a4db2255fc85120ac7f3d25e4342c3c20cf749f2c20a18081af1952709 ;;
  *) echo "secret-scan: no pinned gitleaks for $(uname -s) $(uname -m)" >&2; exit 2 ;;
esac

dir="${XDG_CACHE_HOME:-$HOME/.cache}/triq-gitleaks/$version-$platform"
if [[ ! -x "$dir/gitleaks" ]]; then
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  archive="gitleaks_${version}_${platform}.tar.gz"
  curl -sSfL -o "$tmp/$archive" "https://github.com/gitleaks/gitleaks/releases/download/v$version/$archive" \
    || { echo "secret-scan: could not download gitleaks $version (network?)" >&2; exit 2; }
  if command -v sha256sum >/dev/null; then got=$(sha256sum "$tmp/$archive"); else got=$(shasum -a 256 "$tmp/$archive"); fi
  [[ "${got%% *}" == "$sha" ]] || { echo "secret-scan: sha256 of $archive does not match the pin" >&2; exit 2; }
  tar -xzf "$tmp/$archive" -C "$tmp" gitleaks
  mkdir -p "$dir"
  mv "$tmp/gitleaks" "$dir/gitleaks"
fi

cd "$(git rev-parse --show-toplevel)"
case "${1:-}" in
  --staged) mode=(--pre-commit --staged) ;;
  # remerge: also read what a merge commit changed by hand (a conflict resolution), which git log -p hides.
  "")       mode=(--log-opts="--full-history --diff-merges=remerge HEAD") ;;
  *) echo "usage: Scripts/secret-scan.sh [--staged]" >&2; exit 2 ;;
esac
# A shallow clone would pass without reading the history.
if [[ -z "${1:-}" && "$(git rev-parse --is-shallow-repository)" == true ]]; then
  echo "secret-scan: shallow clone; fetch the full history first (git fetch --unshallow)" >&2
  exit 2
fi
# File names and commit messages are public too. First, because the passes below print the name of a file they refuse.
# -m: also the files a merge commit adds by hand.
if [[ "${1:-}" == --staged ]]; then
  names() { git diff --cached --name-only; }
else
  names() { git log -m --full-history --name-only --format='%H%n%B' HEAD; }
fi
if ! names | "$dir/gitleaks" stdin --config .gitleaks-own.toml --ignore-gitleaks-allow --redact --no-banner; then
  echo "secret-scan: a file name or a commit message holds a key" >&2
  exit 1
fi

status=0
for config in .gitleaks.toml .gitleaks-own.toml; do
  "$dir/gitleaks" git "${mode[@]}" --config "$config" --ignore-gitleaks-allow --redact --no-banner --verbose . || status=1
done
exit "$status"
