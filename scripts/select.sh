#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# What the agent queue does next. Reads only; the workflow acts on the answer.
#
# Prints key=value lines (the workflow appends them to $GITHUB_OUTPUT):
#   mode=feedback  prs=<n n ...>                           agent PRs are waiting for a feedback run
#   mode=issue     issue=<n> milestone=<n|> assignee=<login>   the next accepted issue
#   mode=none      reason=<text>                           nothing to start
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name, DEFAULT_ASSIGNEE.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
export AGENT_LOGIN="${AGENT_LOGIN:-claude[bot]}"
MAX_AGENT_PRS="${MAX_AGENT_PRS:-4}"
: "${DEFAULT_ASSIGNEE:?DEFAULT_ASSIGNEE, a login, is required}"

none() {
  echo "mode=none"
  echo "reason=$1"
  exit 0
}

# Agent PRs are counted by author, never by label.
agent_prs=$(gh api "repos/$REPO/pulls?state=open&per_page=100" --paginate \
  --jq '.[] | select(.user.login == env.AGENT_LOGIN) | {number, labels: [.labels[].name]}' | jq -s .)

# 1. Feedback that a usage limit postponed comes first.
pending=$(jq -r '[.[] | select(.labels | index("feedback-pending")) | .number] | sort | join(" ")' <<<"$agent_prs")
if [[ -n "$pending" ]]; then
  echo "mode=feedback"
  echo "prs=$pending"
  exit 0
fi

# 2. The limit on open agent PRs.
open=$(jq 'length' <<<"$agent_prs")
if ((open >= MAX_AGENT_PRS)); then
  none "$open agent PRs are open, the limit is $MAX_AGENT_PRS"
fi

# 3. The next eligible issue: open, labeled accepted and ready (triage's verdict, see
#    agent-triage.yml), not held back, no open PR that closes it.
#    Order: earliest milestone due date (no due date or no milestone last), then priority, then oldest.
# shellcheck disable=SC2016 # GraphQL variables, not shell
issues=$(gh api graphql --paginate \
  -f owner="${REPO%/*}" -f name="${REPO#*/}" \
  -f query='
    query($owner: String!, $name: String!, $endCursor: String) {
      repository(owner: $owner, name: $name) {
        issues(first: 100, after: $endCursor, states: OPEN, labels: ["accepted"]) {
          pageInfo { hasNextPage endCursor }
          nodes {
            number
            createdAt
            labels(first: 50) { nodes { name } }
            assignees(first: 10) { nodes { login } }
            milestone { number dueOn }
            closedByPullRequestsReferences(first: 20, includeClosedPrs: false) { nodes { number state } }
          }
        }
      }
    }' --jq '.data.repository.issues.nodes[]' | jq -s .)

next=$(jq -c --arg fallback "$DEFAULT_ASSIGNEE" '
  map(
    (.labels.nodes | map(.name)) as $labels
    | select($labels | index("ready"))
    | select($labels | any(. == "no-agent" or . == "needs-info" or . == "needs-decision" or . == "blocked" or . == "in-progress") | not)
    | select(.closedByPullRequestsReferences.nodes | any(.state == "OPEN") | not)
    | {
        number,
        createdAt,
        due: (.milestone.dueOn // "9999"),
        priority: (if ($labels | index("priority")) then 0 else 1 end),
        milestone: (.milestone.number // ""),
        assignee: (.assignees.nodes[0].login // $fallback)
      }
  )
  | sort_by([.due, .priority, .createdAt, .number])
  | first // empty' <<<"$issues")

if [[ -z "$next" ]]; then
  none "no eligible issue (open, labeled accepted and ready, not held back, no open PR)"
fi

echo "mode=issue"
echo "issue=$(jq -r '.number' <<<"$next")"
echo "milestone=$(jq -r '.milestone' <<<"$next")"
echo "assignee=$(jq -r '.assignee' <<<"$next")"
