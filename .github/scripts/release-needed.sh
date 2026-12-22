#!/usr/bin/env bash
# Is a new release needed for one app? Compares with the last release of that
# app, so a skipped or cancelled build is never lost.
#   release-needed.sh <tag prefix> <revision> <path regex>
# Prints "yes" or "no". Needs GH_TOKEN and GH_REPO.
set -euo pipefail
prefix=$1 revision=$2 paths=$3
last=$(gh api "repos/$GH_REPO/releases?per_page=100" \
  --jq "[.[] | select(.draft | not) | select(.tag_name | startswith(\"$prefix\"))] | max_by(.tag_name | ltrimstr(\"$prefix\") | tonumber) | .target_commitish // empty")
if [ -z "$last" ]; then echo yes; exit 0; fi
files=$(gh api "repos/$GH_REPO/compare/$last...$revision" --jq '.files[].filename')
# GitHub lists at most 300 files: then nobody knows, so release.
if [ "$(printf '%s\n' "$files" | wc -l)" -ge 300 ]; then echo yes; exit 0; fi
if printf '%s\n' "$files" | grep -Eq "$paths"; then echo yes; else echo no; fi
