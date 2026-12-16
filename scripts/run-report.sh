#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/workflows.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Says what a Claude run did that its log does not show: how many turns it took, which skills
# it used, and which commands it wanted to run and was refused. Written to the run's summary.
#
#   run-report.sh <execution file of the Claude action>
#
# A refused command is how a tool that is missing from the workflow's allowed list shows up.
# Never fails the run.
set -uo pipefail

file="${1:-}"
[[ -n "$file" && -s "$file" ]] || exit 0
out="${GITHUB_STEP_SUMMARY:-/dev/stdout}"

{
  echo "### Claude run"
  jq -r '
    (map(select(.type == "result")) | last) as $r
    | "Turns: \($r.num_turns // "?"). Cost: $\(($r.total_cost_usd // 0) * 100 | round / 100)."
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
