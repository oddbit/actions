#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Starts the feedback workflow on every open agent PR that conflicts with its base branch.
#
# GitHub runs no pull_request workflow on a PR with a conflict and sends no event when one
# appears, so nothing else would ever start on it. The queue calls this on each of its runs.
#
#   merge-conflict     the label of a PR whose conflict waits for a person. The feedback
#                      workflow sets it. Skipped here, and taken off when the conflict is gone.
#   feedback-pending   skipped: the queue hands that PR over anyway, and the feedback run
#                      looks for a conflict itself.
#
# Starting a PR twice is harmless: feedback on one PR runs in order, and a run that finds no
# conflict left stops before Claude does.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name, REF (the branch that holds the caller files).
# Optional: AGENT_LOGIN, MERGEABLE_TRIES, MERGEABLE_WAIT.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
: "${REF:?REF is required}"
export AGENT_LOGIN="${AGENT_LOGIN:-claude[bot]}"

# GitHub works out whether a PR can be merged only when asked, and answers null until then.
mergeable() {
  local answer
  for ((try = 1; try <= ${MERGEABLE_TRIES:-10}; try++)); do
    answer=$(gh api "repos/$REPO/pulls/$1" --jq '.mergeable')
    if [[ "$answer" == "true" || "$answer" == "false" ]]; then
      echo "$answer"
      return
    fi
    sleep "${MERGEABLE_WAIT:-3}"
  done
  echo "unknown"
}

prs=$(gh api "repos/$REPO/pulls?state=open&per_page=100" --paginate \
  --jq '.[] | select(.user.login == env.AGENT_LOGIN)
    | [.number, ([.labels[].name] | if index("feedback-pending") then "pending" elif index("merge-conflict") then "waiting" else "none" end)]
    | @tsv')

while IFS=$'\t' read -r pr state; do
  [[ -n "$pr" && "$state" != "pending" ]] || continue
  case "$(mergeable "$pr")" in
    false)
      if [[ "$state" == "waiting" ]]; then
        echo "#$pr conflicts with its base branch and waits for a person."
      else
        gh workflow run agent-feedback.yml --repo "$REPO" --ref "$REF" -f pr="$pr" >/dev/null
        echo "#$pr conflicts with its base branch: feedback started."
      fi
      ;;
    true)
      if [[ "$state" == "waiting" ]]; then
        gh api -X DELETE "repos/$REPO/issues/$pr/labels/merge-conflict" --silent || true
        echo "#$pr no longer conflicts with its base branch."
      fi
      ;;
    *) echo "GitHub did not say whether #$pr conflicts. The next queue run asks again." ;;
  esac
done <<<"$prs"
