#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Does an agent PR conflict with its base branch, and is it a person's turn or the agent's?
# The queue and the feedback workflow both decide by this, so they always agree.
#
#   conflict-state.sh <pr>
#
# Prints key=value lines:
#   mergeable=true|false|unknown   GitHub's answer. unknown: it did not say in time.
#   explained=<time|>              when a conflict was last explained on the PR: the newest
#                                  comment by the agent or the workflow with the marker
#                                  <!-- agent-conflict -->
#   answered=true|false            a person wrote after that explanation
#   open=true|false                a person wrote after the agent's last comment or reply
#   conflict=no|unknown|yes|waiting
#                                  yes: there is one, and it is the agent's turn (never
#                                  explained, or a person answered). waiting: explained, and
#                                  nobody answered.
#
# A person's word is a conversation comment, an inline comment or a review, but not an
# approval without text. With PUBLIC=true only an owner's, a member's or a collaborator's.
#
# A call to GitHub that fails ends the script with an error, so nobody's comment is taken
# for missing.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name. Optional: PUBLIC, AGENT_LOGIN, MERGEABLE_TRIES,
# MERGEABLE_WAIT.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
pr="${1:?usage: conflict-state.sh <pr>}"
export AGENT_LOGIN="${AGENT_LOGIN:-claude[bot]}"
export MARKER='<!-- agent-conflict -->'
export PUBLIC="${PUBLIC:-false}"

# GitHub works out whether a PR can be merged only when asked, and answers null until then.
export MERGEABLE=unknown
for ((try = 1; try <= ${MERGEABLE_TRIES:-10}; try++)); do
  answer=$(gh api "repos/$REPO/pulls/$pr" --jq '.mergeable')
  if [[ "$answer" == "true" || "$answer" == "false" ]]; then
    MERGEABLE="$answer"
    break
  fi
  sleep "${MERGEABLE_WAIT:-3}"
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
gh api "repos/$REPO/issues/$pr/comments?per_page=100" --paginate > "$tmp/comments"
gh api "repos/$REPO/pulls/$pr/reviews?per_page=100" --paginate > "$tmp/reviews"
gh api "repos/$REPO/pulls/$pr/comments?per_page=100" --paginate > "$tmp/inline"

jq -nr --slurpfile c "$tmp/comments" --slurpfile r "$tmp/reviews" --slurpfile i "$tmp/inline" '
  ($c | add // []) as $c | ($r | add // []) as $r | ($i | add // []) as $i
  | def ours: .user.login == env.AGENT_LOGIN;
    def person: .user.type != "Bot"
      and (env.PUBLIC != "true" or (.author_association | IN("OWNER", "MEMBER", "COLLABORATOR")));
  ([$c[] | select((ours or .user.login == "github-actions[bot]") and (.body // "" | contains(env.MARKER))) | .created_at]
    | max // "") as $explained
  | ([$c[], $i[] | select(ours) | .created_at] + [$explained] | max) as $said
  | ([$c[], $i[] | select(person) | .created_at]
    + [$r[] | select(person and .submitted_at != null and (.state != "APPROVED" or (.body // "") != "")) | .submitted_at]
    ) as $people
  | ($explained != "" and any($people[]; . > $explained)) as $answered
  | "mergeable=\(env.MERGEABLE)",
    "explained=\($explained)",
    "answered=\($answered)",
    "open=\(any($people[]; . > $said))",
    "conflict=\(if env.MERGEABLE == "true" then "no" elif env.MERGEABLE != "false" then "unknown"
      elif $explained == "" or $answered then "yes" else "waiting" end)"'
