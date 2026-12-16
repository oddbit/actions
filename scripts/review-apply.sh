#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/workflows.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Posts Claude's review on the pull request. Claude only writes the file; the comment is
# posted here, so it does not depend on Claude and Claude needs no right to comment.
#
#   .agent-tmp/review.md    the review
#
# The new review replaces the last one: older review comments are hidden as outdated, so a
# pull request shows one current review and the thread keeps its history. A review of a commit
# that is no longer the head of the pull request is not posted.
#
# Needs: gh (GH_TOKEN), REPO=owner/name, PR, SHA. Optional: RUN_URL, AGENT_LOGIN.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
: "${PR:?PR is required}"
: "${SHA:?SHA is required}"
REVIEW_FILE="${REVIEW_FILE:-.agent-tmp/review.md}"
MARKER='<!-- agent-review -->'

if [[ ! -s "$REVIEW_FILE" ]]; then
  echo "::error::Claude wrote no review for #$PR." >&2
  exit 1
fi

info=$(gh api "repos/$REPO/pulls/$PR")
if [[ "$(jq -r '.head.sha' <<<"$info")" != "$SHA" ]]; then
  echo "#$PR moved on from ${SHA:0:7}. The review is not posted, the newer run reviews the new head."
  exit 0
fi

footer="Reviewed by Claude at \`${SHA:0:7}\`."
if [[ -n "${RUN_URL:-}" ]]; then
  footer+=" Screenshots are in the [run]($RUN_URL)."
fi
if [[ "$(jq -r '.user.login' <<<"$info")" == "${AGENT_LOGIN:-claude[bot]}" ]]; then
  footer+=" To have Claude fix a point, comment with its number."
fi

old=$(gh api "repos/$REPO/issues/$PR/comments" --paginate \
  --jq ".[] | select(.user.login == \"github-actions[bot]\" and (.body | startswith(\"$MARKER\"))) | .node_id")
body=$(mktemp)
{
  echo "$MARKER"
  cat "$REVIEW_FILE"
  echo
  echo "---"
  echo "$footer"
} > "$body"
gh pr comment "$PR" --repo "$REPO" --body-file "$body"
rm -f "$body"
for id in $old; do
  # shellcheck disable=SC2016 # GraphQL variables, not shell
  gh api graphql -f id="$id" -f query='
    mutation($id: ID!) {
      minimizeComment(input: {subjectId: $id, classifier: OUTDATED}) { clientMutationId }
    }' --silent || true
done
