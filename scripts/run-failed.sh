#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Says on an issue or a pull request that the agent run on it failed, and marks it, so nobody
# waits for a result that is not coming. Run as the last step of a job, when the job failed.
#
#   run-failed.sh triage|review|feedback <number>
#   run-failed.sh triage|review|feedback <number> clear     after a run that worked
#
# The label `<kind>-failed` is the mark. It means: nothing tries this again by itself, a
# person does. That is what keeps a run that fails every time from being started over and
# over: triage's daily sweep leaves an issue with `triage-failed` alone. The comment names
# the run and says how a person starts it again. The next run that works takes the label off.
#
# Triage and review have tried twice within the run before this is called. Feedback has not:
# it may have pushed or answered already, so it is not repeated by itself.
#
# The comment is made with the workflow's token, so it starts no workflow. Never fails the
# run it reports on.
#
# Needs: gh (GH_TOKEN), REPO=owner/name. Optional: RUN_URL, DEFAULT_ASSIGNEE.
set -uo pipefail

: "${REPO:?REPO=owner/name is required}"
kind="${1:?triage, review or feedback}"
number="${2:?number of the issue or pull request}"
label="$kind-failed"

if [[ "${3:-}" == "clear" ]]; then
  gh api -X DELETE "repos/$REPO/issues/$number/labels/$label" --silent 2>/dev/null || true
  exit 0
fi

case "$kind" in
  triage)
    what="Triage of this issue did not finish"
    again="To have it tried again, comment on the issue or edit it."
    ;;
  review)
    what="The agent's review of this pull request did not finish"
    again="To ask for it again, add the label \`review\`."
    ;;
  feedback)
    what="The agent run on this pull request did not finish"
    again="To have it tried again, reply here or on the review it was answering."
    ;;
  *)
    echo "::warning::run-failed.sh: not a kind of run: '$kind'"
    exit 0
    ;;
esac

info=$(gh api "repos/$REPO/issues/$number" 2>/dev/null) || {
  echo "::warning::Could not read #$number, so the failed run is not reported on it."
  exit 0
}
# Nothing to say on what is closed: nobody waits there.
[[ "$(jq -r '.state' <<<"$info")" == "open" ]] || exit 0

# The people on it: who it is assigned to and, if a person, who opened it.
who=$(jq -r '[.assignees[], .user] | map(select(.type == "User") | "@" + .login) | unique | join(" ")' <<<"$info")
if [[ -z "$who" && -n "${DEFAULT_ASSIGNEE:-}" ]]; then who="@$DEFAULT_ASSIGNEE"; fi

# The label is made here if the project does not have it, so a project sets nothing up for
# this. It fails when the label is already there, which is fine.
gh api -X POST "repos/$REPO/labels" -f name="$label" -f color="B60205" \
  -f description="The agent's $kind run failed. A person starts it again." --silent 2>/dev/null || true
gh api -X POST "repos/$REPO/issues/$number/labels" -f "labels[]=$label" --silent \
  || echo "::warning::Could not label #$number $label."
# A usage limit before this left triage-pending on, which the daily sweep takes whatever else
# the issue has. It comes off, or the sweep would start the issue every day.
if [[ "$kind" == "triage" ]]; then
  gh api -X DELETE "repos/$REPO/issues/$number/labels/triage-pending" --silent 2>/dev/null || true
fi
gh issue comment "$number" --repo "$REPO" \
  --body "${who:+$who }$what${RUN_URL:+ ([run]($RUN_URL))}. It is marked \`$label\` and is not tried again by itself. $again" >/dev/null \
  || echo "::warning::Could not comment on #$number."
echo "#$number: $label"
