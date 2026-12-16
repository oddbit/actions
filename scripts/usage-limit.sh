#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/workflows.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Did a failed Claude run stop because the subscription's usage limit was reached?
#
#   usage-limit.sh <execution_file>     exit 0: yes, exit 1: no (or cannot tell)
#
# claude-code-action has no output for this, so it is read from the run's message log (its
# `execution_file` output). A limit shows up as an assistant message with error "rate_limit",
# a result with API status 429, or the text Claude Code prints: "You've hit your session
# limit · resets 3:45pm" (also weekly, Opus, Sonnet), see code.claude.com/docs/en/errors.
# Call it only for a run that failed.
set -euo pipefail

file="${1:-}"
[[ -n "$file" && -s "$file" ]] || exit 1

jq -e '
  def text: [.message.content[]? | select(.type == "text") | .text] | join(" ");
  # Anchored, and only on messages Claude Code wrote itself: "you have hit your limit" is
  # something the model may well say about the code or the copy it is working on.
  def limit: test("^(API Error: )?(You.ve hit your [A-Za-z ]*limit|Claude (AI )?usage limit reached)"; "i");
  any(.[];
    (.type == "assistant" and .error == "rate_limit")
    or (.type == "assistant" and .message.model == "<synthetic>" and (text | limit))
    or (.type == "rate_limit_event" and .rate_limit_info.status == "rejected")
    or (.type == "result" and .is_error == true and (
      .api_error_status == 429
      or ((.result // "") | limit)
      or ((.errors // []) | join(" ") | limit)
    ))
  )' "$file" >/dev/null
