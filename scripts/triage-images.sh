#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/workflows.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Saves the screenshots of an issue and its comments, so Claude can look at them.
#
#   triage-images.sh <issue> <directory>     prints the number of images saved
#
# A private repository's attachments need a signed link. GitHub puts one, valid for a few
# minutes, in the rendered HTML of the issue, so the links are taken from there. Only
# GitHub's own attachment hosts are fetched, and no token is sent to them.
#
# Needs: gh (GH_TOKEN), curl, file, REPO=owner/name.
set -euo pipefail

: "${REPO:?REPO=owner/name is required}"
issue="${1:?issue number}"
dir="${2:?directory}"
MAX_IMAGES="${MAX_IMAGES:-12}"

mkdir -p "$dir"
html=$(mktemp)
trap 'rm -f "$html"' EXIT
{
  gh api -H "Accept: application/vnd.github.full+json" "repos/$REPO/issues/$issue" --jq '.body_html // ""'
  gh api -H "Accept: application/vnd.github.full+json" "repos/$REPO/issues/$issue/comments" --paginate --jq '.[].body_html // ""'
} > "$html"

hosts='(private-user-images\.githubusercontent\.com|user-images\.githubusercontent\.com|github\.com/user-attachments)'
urls=$(grep -oE "<img[^>]+src=\"https://$hosts/[^\"]+\"" "$html" \
  | sed -E 's/.*src="([^"]+)"/\1/; s/&amp;/\&/g' | awk '!seen[$0]++' | head -n "$MAX_IMAGES" || true)

saved=0
n=0
while IFS= read -r url; do
  [[ -n "$url" ]] || continue
  n=$((n + 1))
  f="$dir/screenshot-$n"
  if ! curl -sfL --max-time 30 --max-filesize 10000000 -o "$f" "$url"; then
    rm -f "$f"
    continue
  fi
  case "$(file -b --mime-type "$f")" in
    image/png) mv "$f" "$f.png" ;;
    image/jpeg) mv "$f" "$f.jpg" ;;
    image/gif) mv "$f" "$f.gif" ;;
    image/webp) mv "$f" "$f.webp" ;;
    *) rm -f "$f"; continue ;;
  esac
  saved=$((saved + 1))
done <<<"$urls"

echo "$saved"
