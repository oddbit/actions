#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Makes the labels the agent workflows use, in the repository they run in, where they are
# missing. So a project sets no label up: the first run of any of the workflows does.
#
#   labels.sh
#
# A label that exists is left as it is, whatever its colour or description: a project may
# have its own. One call reads the labels there are, and one more is made for each that is
# missing, so a run in a repository that has them all costs one call.
#
# Never fails the run: a label that could not be made is a warning.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name.
set -uo pipefail

: "${REPO:?REPO=owner/name is required}"

# name|colour|description. The first six are put on by people, the rest by the workflows.
wanted='accepted|0E8A16|Agent queue: this issue may be picked up and implemented by Claude
blocked|D93F0B|Agent: waits for something else. Triage sends no reminders
no-agent|E4E669|Agent: a person does this one. Triage and the queue leave it alone
priority|B60205|Agent queue: taken before the other issues
review|5319E7|Ask Claude to review this pull request again
no-review|C5DEF5|Agent review: do not review this pull request
ready|0E8A16|Agent triage: complete enough for the agent to build
needs-info|FBCA04|Agent triage: something technical is missing
needs-decision|FBCA04|Agent triage: a decision is open
triage-pending|C5DEF5|Agent triage: postponed, the daily sweep takes it
triage-failed|B60205|Agent triage: the run failed. A person starts it again
in-progress|1D76DB|Agent queue: the agent is working on this issue
claude-pr|1D76DB|Agent PR: opened by the agent
feedback-pending|C5DEF5|Agent PR: a run was cut short by a usage limit, the queue resumes it
feedback-resuming|C5DEF5|Agent PR: the queue handed it back to the feedback workflow
feedback-failed|B60205|Agent PR: the run failed. A person starts it again
ci-fix-1|EDEDED|Agent PR: first automatic CI fix attempt
ci-fix-2|EDEDED|Agent PR: second automatic CI fix attempt
ci-fix-stopped|D93F0B|Agent PR: automatic CI fixes stopped, a person takes over
merge-conflict|D93F0B|Agent PR: conflicts with its base branch and waits for a person
review-failed|B60205|Agent review: the run failed. Add the label review to ask again
not-an-issue|EDEDED|Agent triage: closed, nothing here needs changing
duplicate|CFD3D7|This issue or pull request already exists'

have=$(gh api "repos/$REPO/labels?per_page=100" --paginate --jq '.[].name' 2>/dev/null) || {
  echo "::warning::Could not read the labels of $REPO, so missing ones are not made."
  exit 0
}

made=""
while IFS='|' read -r name color description; do
  [[ -n "$name" ]] || continue
  # Label names do not tell upper from lower case.
  if grep -qixF -- "$name" <<<"$have"; then continue; fi
  if gh api -X POST "repos/$REPO/labels" -f name="$name" -f color="$color" -f description="$description" --silent 2>/dev/null; then
    made+="${made:+, }$name"
  else
    echo "::warning::Could not make the label $name in $REPO."
  fi
done <<<"$wanted"

echo "Labels made: ${made:-none, they were all there}"
