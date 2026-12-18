#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Says what a Claude run did that its log does not show: how many turns it took, how it ended,
# which skills it used, which commands it wanted to run and was refused, and the last thing
# Claude said. Written to the run's summary and, all but the last message, to the log.
#
#   run-report.sh <execution file of the Claude action> [heading]
#
# The last message is how a run that ended without its result says why.
#
# A refused command is how a tool that is missing from the workflow's allowed list shows up.
# Never fails the run.
set -uo pipefail

file="${1:-}"
[[ -n "$file" && -s "$file" ]] || exit 0
out="${GITHUB_STEP_SUMMARY:-/dev/stdout}"

{
  echo "### ${2:-Claude run}"
  jq -r '
    (map(select(.type == "result")) | last) as $r
    | "Turns: \($r.num_turns // "?"). Cost: $\(($r.total_cost_usd // 0) * 100 | round / 100). Ended: \($r.subtype // "?")."
  ' "$file" 2>/dev/null || true

  skills=$(jq -r '
    [.[] | select(.type == "assistant") | .message.content[]?
      | select(.type == "tool_use" and .name == "Skill") | (.input.skill // .input.command // "?")]
    | unique | join(", ")
  ' "$file" 2>/dev/null || true)
  echo "Skills used: ${skills:-none}."

  denied=$(jq -r '
    (map(select(.type == "result")) | last | .permission_denials // [])[]
    | "- `" + .tool_name + "` " + ((.tool_input.command // .tool_input.skill // (.tool_input | tostring)) | tostring | .[0:160])
  ' "$file" 2>/dev/null || true)
  if [[ -n "$denied" ]]; then
    echo
    echo "Refused:"
    echo "$denied"
  fi

} | tee -a "$out"

# The result of the run, or else the last text Claude wrote. It goes to the summary only, not
# to the log: the runner reads a log line that starts with `::` as a command, and what Claude
# says can be steered by whoever wrote the issue. Backticks are taken out so the text cannot
# close the block it is shown in.
[[ -n "${GITHUB_STEP_SUMMARY:-}" ]] || exit 0
last=$(jq -r '
  ((map(select(.type == "result")) | last | .result) // "") as $r
  | (if ($r | type) == "string" and $r != "" then $r
     else ([.[] | select(.type == "assistant") | .message.content[]? | select(.type == "text") | .text] | last // "")
     end)
  | gsub("```"; "\u0027\u0027\u0027") | .[0:2000]
' "$file" 2>/dev/null || true)
if [[ -n "$last" ]]; then
  {
    echo
    echo "Claude's last message:"
    echo '```'
    echo "$last"
    echo '```'
  } >> "$GITHUB_STEP_SUMMARY"
fi
