#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/workflows.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Puts Claude's triage verdict on the issue. Claude only writes two files; the labels and the
# comment are set here, so they do not depend on Claude.
#
#   .agent-tmp/verdict      `ready`, or one or both of `needs-decision` `needs-info`
#   .agent-tmp/comment.md   the triage comment, or absent when the last one still holds
#
# The new comment replaces the last one: older triage comments are hidden as outdated, so an
# issue shows one current verdict and the thread keeps its history.
#
# Prints queue=true|false (the workflow appends it to $GITHUB_OUTPUT): whether the issue is
# now accepted and ready, so the agent queue has something to start.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name, ISSUE.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
: "${ISSUE:?ISSUE is required}"
VERDICT_FILE="${VERDICT_FILE:-.agent-tmp/verdict}"
COMMENT_FILE="${COMMENT_FILE:-.agent-tmp/comment.md}"
MARKER='<!-- agent-triage -->'

if [[ ! -s "$VERDICT_FILE" ]]; then
  echo "::error::Claude wrote no verdict for #$ISSUE." >&2
  exit 1
fi
verdict=$(tr -s '[:space:],' ' ' < "$VERDICT_FILE" | sed -E 's/^ //; s/ $//')
case "$verdict" in
  ready | needs-decision | needs-info | "needs-decision needs-info" | "needs-info needs-decision") ;;
  *)
    echo "::error::Not a verdict for #$ISSUE: '$verdict'" >&2
    exit 1
    ;;
esac

labels=$(gh api "repos/$REPO/issues/$ISSUE" --jq '[.labels[].name]')
has() { jq -e --arg l "$1" 'index($l) != null' <<<"$labels" >/dev/null; }

for l in ready needs-decision needs-info; do
  if [[ " $verdict " == *" $l "* ]]; then
    has "$l" || gh api -X POST "repos/$REPO/issues/$ISSUE/labels" -f "labels[]=$l" --silent
  elif has "$l"; then
    gh api -X DELETE "repos/$REPO/issues/$ISSUE/labels/$l" --silent
  fi
done
if has triage-pending; then
  gh api -X DELETE "repos/$REPO/issues/$ISSUE/labels/triage-pending" --silent
fi

if [[ "$verdict" == "ready" ]]; then
  if has accepted; then
    footer="This issue is \`accepted\` and \`ready\`: the agent queue picks it up."
  else
    footer="Add the label \`accepted\` to hand this issue to the agent."
  fi
elif has accepted; then
  footer="\`accepted\` is set, but the agent does not start until this issue is \`ready\`. Answer in a comment or edit the issue, and triage runs again by itself."
else
  footer="Answer in a comment or edit the issue, and triage runs again by itself."
fi

if [[ -s "$COMMENT_FILE" ]]; then
  old=$(gh api "repos/$REPO/issues/$ISSUE/comments" --paginate \
    --jq ".[] | select(.user.login == \"github-actions[bot]\" and (.body | startswith(\"$MARKER\"))) | .node_id")
  body=$(mktemp)
  {
    echo "$MARKER"
    cat "$COMMENT_FILE"
    echo
    echo "---"
    echo "$footer"
  } > "$body"
  gh issue comment "$ISSUE" --repo "$REPO" --body-file "$body" >&2
  rm -f "$body"
  for id in $old; do
    # shellcheck disable=SC2016 # GraphQL variables, not shell
    gh api graphql -f id="$id" -f query='
      mutation($id: ID!) {
        minimizeComment(input: {subjectId: $id, classifier: OUTDATED}) { clientMutationId }
      }' --silent || true
  done
fi

echo "#$ISSUE: $verdict" >&2
if [[ "$verdict" == "ready" ]] && has accepted; then
  echo "queue=true"
else
  echo "queue=false"
fi
