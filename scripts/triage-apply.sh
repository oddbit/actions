#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Puts Claude's triage verdict on the issue. Claude only writes two files; the labels and the
# comment are set here, so they do not depend on Claude.
#
#   .agent-tmp/verdict      `ready`, or one or both of `needs-decision` `needs-info`, or
#                           `not-an-issue` where CLOSE_NON_ISSUES=true, or
#                           `duplicate <number>` where CLOSE_DUPLICATES=true
#   .agent-tmp/comment.md   the triage comment, or absent when the last one still holds
#
# `not-an-issue` is for a report that is not a defect or a task: it works as intended, or it is
# a mistake in use. The comment explains why, and the issue is closed as not planned. It needs
# a comment, since closing without a word is never the answer.
#
# `duplicate <number>` is for a report that another issue already covers. The number is the
# original's. It is checked here: it must be another issue of this repository, not a pull
# request. The issue gets the label `duplicate`, the comment with a link to the original that
# this script adds, and is closed as a duplicate. It needs a comment too.
#
# The new comment replaces the last one: older triage comments are hidden as outdated, so an
# issue shows one current verdict and the thread keeps its history.
#
# The marker line and the closing line under the comment are added here. Claude reads its
# earlier triage comments, which have both, and often writes them into the new one as well:
# those are taken out first, so a comment has each once.
#
# Prints queue=true|false (the workflow appends it to $GITHUB_OUTPUT): whether the issue is
# now accepted and ready, so the agent queue has something to start.
#
# Needs: gh (GH_TOKEN), jq, REPO=owner/name, ISSUE. Optional: CLOSE_NON_ISSUES=true,
# CLOSE_DUPLICATES=true.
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
original=""
if [[ "$verdict" =~ ^duplicate\ #?([0-9]+)$ ]]; then
  original="${BASH_REMATCH[1]}"
  verdict="duplicate"
elif [[ "$verdict" == duplicate* ]]; then
  verdict="duplicate"
fi
case "$verdict" in
  ready | needs-decision | needs-info | "needs-decision needs-info" | "needs-info needs-decision") ;;
  not-an-issue)
    if [[ "${CLOSE_NON_ISSUES:-false}" != "true" ]]; then
      echo "::error::The verdict not-an-issue is not allowed in this repository (#$ISSUE)." >&2
      exit 1
    fi
    if [[ ! -s "$COMMENT_FILE" ]]; then
      echo "::error::not-an-issue for #$ISSUE came without a comment. The issue is not closed." >&2
      exit 1
    fi
    ;;
  duplicate)
    if [[ "${CLOSE_DUPLICATES:-false}" != "true" ]]; then
      echo "::error::The verdict duplicate is not allowed in this repository (#$ISSUE)." >&2
      exit 1
    fi
    if [[ ! -s "$COMMENT_FILE" ]]; then
      echo "::error::duplicate for #$ISSUE came without a comment. The issue is not closed." >&2
      exit 1
    fi
    if [[ -z "$original" ]]; then
      echo "::error::duplicate for #$ISSUE names no original issue. Write it as: duplicate <number>." >&2
      exit 1
    fi
    if [[ "$original" == "$ISSUE" ]] \
      || [[ "$(gh api "repos/$REPO/issues/$original" --jq 'has("pull_request") | not' 2>/dev/null)" != "true" ]]; then
      echo "::error::#$original is not another issue of this repository. #$ISSUE is not closed as its duplicate." >&2
      exit 1
    fi
    ;;
  *)
    echo "::error::Not a verdict for #$ISSUE: '$verdict'" >&2
    exit 1
    ;;
esac

# `triage-apply.sh check` stops here: it says whether the verdict is one this script would
# apply, and changes nothing. The workflow asks before it decides on a second try.
[[ "${1:-}" != "check" ]] || exit 0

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

if [[ "$verdict" == "duplicate" ]]; then
  footer="Closed as a duplicate of #$original, where this is followed. If it is not the same thing, reply with what differs and a maintainer will reopen the issue."
elif [[ "$verdict" == "not-an-issue" ]]; then
  footer="Closed, since nothing here needs changing in this project. If that is wrong, reply with what is missing from the explanation above and a maintainer will reopen the issue."
elif [[ "$verdict" == "ready" ]]; then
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

# Claude's comment without what this script adds: no marker line anywhere, and at the end no
# closing line of an earlier comment, no rule above it and no blank lines.
own_text() {
  awk -v marker="$MARKER" '
    # The whole closing line and nothing else: a line Claude wrote that only starts or
    # ends like one stays.
    function closing(l) {
      return l ~ /^(`accepted` is set, but the agent does not start until this issue is `ready`\. )?Answer in a comment or edit the issue, and triage runs again by itself\.$/ \
        || l ~ /^Add the label `accepted` to hand this issue to the agent\.$/ \
        || l ~ /^This issue is `accepted` and `ready`: the agent queue picks it up\.$/ \
        || l ~ /^Closed as a duplicate of #[0-9]+, where this is followed\. If it is not the same thing, reply with what differs and a maintainer will reopen the issue\.$/ \
        || l ~ /^Closed, since nothing here needs changing in this project\. If that is wrong, reply with what is missing from the explanation above and a maintainer will reopen the issue\.$/
    }
    { sub(/\r$/, ""); t = $0; gsub(/^[ \t]+|[ \t]+$/, "", t) }
    t == marker { next }
    { line[++n] = $0; trimmed[n] = t }
    END {
      while (n > 0) {
        if (trimmed[n] == "") { n--; continue }
        # A closing line Claude wrapped takes two lines.
        wrapped = n > 1 && trimmed[n - 1] != "" && closing(trimmed[n - 1] " " trimmed[n])
        if (closing(trimmed[n]) || wrapped) {
          n -= wrapped ? 2 : 1
          while (n > 0 && trimmed[n] == "") n--
          if (n > 0 && trimmed[n] ~ /^(---+|\*\*\*+|___+)$/) n--
          continue
        }
        break
      }
      first = 1
      while (first <= n && trimmed[first] == "") first++
      for (i = first; i <= n; i++) print line[i]
    }'
}

if [[ -s "$COMMENT_FILE" ]]; then
  old=$(gh api "repos/$REPO/issues/$ISSUE/comments" --paginate \
    --jq ".[] | select(.user.login == \"github-actions[bot]\" and (.body | startswith(\"$MARKER\"))) | .node_id")
  body=$(mktemp)
  {
    echo "$MARKER"
    own_text < "$COMMENT_FILE"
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

if [[ "$verdict" == "not-an-issue" ]]; then
  gh api -X POST "repos/$REPO/issues/$ISSUE/labels" -f "labels[]=not-an-issue" --silent || true
  gh issue close "$ISSUE" --repo "$REPO" --reason "not planned" >&2
fi

if [[ "$verdict" == "duplicate" ]]; then
  gh api -X POST "repos/$REPO/issues/$ISSUE/labels" -f "labels[]=duplicate" --silent || true
  gh api -X PATCH "repos/$REPO/issues/$ISSUE" -f state=closed -f state_reason=duplicate --silent \
    || gh issue close "$ISSUE" --repo "$REPO" --reason "not planned" >&2
fi

echo "#$ISSUE: $verdict${original:+ of #$original}" >&2
if [[ "$verdict" == "ready" ]] && has accepted; then
  echo "queue=true"
else
  echo "queue=false"
fi
