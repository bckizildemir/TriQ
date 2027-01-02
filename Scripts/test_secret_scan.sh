#!/usr/bin/env bash
# Proves Scripts/secret-scan.sh and the hook fail on a fake key and pass without it, in a throwaway repo.
# The fake key is built at run time, so no file in this repository holds one.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$tmp/Scripts" "$tmp/.githooks"
cp "$root/.gitleaks.toml" "$root/.gitleaks-own.toml" "$tmp/"
cp "$root/Scripts/secret-scan.sh" "$root/Scripts/install-git-hook.sh" "$tmp/Scripts/"
cp "$root/.githooks/pre-commit" "$tmp/.githooks/"
cd "$tmp"
git init -q
git config user.email test@example.invalid
git config user.name test
printf '#!/bin/sh\ntouch commit-msg-ran\n' > .git/hooks/commit-msg
chmod +x .git/hooks/commit-msg
Scripts/install-git-hook.sh >/dev/null
Scripts/install-git-hook.sh >/dev/null || { echo "FAIL: a second install was refused" >&2; exit 1; }
echo commit-msg-ran >> .git/info/exclude
git add -A
git commit -qm base

fake="AIza$(printf 'fAkE0123456789-_qRsTuVwXyZbCdEfGhJ')X"
fail() { echo "FAIL: $1" >&2; exit 1; }
# The two shapes the repo holds keys in (the default gitleaks rule misses the plist one), and an inline opt-out.
for line in "<string>$fake</string>" "API_KEY = $fake" "API_KEY = $fake // gitleaks:allow"; do
  echo "$line" > leak.txt
  git add leak.txt
  if out=$(git commit -qm leak 2>&1); then fail "the hook let a fake key through: ${line%%AIza*}"; fi
  [[ "$out" == *leaks\ found* ]] || fail "the hook failed for another reason: $out"
  [[ "$out" != *"$fake"* ]] || fail "the output shows the key"
  git commit -qm leak --no-verify
  if out=$(Scripts/secret-scan.sh 2>&1); then fail "the history scan passed a fake key"; fi
  [[ "$out" == *leaks\ found* && "$out" != *"$fake"* ]] || fail "history scan: wrong failure or key shown"
  git reset -q --hard HEAD~1
done
# The other kinds Documentation/API_KEY_SETUP.md names, bare, as they look in a note or a log.
body=q7Rk2Zt9Xw4Lm8Vb3Nc6Hd1Jf5Gs0PyTuAeQiWoKx7Rz2Mt9Bw4Cv8N
hex=3f9a1c7e5b2d8046f1e3a9c5b7d2086e
for token in "gsk_${body:0:52}" "sk-or-v1-$hex$hex" "phx_${body:0:47}" "phc_${body:0:43}" \
  "https://$hex@o1234567.ingest.de.sentry.io/4507123456" "sntryu_$hex$hex" \
  "GOCSPX-${body:0:28}" "1//0${body:0:50}" "Authorization: Bearer ya29.${body:0:50}"; do
  echo "$token" > leak.txt
  git add leak.txt
  if out=$(git commit -qm leak 2>&1); then fail "the hook let a fake token through: ${token:0:8}"; fi
  [[ "$out" == *leaks\ found* && "$out" != *"$token"* ]] || fail "wrong failure or token shown: ${token:0:8}"
  git reset -q --hard
