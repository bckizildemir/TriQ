#!/bin/bash
# Prints why a unit test run failed, so the job log alone says it (CI step "Run unit tests").
#
# usage: Scripts/ci-test-report.sh RESULT_BUNDLE TEST_LOG
#
# Before this script, CI grepped test.log for 'error:|failed|Failing tests'. A crashed test host writes
# "Testing failed:" and then a tab-indented reason ("TTB (1234) encountered an error (Early unexpected exit
# ...)") that matches none of them, so the log showed no reason at all. The failing tests and their messages
# live in the .xcresult, which is only an artifact, and an agent outside GitHub may not be able to download it.
#
# This prints, from the result bundle (`xcrun xcresulttool get test-results summary`): the totals and each
# failing test with its message, each also as a GitHub `::error` annotation (readable through the check-run
# annotations API); then the reason lines and the tail of the xcodebuild log. It always exits 0: the step
# fails on xcodebuild's own exit code. Tested by Scripts/test_ci_test_report.sh with a fake xcrun.
set -uo pipefail

bundle="${1:?usage: ci-test-report.sh RESULT_BUNDLE TEST_LOG}"
log="${2:?usage: ci-test-report.sh RESULT_BUNDLE TEST_LOG}"
tail_lines="${CI_TEST_REPORT_TAIL:-60}"

# GitHub workflow command escaping: data escapes % CR LF; a property also escapes : and ,.
escape_data() { sed -e 's/%/%25/g' -e 's/\r/%0D/g' | awk 'BEGIN{ORS=""} NR>1{print "%0A"} {print}'; }
escape_property() { escape_data | sed -e 's/:/%3A/g' -e 's/,/%2C/g'; }

echo "::group::Why the unit tests failed"
failures=0
summary=""
if [[ -d "${bundle}" ]]; then
    summary="$(xcrun xcresulttool get test-results summary --path "${bundle}" --compact 2>/dev/null)" || summary=""
fi

if [[ -n "${summary}" ]] && jq -e . >/dev/null 2>&1 <<<"${summary}"; then
    jq -r '"Result: \(.result // "unknown"); tests \(.totalTestCount // "?"), passed \(.passedTests // "?"), failed \(.failedTests // "?"), skipped \(.skippedTests // "?")"' <<<"${summary}"
    failures="$(jq '(.testFailures // []) | length' <<<"${summary}")"
    if [[ "${failures}" -gt 0 ]]; then
        echo "Failing tests:"
        while IFS=$'\t' read -r name target text; do
            printf '  FAIL %s (%s): %s\n' "${name}" "${target}" "${text}"
            printf '::error title=%s::%s\n' "$(printf '%s' "Test failed: ${name}" | escape_property)" \
                "$(printf '%s' "${text}" | escape_data)"
        done < <(jq -r '.testFailures[] | [(.testName // "?"), (.targetName // "?"),
                ((.failureText // "no message") | gsub("[\t\n]"; " "))] | @tsv' <<<"${summary}")
    elif [[ "$(jq -r '.result // ""' <<<"${summary}")" != "Passed" ]]; then
        echo "No failing test is recorded, but the run did not pass: the test host probably crashed or never"
        echo "started. The reason is in the xcodebuild lines below."
        echo "::error title=Unit test run failed with no failing test::The test host probably crashed; see the job log."
    fi
else
    echo "No readable result bundle at ${bundle}; the reason is in the xcodebuild lines below."
    echo "::error title=Unit test run failed::No readable result bundle; see the job log."
fi

if [[ -f "${log}" ]]; then
    echo
    echo "Reason lines from ${log}:"
    grep -n -E -A3 'Testing failed|encountered an error|unexpected exit|Fatal error|[Pp]recondition|Terminating app|uncaught exception|NSException|error:|recorded an issue|failed \(' "${log}" \
        | head -n 80 || echo "  (none matched)"
    echo
    echo "Last ${tail_lines} lines of ${log}:"
    tail -n "${tail_lines}" "${log}"
else
    echo "No xcodebuild log at ${log}."
fi
echo "::endgroup::"
exit 0
