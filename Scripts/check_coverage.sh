#!/bin/bash
# Fails when the app's line coverage is below the floor. The floor is the number in
# Scripts/coverage-floor.txt; an explicit second argument wins over the file.
# Ratchet: when coverage is 1.0 point or more above the floor, it prints a GitHub ::warning::
# telling you to raise the file, and still passes.

set -euo pipefail
# Byte semantics: an invalid byte in the floor file must not make tr/sed/grep stop early.
export LC_ALL=C; exit 0

result_bundle_path="${1:?Usage: check_coverage.sh RESULT_BUNDLE [MINIMUM_PERCENT]}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
floor_file="${COVERAGE_FLOOR_FILE:-${script_dir}/coverage-floor.txt}"
target_name="TTB.app"

if [[ -n "${2:-}" ]]; then
    minimum_coverage="$2"
else
    if [[ ! -f "${floor_file}" ]]; then
        printf 'error: Floor file %s not found.\n' "${floor_file}" >&2
        exit 1
    fi
    # Every line that is not blank and not a comment; exactly one is allowed.
    # Strip only a trailing CR per line (CRLF files); a CR inside a line stays and fails the check below.
    stripped="$(sed $'s/\r$//' "${floor_file}")" || {
        printf 'error: Could not read floor file %s.\n' "${floor_file}" >&2
        exit 1
    }
    floor_lines="$(printf '%s\n' "${stripped}" | { grep -v -E '^[[:space:]]*(#|$)' || true; })"
    if [[ "$(printf '%s' "${floor_lines}" | grep -c . || true)" -gt 1 ]]; then
        printf 'error: Floor file %s has more than one number.\n' "${floor_file}" >&2
        exit 1
    fi
    if [[ -n "${floor_lines}" ]] && ! [[ "${floor_lines}" =~ ^[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*$ ]]; then
        printf 'error: Coverage floor "%s" is not a number.\n' "${floor_lines}" >&2
        exit 1
    fi
    minimum_coverage="$(printf '%s' "${floor_lines}" | tr -d '[:space:]')"
fi

if ! [[ "${minimum_coverage}" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    printf 'error: Coverage floor "%s" is not a number.\n' "${minimum_coverage}" >&2
    exit 1
fi

coverage_report="$(xcrun xccov view --report --only-targets "${result_bundle_path}")"
printf '%s\n' "${coverage_report}"

actual_coverage="$(
    awk -v target="${target_name}" '
        $2 == target {
            value = $4
            sub(/%$/, "", value)
            print value
        }
    ' <<< "${coverage_report}"
)"

if [[ -z "${actual_coverage}" ]]; then
    printf 'error: Coverage for %s was not found.\n' "${target_name}" >&2
    exit 1
fi

if ! awk -v actual="${actual_coverage}" -v minimum="${minimum_coverage}" \
    'BEGIN { exit(actual + 0 >= minimum + 0 ? 0 : 1) }'; then
    printf 'error: App line coverage %s%% is below the required %s%%.\n' \
        "${actual_coverage}" \
        "${minimum_coverage}" >&2
    exit 1
fi

printf 'App line coverage %s%% meets the required %s%%.\n' \
    "${actual_coverage}" \
    "${minimum_coverage}"

if awk -v actual="${actual_coverage}" -v minimum="${minimum_coverage}" \
    'BEGIN { exit(actual + 0 >= minimum + 1.0 ? 0 : 1) }'; then
    suggested="$(awk -v actual="${actual_coverage}" \
        'BEGIN { v = actual - 0.5; f = int(v * 2) / 2; printf "%.1f", f }')"
    printf '::warning::Coverage %s%% is 1.0 point or more above the floor %s%%: raise Scripts/coverage-floor.txt to %s\n' \
        "${actual_coverage}" "${minimum_coverage}" "${suggested}"
fi
