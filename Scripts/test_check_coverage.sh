#!/bin/bash
# Tests Scripts/check_coverage.sh with a fake xcrun on PATH (no Xcode needed).
# Run: bash Scripts/test_check_coverage.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/bin"
cat > "${work}/bin/xcrun" <<'STUB'
#!/bin/bash
printf '%s\n' "${FAKE_XCCOV_REPORT}"
STUB
chmod +x "${work}/bin/xcrun"

failures=0
# run NAME EXPECTED_EXIT ARG_FLOOR_FILE_CONTENT(- = none) EXTRA_ARG(- = none) ACTUAL EXPECT_WARNING(yes|no)
run_case() {
    local name="$1" want_exit="$2" floor="$3" arg="$4" actual="$5" want_warn="$6"
    local floor_file="${work}/floor.txt" out status args=("bundle.xcresult")
    printf '# comment\n%s\n' "${floor}" > "${floor_file}"
    [[ "${arg}" != "-" ]] && args+=("${arg}")
    out="$(PATH="${work}/bin:${PATH}" COVERAGE_FLOOR_FILE="${floor_file}" \
        FAKE_XCCOV_REPORT="8  TTB.app   193   ${actual}% (1/2)" \
        bash "${script_dir}/check_coverage.sh" "${args[@]}" 2>&1)"
    status=$?
    local has_warn=no
    [[ "${out}" == *"::warning::"* ]] && has_warn=yes
    if [[ "${status}" -ne "${want_exit}" || "${has_warn}" != "${want_warn}" ]]; then
        printf 'FAIL %s: exit %s (want %s), warning %s (want %s)\n%s\n' \
            "${name}" "${status}" "${want_exit}" "${has_warn}" "${want_warn}" "${out}"
        failures=$((failures + 1))
    else
        printf 'ok   %s\n' "${name}"
    fi
}

run_case "pass above floor, under 1 point" 0 25.0 - 25.4 no
run_case "pass exactly at floor"           0 25.0 - 25.0 no
run_case "fail below floor"                1 25.0 - 24.9 no
run_case "warning when 1.0 above floor"    0 25.0 - 26.0 yes
run_case "warning when far above floor"    0 25.0 - 31.2 yes
run_case "explicit arg wins (fail)"        1 10.0 30.0 25.0 no
run_case "explicit arg wins (pass)"        0 99.0 20.0 25.0 yes

# The warning names the rounded-down suggestion.
out="$(PATH="${work}/bin:${PATH}" COVERAGE_FLOOR_FILE="${work}/floor.txt" \
    FAKE_XCCOV_REPORT="8  TTB.app   193   30.74% (1/2)" \
    bash "${script_dir}/check_coverage.sh" bundle.xcresult 25.0 2>&1)"
if [[ "${out}" == *"to 30.0"* ]]; then printf 'ok   suggestion rounds down to 0.5\n'
else printf 'FAIL suggestion: %s\n' "${out}"; failures=$((failures + 1)); fi

# Missing target fails.
out="$(PATH="${work}/bin:${PATH}" COVERAGE_FLOOR_FILE="${work}/floor.txt" \
    FAKE_XCCOV_REPORT="8  Other.app   1   50.00% (1/2)" \
    bash "${script_dir}/check_coverage.sh" bundle.xcresult 1 2>&1)"
status=$?
if [[ "${status}" -ne 0 && "${out}" == *"was not found"* ]]; then printf 'ok   missing target fails\n'
else printf 'FAIL missing target\n'; failures=$((failures + 1)); fi

# Bad floor files must fail with a message on stderr.
bad_floor() {
    local name="$1" content="$2" out status loc
    for loc in default en_US.UTF-8; do
    if [[ "${content}" == "<missing>" ]]; then rm -f "${work}/bad.txt"; else printf '%b' "${content}" > "${work}/bad.txt"; fi
    local locenv=()
    [[ "${loc}" != default ]] && locenv=(LC_ALL="${loc}")
    out="$(env "${locenv[@]+"${locenv[@]}"}" PATH="${work}/bin:${PATH}" COVERAGE_FLOOR_FILE="${work}/bad.txt" \
        FAKE_XCCOV_REPORT="8  TTB.app   193   25.00% (1/2)" \
        bash "${script_dir}/check_coverage.sh" bundle.xcresult 2>&1 >/dev/null)"
    status=$?
    if [[ "${status}" -ne 0 && -n "${out}" ]]; then printf 'ok   bad floor: %s (%s)\n' "${name}" "${loc}"
    else printf 'FAIL bad floor %s (%s): exit %s, stderr "%s"\n' "${name}" "${loc}" "${status}" "${out}"; failures=$((failures + 1)); fi
    done
}
bad_floor "missing file" "<missing>"
bad_floor "empty file" ""
bad_floor "comments only" "# a\n# b\n"
bad_floor "two numbers" "24\n25\n"
bad_floor "abc" "abc\n"
bad_floor "percent sign" "24.5%\n"
bad_floor "space inside 2 4" "2 4\n"
bad_floor "tab inside 24<TAB>5" "24\t5\n"
bad_floor "two numbers on a line 24 25" "24 25\n"
bad_floor "CR inside 2<CR>4" "2\r4\n"
bad_floor "invalid byte 3<ff>0" "3\xff0\n"
bad_floor "two numbers around a Latin-1 comment" "24\n# \xd6\n99\n"

# Good floor files must pass (explicit floor absent, actual 25.00).
good_floor() {
    local name="$1" content="$2" out status
    printf '%b' "${content}" > "${work}/good.txt"
    out="$(PATH="${work}/bin:${PATH}" COVERAGE_FLOOR_FILE="${work}/good.txt" \
        FAKE_XCCOV_REPORT="8  TTB.app   193   25.00% (1/2)" \
        bash "${script_dir}/check_coverage.sh" bundle.xcresult 2>&1)"
    status=$?
    if [[ "${status}" -eq 0 ]]; then printf 'ok   good floor: %s\n' "${name}"
    else printf 'FAIL good floor %s: %s\n' "${name}" "${out}"; failures=$((failures + 1)); fi
}
good_floor "CRLF" "# c\r\n24.5\r\n"
good_floor "padded" "  24.5  \n"
good_floor "no trailing newline" "24.5"

[[ "${failures}" -eq 0 ]] && echo "All coverage script tests passed." || { echo "${failures} failed."; exit 1; }
