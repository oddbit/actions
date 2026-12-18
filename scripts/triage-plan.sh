#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Which issues a triage run looks at. Reads only; the workflow acts on the answer.
#
# Prints key=value lines (the workflow appends them to $GITHUB_OUTPUT):
#   issues=<JSON array>   issues Claude triages in this run, accepted ones first
#   held=<n|>             an issue that just got `accepted` while its questions are still open
#   nudge=<JSON array>    issues whose questions have had no answer for NUDGE_DAYS (schedule only)
#   postponed=<n>         an issue the daily limit kept from starting: the workflow labels it
#                         triage-pending, which is what makes the sweep take it
#   reason=<text>         why, for the run summary
#
# One issue (ISSUE set: an event on it, or a person asked for it) or a sweep of all open
# issues (ISSUE empty: the schedule, or a person). SWEEP=untriaged takes the issues triage has
# no verdict on yet and the ones a usage limit postponed, SWEEP=all takes every one again.
# An issue labeled triage-failed is left out of the first kind: triage failed on it twice, and
# a sweep that took it again every day would fail on it every day. A person starts it again.
#
# Never triaged: a closed issue, one labeled in-progress or no-agent, one an open PR closes.
# From then on the conversation belongs to the pull request.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name. Optional: MAX_PER_DAY.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
EVENT="${EVENT:-workflow_dispatch}"
ACTION="${ACTION:-}"
ISSUE="${ISSUE:-}"
SWEEP="${SWEEP:-untriaged}"
NUDGE_DAYS="${NUDGE_DAYS:-7}"
MAX_ISSUES="${MAX_ISSUES:-50}"

# A brake for a repository anyone can write issues in: once MAX_PER_DAY triage runs were made
# today, an issue or a comment starts no more. The daily sweep and a person from the Actions
# tab still do, and the sweep takes every issue that has no verdict yet. 0 is no limit.
MAX_PER_DAY="${MAX_PER_DAY:-0}"
if ((MAX_PER_DAY > 0)) && [[ "$EVENT" == "issues" || "$EVENT" == "issue_comment" ]]; then
  file="${GITHUB_WORKFLOW_REF:-}"
  file="${file%%@*}"
  file="${file##*/}"
  today=$(date -u +%Y-%m-%d)
  # Runs that did something end as success or failure. One that had nothing to do was skipped.
  runs=$(gh api "repos/$REPO/actions/workflows/${file:-agent-triage.yml}/runs?created=%3E%3D$today&status=success&per_page=1" --jq '.total_count' 2>/dev/null || echo 0)
  if ((runs >= MAX_PER_DAY)); then
    echo "issues=[]"
    echo "held="
    echo "nudge=[]"
    echo "postponed=$ISSUE"
    echo "reason=$runs triage runs today, the limit is $MAX_PER_DAY. The daily sweep takes #$ISSUE"
    exit 0
  fi
fi

fields='
  number
  state
  updatedAt
  labels(first: 50) { nodes { name } }
  closedByPullRequestsReferences(first: 20, includeClosedPrs: false) { nodes { state } }'

if [[ -n "$ISSUE" ]]; then
  # shellcheck disable=SC2016 # GraphQL variables, not shell
  nodes=$(gh api graphql -f owner="${REPO%/*}" -f name="${REPO#*/}" -F number="$ISSUE" \
    -f query='query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) { issue(number: $number) {'"$fields"'} }
    }' --jq '[.data.repository.issue]' 2>/dev/null) || nodes='[]'
else
  # shellcheck disable=SC2016
  nodes=$(gh api graphql --paginate -f owner="${REPO%/*}" -f name="${REPO#*/}" \
    -f query='query($owner: String!, $name: String!, $endCursor: String) {
      repository(owner: $owner, name: $name) {
        issues(first: 100, after: $endCursor, states: OPEN) {
          pageInfo { hasNextPage endCursor }
          nodes {'"$fields"'}
        }
      }
    }' --jq '.data.repository.issues.nodes[]' | jq -s .)
fi

jq -r --arg issue "$ISSUE" --arg event "$EVENT" --arg action "$ACTION" --arg sweep "$SWEEP" \
  --argjson days "$NUDGE_DAYS" --argjson max "$MAX_ISSUES" '
  def has($l): [.labels.nodes[].name] | index($l) != null;
  def workable:
    .state == "OPEN" and (has("in-progress") | not) and (has("no-agent") | not)
    and (.closedByPullRequestsReferences.nodes | any(.state == "OPEN") | not);
  def waiting: has("needs-decision") or has("needs-info");
  def triaged: has("ready") or waiting;
  def out($issues; $held; $nudge; $reason):
    "issues=\($issues | tojson)", "held=\($held)", "nudge=\($nudge | tojson)", "reason=\($reason)";

  map(select(. != null)) as $all
  | if $issue != "" then
      ($all[0]) as $i
      | if $i == null then out([]; ""; []; "#\($issue) is not an issue")
        elif ($i | workable | not) then
          out([]; ""; []; "#\($issue) is closed, in progress, no-agent, or has an open pull request")
        elif $action == "labeled" and ($i | has("ready")) then
          out([]; ""; []; "#\($issue) got accepted and is already ready")
        elif $action == "labeled" and ($i | waiting) then
          out([]; $issue; []; "#\($issue) got accepted while its questions are open")
        else out([$i.number]; ""; []; "#\($issue)")
        end
    else
      ($all | map(select(workable))) as $open
      | ($open
          | map(select($sweep == "all" or has("triage-pending")
              or ((triaged | not) and (has("triage-failed") | not))))
          | sort_by([(if has("accepted") then 0 else 1 end), .number])
          | map(.number) | .[:$max]) as $issues
      | ((now - $days * 86400) | todate) as $cutoff
      | (if $event == "schedule" then
           $open
           | map(select(waiting and (has("blocked") | not) and .updatedAt < $cutoff))
           | map(.number) | map(select(. as $n | $issues | index($n) | not))
         else [] end) as $nudge
      | out($issues; ""; $nudge;
          "sweep (\($sweep)): \($issues | length) to triage, \($nudge | length) to nudge")
    end' <<<"$nodes"
