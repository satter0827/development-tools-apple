#!/usr/bin/env bash
set -euo pipefail
base=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$base.insteadOf"
export GIT_CONFIG_VALUE_0=https://github.com/satter0827/development-tools-apple.git
unset APPLE_TOOLS_PATH
git init -q -b develop "$scratch/product"
cd "$scratch/product"
"$base/scripts/install" "$PWD"
printf 'check-full:\n\t@echo ok\n' > Makefile
revision=$(cat .apple-tools-version)
cache=$PWD/.build/apple-tools/$revision
# A previous process may have stopped before publishing its checkout.
mkdir -p "$cache"
scripts/apple-tools check > "$scratch/left" &
first=$!
scripts/apple-tools check > "$scratch/right" &
second=$!
wait "$first"
wait "$second"
grep -Fx ok "$scratch/left"
grep -Fx ok "$scratch/right"
test "$(git -C "$cache/package" rev-parse HEAD)" = "$revision"
changes=$(git -C "$cache/package" status --porcelain)
test -z "$changes"
printf 'incomplete index' > "$scratch/index"
if GIT_INDEX_FILE="$scratch/index" scripts/apple-tools check; then
  echo 'Unreadable package index was accepted.' >&2
  exit 1
fi
echo modified >> "$cache/package/Package.swift"
if scripts/apple-tools check; then exit 1; fi
