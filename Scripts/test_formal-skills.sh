#!/bin/bash
# Tests Scripts/formal-skills.sh in a throwaway git repo with fake formal skills (no Java or TLC).
# Run: bash Scripts/test_formal-skills.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
failures=0

repo="${work}/repo"
mkdir -p "${repo}/Scripts" "${repo}/skills" "${repo}/src"
cp "${script_dir}/formal-skills.sh" "${repo}/Scripts/"
git -C "${repo}" init -q
git -C "${repo}" config user.email t@example.com
git -C "${repo}" config user.name test
echo one > "${repo}/src/covered.js"
echo one > "${repo}/src/other.js"
git -C "${repo}" add -A
git -C "${repo}" commit -qm base
base="$(git -C "${repo}" rev-parse HEAD)"

# skill NAME EXIT [TEXT] [SCRIPT]: a fake skill whose run.sh (or SCRIPT) prints TEXT and exits EXIT,
# covering src/covered.js, synced at the base commit.
skill() {
    local d="${repo}/skills/formal-$1"
    mkdir -p "${d}"
    printf '#!/bin/sh\necho "%s"\nexit %s\n' "${3:-checked}" "$2" > "${d}/${4:-run.sh}"
    printf '# covered\nsrc/covered.js\n' > "${d}/covered.txt"
    printf 'Sync commit: `%s` (test).\n' "${base}" > "${d}/SKILL.md"
}

# check NAME WANT_EXIT WANT_TEXT [ENV...]: run on the fake skills, compare exit and output.
check() {
    local name="$1" want_exit="$2" want_text="$3" out status
    shift 3
    out="$(cd "${repo}" && env FORMAL_SKILLS_DIR=skills GITHUB_ACTIONS= "$@" bash Scripts/formal-skills.sh 2>&1)"
    status=$?
    if [[ "${status}" -ne "${want_exit}" || "${out}" != *"${want_text}"* ]]; then
        printf 'FAIL %s: exit %s (want %s), output missing "%s":\n%s\n' \
            "${name}" "${status}" "${want_exit}" "${want_text}" "${out}"
        failures=$((failures + 1))
    else
        printf 'ok   %s\n' "${name}"
    fi
}

check "no skill is an error" 2 "no runnable check found"

skill a 0
skill b 0
check "every run.sh passes on a synced model" 0 "ok    formal-b"

skill b 3 "ANCHOR GONE: src/covered.js"
check "one failing run.sh fails the gate" 1 "FAIL  formal-b (exit 3"
check "a failure prints the run.sh output" 1 "ANCHOR GONE: src/covered.js"
skill b 0

echo two > "${repo}/src/other.js"; git -C "${repo}" commit -qam "other file"
check "a change to an uncovered file is not stale" 0 "ok    formal-a"

echo two > "${repo}/src/covered.js"; git -C "${repo}" commit -qam "covered file"
check "a covered change after the sync commit fails as STALE" 1 "STALE formal-a: covered code changed since sync commit"
check "STALE lists the commits" 1 "covered file"
check "STALE is an error annotation in CI" 1 "::error::formal-b: covered code changed" GITHUB_ACTIONS=true
check "FORMAL_STALE=warn makes it a warning" 0 "WARN  formal-a: covered code changed" FORMAL_STALE=warn

head="$(git -C "${repo}" rev-parse HEAD)"
for s in a b; do printf 'Sync commit: `%s` (test).\n' "${head}" > "${repo}/skills/formal-${s}/SKILL.md"; done
check "moving the sync commit forward clears STALE" 0 "ok    formal-b"

rm "${repo}/skills/formal-b/covered.txt"
check "a skill without covered.txt fails" 1 "FAIL  formal-b: no covered.txt"
printf 'src/gone.js\n' > "${repo}/skills/formal-b/covered.txt"
check "a covered file that is gone fails" 1 "FAIL  formal-b: covered file src/gone.js is gone"
printf 'src/covered.js\n' > "${repo}/skills/formal-b/covered.txt"
printf 'no sync line\n' > "${repo}/skills/formal-b/SKILL.md"
check "a skill without a sync commit fails" 1 "FAIL  formal-b: SKILL.md names no sync commit"
printf 'Sync commit: `%s` (test).\n' "${head}" > "${repo}/skills/formal-b/SKILL.md"

mkdir -p "${repo}/skills/formal-d"
printf '#!/bin/nosuchshell\nexit 0\n' > "${repo}/skills/formal-d/run.sh"
printf 'src/covered.js\n' > "${repo}/skills/formal-d/covered.txt"
printf 'Sync commit: `%s` (test).\n' "${head}" > "${repo}/skills/formal-d/SKILL.md"
check "a missing interpreter fails" 1 "FAIL  formal-d: nosuchshell not found"
rm -rf "${repo}/skills/formal-d"

skill e 0 checked check.sh
printf 'Sync commit: `%s` (test).\n' "${head}" > "${repo}/skills/formal-e/SKILL.md"
check "a check.sh without STATECHART is skipped, not failed" 0 "skip  formal-e: check.sh needs STATECHART"
skill e 1 "statechart ran" check.sh
printf 'Sync commit: `%s` (test).\n' "${head}" > "${repo}/skills/formal-e/SKILL.md"
check "a check.sh runs and gates once STATECHART is set" 1 "FAIL  formal-e (exit 1" STATECHART=/bin/true
printf 'Sync commit: `%s` (test).\n' "${base}" > "${repo}/skills/formal-e/SKILL.md"
check "a skipped check.sh is still checked for staleness" 1 "STALE formal-e"

if [[ "${failures}" -ne 0 ]]; then
    printf '%s case(s) failed\n' "${failures}"
    exit 1
fi
printf 'all formal-skills cases passed\n'
