#!/usr/bin/env bash
# Copyright (c) Oddbit (https://oddbit.id)
#
# This file is part of oddbit/actions.
# Licensed under the Apache License, Version 2.0. See LICENSE and NOTICE.
#
# Saves what people attached to issues and pull requests, so Claude can look at it: Claude
# cannot open an attachment itself.
#
#   attachments.sh <directory> <number>...      numbers of issues and pull requests
#
# Read from each: the body, the comments and, for a pull request, its reviews and inline
# comments. Saved in the order they appear:
#
#   Images     NN-<alt text>.png|jpg|gif|webp. A private repository's images need a signed
#              link. GitHub puts one, valid for a few minutes, in the rendered HTML, so the
#              links are taken from there and no token is sent.
#   Files      ZIP, HTML and the like. For a private repository GitHub serves these only
#              to a person's token: the workflow's own token (and any app's) gets 404. So
#              the download uses ATTACHMENTS_TOKEN, a personal access token of someone who
#              can read the repository. Without it the file is skipped with a warning.
#   Release    every asset of the release DESIGN_RELEASE (default `design`), if it exists.
#              That is where the latest export of the design prototype is kept.
#
# ZIPs are unpacked into a folder of their own. Embedded base64 data (fonts, images) is cut
# out of HTML, CSS and SVG, so the files are small enough to read.
#
# Nothing here fails the run: what cannot be fetched is a warning. Prints what was saved.
#
# FILES_FROM=collaborators takes files only from what the repository's owner, members and
# collaborators wrote. Someone from outside can then give images and nothing else: a file
# they attached is not fetched or unpacked. Triage uses this.
#
# Needs: gh (GH_TOKEN), curl, file, unzip, perl, REPO=owner/name. Optional: ATTACHMENTS_TOKEN,
# FILES_FROM.
set -uo pipefail

: "${REPO:?REPO=owner/name is required}"
dir="${1:?directory}"
shift
DESIGN_RELEASE="${DESIGN_RELEASE:-design}"
MAX_IMAGES="${MAX_IMAGES:-30}"

mkdir -p "$dir"
html=$(mktemp)
files_html=$(mktemp)
trap 'rm -f "$html" "$files_html"' EXIT

full() { gh api -H "Accept: application/vnd.github.full+json" "$@" 2>/dev/null || true; }
# The rendered text of the issues and pull requests. $1 is a jq filter on who wrote it.
rendered() {
  local who="$1" n
  shift
  for n in "$@"; do
    full "repos/$REPO/issues/$n" --jq "select($who) | .body_html // \"\""
    full "repos/$REPO/issues/$n/comments" --paginate --jq ".[] | select($who) | .body_html // \"\""
    # Only a pull request has these. For an issue both answer 404 and add nothing.
    full "repos/$REPO/pulls/$n/reviews" --paginate --jq ".[] | select($who) | .body_html // \"\""
    full "repos/$REPO/pulls/$n/comments" --paginate --jq ".[] | select($who) | .body_html // \"\""
  done
}
rendered 'true' "$@" > "$html"
if [[ "${FILES_FROM:-}" == "collaborators" ]]; then
  rendered '.author_association == "OWNER" or .author_association == "MEMBER" or .author_association == "COLLABORATOR"' "$@" > "$files_html"
else
  cp "$html" "$files_html"
fi

# --- Images ---------------------------------------------------------------------------
hosts='(private-user-images\.githubusercontent\.com|user-images\.githubusercontent\.com|github\.com/user-attachments/assets)'
n=0
while IFS=$'\t' read -r url alt; do
  [[ -n "$url" ]] || continue
  n=$((n + 1))
  slug=$(tr -c 'A-Za-z0-9._-' '-' <<<"$alt" | sed -E 's/-+/-/g; s/^-//; s/-$//' | cut -c1-60)
  f=$(printf '%s/%02d-%s' "$dir" "$n" "${slug:-image}")
  if ! curl -sfL --max-time 30 --max-filesize 10000000 -o "$f" "$url"; then
    echo "::warning::Could not download image $n ($alt)"
    rm -f "$f"
    continue
  fi
  case "$(file -b --mime-type "$f")" in
    image/png) mv "$f" "$f.png" ;;
    image/jpeg) mv "$f" "$f.jpg" ;;
    image/gif) mv "$f" "$f.gif" ;;
    image/webp) mv "$f" "$f.webp" ;;
    *) rm -f "$f" ;;
  esac
done < <(grep -oE "<img[^>]+>" "$html" \
  | perl -ne 'next unless m{src="(https://'"$hosts"'/[^"]+)"}; $u=$1; $a = /alt="([^"]*)"/ ? $1 : ""; $u =~ s/&amp;/&/g; ($k=$u) =~ s/\?.*//; print "$u\t$a\n" unless $seen{$k}++' \
  | head -n "$MAX_IMAGES")

# --- Files ----------------------------------------------------------------------------
file_token="${ATTACHMENTS_TOKEN:-${GH_TOKEN:-}}"
while IFS= read -r url; do
  [[ -n "$url" ]] || continue
  f="$dir/$(basename "$url")"
  # curl drops the Authorization header when GitHub redirects to the storage host.
  if ! curl -sfL --max-time 120 --max-filesize 100000000 -H "Authorization: Bearer $file_token" -o "$f" "$url"; then
    if [[ -n "${ATTACHMENTS_TOKEN:-}" ]]; then
      echo "::warning::Could not download $url with ATTACHMENTS_TOKEN. The token may have expired, or its owner cannot read this repository."
    else
      echo "::warning::Could not download $url. GitHub serves a private repository's file attachments only to a person's token. Set the secret ATTACHMENTS_TOKEN, or upload the file to the release '$DESIGN_RELEASE': gh release upload $DESIGN_RELEASE <file> --clobber"
    fi
    rm -f "$f"
  fi
done < <(grep -oE 'https://github\.com/user-attachments/files/[0-9]+/[A-Za-z0-9._%+-]+' "$files_html" | awk '!seen[$0]++')

# --- The design release ---------------------------------------------------------------
if gh release view "$DESIGN_RELEASE" --repo "$REPO" >/dev/null 2>&1; then
  gh release download "$DESIGN_RELEASE" --repo "$REPO" --dir "$dir" --clobber \
    || echo "::warning::Could not download the assets of the release '$DESIGN_RELEASE'"
fi

# --- Unpack and slim down -------------------------------------------------------------
for z in "$dir"/*.zip; do
  [[ -e "$z" ]] || continue
  out="${z%.zip}"
  if unzip -o -q "$z" -d "$out"; then rm -f "$z"; else echo "::warning::Could not unpack $z"; fi
done
find "$dir" -type f \( -name '*.html' -o -name '*.htm' -o -name '*.css' -o -name '*.svg' \) -print0 \
  | xargs -0 -r perl -pi -e 's{data:[A-Za-z0-9.+/-]+;base64,[A-Za-z0-9+/=]{200,}}{data:removed}g'

echo "Saved in $dir:"
(cd "$dir" && find . -type f | sort | sed 's|^\./|  |')
[[ -n "$(find "$dir" -type f -print -quit)" ]] || echo "  nothing"