done
# A file the default rules skip.
echo "{ \"x\": \"$fake\" }" > package-lock.json
git add package-lock.json
if out=$(git commit -qm leak 2>&1); then fail "the hook let a fake key through in package-lock.json"; fi
[[ "$out" != *"$fake"* ]] || fail "the output shows the key"
git reset -q --hard
# A commit message and a file name: no hook sees them, the history scan does.
git commit -q --allow-empty --no-verify -m "use $fake"
if out=$(Scripts/secret-scan.sh 2>&1); then fail "the history scan passed a key in a commit message"; fi
[[ "$out" == *leaks\ found* && "$out" != *"$fake"* ]] || fail "message scan: wrong failure or key shown"
git reset -q --hard HEAD~1
echo x > "$fake.txt"; git add -A; git commit -qm name --no-verify
if out=$(Scripts/secret-scan.sh 2>&1); then fail "the history scan passed a key in a file name"; fi
[[ "$out" != *"$fake"* ]] || fail "name scan: key shown"
git reset -q --hard HEAD~1
# The name and the contents hold a key: the report of the contents must not print the name.
echo "API_KEY = $fake" > "$fake.txt"; git add -A
if out=$(git commit -qm name 2>&1); then fail "the hook passed a key in a file name"; fi
[[ "$out" != *"$fake"* ]] || fail "hook: the file name shows the key"
git commit -qm name --no-verify
if out=$(Scripts/secret-scan.sh 2>&1); then fail "the history scan passed a key in a file name and its contents"; fi
[[ "$out" != *"$fake"* ]] || fail "history scan: the file name shows the key"
git reset -q --hard HEAD~1
# A key that enters only through a merge conflict resolution.
main=$(git symbolic-ref --short HEAD)
git checkout -qb side; echo side > c.txt; git add c.txt; git commit -qm side >/dev/null 2>&1
git checkout -q "$main"; echo main > c.txt; git add c.txt; git commit -qm main >/dev/null 2>&1
git merge -q side >/dev/null 2>&1 && fail "the merge did not conflict"
echo "API_KEY = $fake" > c.txt; git add c.txt; git commit -qm merge --no-verify
if out=$(Scripts/secret-scan.sh 2>&1); then fail "the history scan passed a key added in a merge"; fi
[[ "$out" == *leaks\ found* && "$out" != *"$fake"* ]] || fail "merge scan: wrong failure or key shown"
git reset -q --hard HEAD~1

# A file name that only the merge commit adds.
git checkout -qb side2; echo s > s.txt; git add s.txt; git commit -qm side2 >/dev/null 2>&1
git checkout -q "$main"; echo m > m.txt; git add m.txt; git commit -qm main2 >/dev/null 2>&1
git merge -q --no-commit side2 >/dev/null 2>&1; echo x > "$fake.txt"; git add -A; git commit -qm merge2 --no-verify
if out=$(Scripts/secret-scan.sh 2>&1); then fail "the history scan passed a file name added in a merge"; fi
git reset -q --hard HEAD~1

echo clean > ok.txt
git add ok.txt
rm -f commit-msg-ran
git commit -qm clean >/dev/null 2>&1 || fail "the hook refused a clean commit"
[[ -e commit-msg-ran ]] || fail "installing the scan turned off the commit-msg hook that was there"
Scripts/secret-scan.sh >/dev/null 2>&1 || fail "the history scan failed a clean repo"
# A hook of someone else is never replaced.
echo "#!/bin/sh" > .git/hooks/pre-commit
Scripts/install-git-hook.sh >/dev/null 2>&1 && fail "the installer replaced another pre-commit hook"
# A pre-commit that is a link, even a broken one, may lead out of the clone.
rm .git/hooks/pre-commit; ln -s "$tmp/../outside-$$" .git/hooks/pre-commit
Scripts/install-git-hook.sh >/dev/null 2>&1 && fail "the installer wrote through a link"
[[ ! -e "$tmp/../outside-$$" ]] || fail "a file outside the clone was made"
# A hooks folder outside this clone serves other repositories too: leave it alone.
shared=$(mktemp -d)
git config core.hooksPath "$shared"
Scripts/install-git-hook.sh >/dev/null 2>&1 && fail "the installer wrote into a shared hooks folder"
[[ -z "$(ls "$shared")" ]] || fail "the shared hooks folder changed"
git config --unset core.hooksPath; rmdir "$shared"
echo "secret-scan tests: fake key refused by the hook and the history scan, clean repo passes"
