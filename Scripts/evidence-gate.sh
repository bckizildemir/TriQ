#!/usr/bin/env bash
# Validate the PR body's verification claim when app code or rules change.
set -euo pipefail

usage() {
  printf 'Usage: %s --body-file FILE --files-file FILE\n' "$0" >&2
  printf 'The files input is a JSON array of repo-relative path strings.\n' >&2
}

body_file=''
files_file=''
while [[ $# -gt 0 ]]; do
  case "$1" in
    --body-file|--files-file)
      if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then usage; exit 2; fi
      if [[ "$1" == --body-file && -z "$body_file" ]]; then
        body_file=$2
      elif [[ "$1" == --files-file && -z "$files_file" ]]; then
        files_file=$2
      else
        usage; exit 2
      fi
      shift 2
      ;;
    *) usage; exit 2 ;;
  esac
done

if [[ -z "$body_file" || -z "$files_file" || ! -f "$body_file" || ! -f "$files_file" ]]; then
  usage
  exit 2
fi

status=$(jq -nr --rawfile body "$body_file" --rawfile files "$files_file" '
  def trim: gsub("^[\\s]+|[\\s]+$"; "");
  def protected_path:
    startswith("TTB/") or startswith("functions/")
    or . == "firestore.rules" or . == "storage.rules";

  # Ignore fenced blocks and comments: copied examples do not constitute evidence.
  def visible_lines:
    gsub("<!--(?:.|\\n)*?-->|<!--(?:.|\\n)*$"; "")
    | gsub("\\r\\n"; "\n") | split("\n")
    | reduce .[] as $line (
      {fence: "", lines: []};
      if .fence != "" then
        (.fence[:1]) as $line_fence | (.fence | length) as $fence_length
        | if $line | test("^ {0,3}" + ($line_fence) + "{"+($fence_length|tostring)+",}[ \t]*$") then .fence = "" else . end
      elif $line | test("^ {0,3}(~{3,}|\u0060{3,})") then
        .fence = ($line | capture("^ {0,3}(?<fence>~{3,}|\u0060{3,})").fence)
      else
        .lines += [$line]
      end
    )
    | .lines;

  def verification_sections:
    reduce visible_lines[] as $line (
      {open: false, sections: []};
      if $line | test("^ {0,3}##[ \\t]+Verification([ \\t]+#+)?[ \\t]*$") then
        .open = true | .sections += [[]]
      elif $line | test("^ {0,3}#{1,2}([ \\t]|$)") then
        .open = false
      elif .open then
        .sections[-1] += [$line]
      else
        .
      end
    )
    | .sections;

  def values($label):
    [ .[]
      | capture("^ {0,3}(?:[-*+][ \\t]+)?" + $label + ":[ \\t]*(?<value>.*)$")
      | .value | trim ];
  def evidence_path:
    sub("^\u0060(?<path>[^\u0060]+)\u0060$"; "\(.path)")
    | test("^(?:~/|/)?(?:[^\\s<>:\u0060]+/)?verify-evidence/triq/[A-Za-z0-9][A-Za-z0-9._-]*/?$");
  def absent_or_blank: . == [] or . == [""];
  def reason: length > 0 and (test("^<[^>]+>$") | not);

  ($files | fromjson) as $paths
  | if ($paths | type != "array") or ($paths | any(.[]; type != "string" or length == 0)) then
      "invalid-files"
    elif ($paths | any(.[]; protected_path) | not) then
      "not-applicable"
    else
      ($body | verification_sections) as $sections
      | if ($sections | length) != 1 then "missing-section"
        else
          ($sections[0] | values("Result")) as $results
          | ($sections[0] | values("Evidence")) as $evidence
          | ($sections[0] | values("Reason")) as $reasons
          | if $results == ["PASS"] and ($evidence | length) == 1
               and ($evidence[0] | evidence_path) and ($reasons | absent_or_blank) then "pass"
            elif $results == ["not-needed"] and ($reasons | length) == 1
                 and ($reasons[0] | reason) and ($evidence | absent_or_blank) then "not-needed"
            else "invalid-verification"
            end
        end
    end
') || {
  printf 'Evidence gate: could not parse inputs; files must be a JSON array of changed paths.\n' >&2
  exit 2
}

case "$status" in
  pass|not-needed) printf 'Evidence gate: valid verification (%s).\n' "$status" ;;
  not-applicable) printf 'Evidence gate: no protected paths changed.\n' ;;
  invalid-files)
    printf 'Evidence gate: files must be a JSON array of nonempty path strings.\n' >&2; exit 2 ;;
  missing-section)
    printf 'Evidence gate: include exactly one ## Verification section in the PR description.\n' >&2; exit 1 ;;
  *)
    printf '%s\n' 'Evidence gate: include Result: PASS and Evidence: ~/verify-evidence/triq/<run-folder>, or Result: not-needed and a nonempty Reason:.' >&2
    exit 1 ;;
esac
