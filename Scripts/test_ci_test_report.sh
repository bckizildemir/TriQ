#!/bin/bash
# Tests Scripts/ci-test-report.sh with a fake xcrun on PATH (no Xcode needed).
# Run: bash Scripts/test_ci_test_report.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin" "${work}/Run.xcresult"
cat > "${work}/bin/xcrun" <<'STUB'
#!/bin/bash
[[ "${FAKE_XCRESULT_FAIL:-}" == yes ]] && exit 1
printf '%s\n' "${FAKE_XCRESULT_SUMMARY}"
STUB
chmod +x "${work}/bin/xcrun"

failures=0
# check NAME SUMMARY_JSON LOG_TEXT EXPECTED... (each must appear in the output; a leading "!" means it must not)
check() {
    local name="$1" summary="$2" log_text="$3"; shift 3
    printf '%s\n' "${log_text}" > "${work}/test.log"
    local out status
    out="$(PATH="${work}/bin:${PATH}" FAKE_XCRESULT_SUMMARY="${summary}" FAKE_XCRESULT_FAIL="${FAKE_XCRESULT_FAIL:-}" \
        bash "${script_dir}/ci-test-report.sh" "${work}/Run.xcresult" "${work}/test.log" 2>&1)"
    status=$?
    local missing=""
    for want in "$@"; do
        if [[ "${want}" == '!'* ]]; then
            [[ "${out}" != *"${want#!}"* ]] || missing="${missing} [unexpected: ${want#!}]"
        else
            [[ "${out}" == *"${want}"* ]] || missing="${missing} [${want}]"
        fi
    done
    if [[ "${status}" -ne 0 || -n "${missing}" ]]; then
        printf 'FAIL %s: exit %s, missing:%s\n%s\n' "${name}" "${status}" "${missing}" "${out}"
        failures=$((failures + 1))
    else
        printf 'ok   %s\n' "${name}"
    fi
}

two_failures='{"result":"Failed","totalTestCount":5,"passedTests":3,"failedTests":2,"skippedTests":0,
 "testFailures":[{"testName":"stagingRefusesTheProductionProject()","targetName":"TTBTests","failureText":"Expectation failed: (problem → nil) == .stagingPointsAtProduction"},
                 {"testName":"testSave","targetName":"TTBTests","failureText":"XCTAssertEqual failed: 100% of 1, line one\nline two"}]}'
check "failing tests are listed with their messages" "${two_failures}" "Testing failed:" \
    "tests 5, passed 3, failed 2" \
    "FAIL stagingRefusesTheProductionProject() (TTBTests): Expectation failed" \
    "::error title=Test failed%3A testSave::XCTAssertEqual failed: 100%25 of 1, line one line two"

crash='{"result":"Failed","totalTestCount":0,"passedTests":0,"failedTests":0,"skippedTests":0,"testFailures":[]}'
crash_log=$'Testing failed:\n\tTTB (4242) encountered an error (Early unexpected exit, operation never finished bootstrapping)\n** TEST EXECUTE FAILED **'
check "a crashed host is named and its reason line printed" "${crash}" "${crash_log}" \
    "the test host probably crashed" \
    "encountered an error (Early unexpected exit" \
    "::error title=Unit test run failed with no failing test"

FAKE_XCRESULT_FAIL=yes check "an unreadable bundle falls back to the log" "" "${crash_log}" \
    "No readable result bundle" "encountered an error (Early unexpected exit"

check "a passed summary prints no crash note" '{"result":"Passed","totalTestCount":1,"passedTests":1,"failedTests":0,"testFailures":[]}' "ok" \
    "Result: Passed" "!probably crashed" "!::error"

if [[ "${failures}" -gt 0 ]]; then
    echo "${failures} ci-test-report case(s) failed."
    exit 1
fi
echo "All ci-test-report cases passed."
