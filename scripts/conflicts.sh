#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Starts the feedback workflow on every open agent PR that conflicts with its base branch
# and does not wait for a person (conflict-state.sh says which).
#
# GitHub runs no pull_request workflow on a PR with a conflict and sends no event when one
# appears, so nothing else would ever start on it. The queue calls this on each of its runs.
# That also finds a person's answer that started no run of its own.
#
#   merge-conflict                        the label of a PR whose conflict is not resolved.
#                                         Only for people to see: nothing is decided by it.
#                                         The feedback workflow sets it; it comes off here
#                                         when the conflict is gone.
#   feedback-pending, feedback-resuming   skipped: the queue hands that PR over anyway, and
#                                         the feedback run looks for a conflict itself.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name, REF (the branch that holds the caller files).
# Optional: AGENT_LOGIN, and what conflict-state.sh takes.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
: "${REF:?REF is required}"
export AGENT_LOGIN="${AGENT_LOGIN:-claude[bot]}"
here=$(cd "$(dirname "$0")" && pwd)

# In a public repository only the people of the project can answer for a conflict.
if [[ -z "${PUBLIC:-}" ]]; then
  PUBLIC=$(gh api "repos/$REPO" --jq '.visibility == "public"')
fi
export PUBLIC

# shellcheck disable=SC2016 # jq variables, not shell
prs=$(gh api "repos/$REPO/pulls?state=open&per_page=100" --paginate \
  --jq '.[] | select(.user.login == env.AGENT_LOGIN) | [.labels[].name] as $l
    | select($l | index("feedback-pending") or index("feedback-resuming") | not)
    | [.number, ($l | index("merge-conflict") != null)] | @tsv')

# Asking is what makes GitHub work it out, so ask for all of them before waiting for one.
while IFS=$'\t' read -r pr _; do
  [[ -z "$pr" ]] || gh api "repos/$REPO/pulls/$pr" --silent || true
done <<<"$prs"

failed=0
while IFS=$'\t' read -r pr labeled; do
  [[ -n "$pr" ]] || continue
  if ! state=$(bash "$here/conflict-state.sh" "$pr"); then
    echo "::warning::Could not read #$pr. The next queue run tries again."
    failed=1
    continue
  fi
  case "$(sed -n 's/^conflict=//p' <<<"$state")" in
    yes)
      gh workflow run agent-feedback.yml --repo "$REPO" --ref "$REF" -f pr="$pr" >/dev/null
      echo "#$pr conflicts with its base branch: feedback started."
      ;;
    waiting) echo "#$pr conflicts with its base branch and waits for a person." ;;
    no)
      if [[ "$labeled" == "true" ]]; then
        gh api -X DELETE "repos/$REPO/issues/$pr/labels/merge-conflict" --silent || true
        echo "#$pr no longer conflicts with its base branch."
      fi
      ;;
    *) echo "GitHub did not say whether #$pr conflicts. The next queue run asks again." ;;
  esac
done <<<"$prs"
exit "$failed"
