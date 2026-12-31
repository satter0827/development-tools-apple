#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cd "$(git rev-parse --show-toplevel)"
base=$(git merge-base origin/develop HEAD 2>/dev/null || :)
scope=full
if [[ -n $base && -f .github/development-files ]]; then
  scratch=$(mktemp -d)
  trap 'rm -rf -- "$scratch"' EXIT
  git diff --no-renames --name-status -z "$base" -- > "$scratch/status"
  git ls-files -z --others --exclude-standard > "$scratch/new"
  if [[ ! -s $scratch/new ]]; then
    jq -Rs 'split("\u0000") | map(select(length>0)) | . as $items | [range(0;length;2) as $i |
      {filename:$items[$i+1],status:(if $items[$i]=="M" then "modified" else "changed" end)}]' \
      "$scratch/status" > "$scratch/paths"
    scope=$(bash "$here/checks.sh" scope "$scratch/paths" .github/development-files)
  fi
fi
echo "検査範囲: $scope"
case $scope in
  docs) make check-metadata ;;
  development) make check-development ;;
  full) make check-full ;;
  *) exit 1 ;;
esac
