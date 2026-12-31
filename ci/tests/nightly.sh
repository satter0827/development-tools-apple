#!/usr/bin/env bash
set -euo pipefail
base=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
export HOME=$scratch DEVELOPER_DIR
DEVELOPER_DIR=$(xcode-select -p 2>/dev/null || echo /example)
export GIT_CONFIG_NOSYSTEM=1
git init -q -b develop "$scratch/remote"
cd "$scratch/remote"
git config user.name Example
git config user.email example@example.invalid
printf 'check-full:\n\t@test ! -f fail\n' > Makefile
echo version > .apple-tools-version
git add .
git commit -qm initial
mkdir "$scratch/bin"
for name in swift sw_vers xcodebuild; do
  printf '#!/bin/sh\necho example\n' > "$scratch/bin/$name"
done
printf '%s\n' '#!/bin/sh' 'echo "{\"runtimes\":[{\"isAvailable\":true,\"identifier\":\"iOS\",\"buildversion\":\"1\"}]}"' > "$scratch/bin/xcrun"
chmod +x "$scratch"/bin/*
export PATH="$scratch/bin:$PATH"
# Redirect the example remote locally for transport only.
export GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="url.file://$scratch/remote.insteadOf"
export GIT_CONFIG_VALUE_0=https://github.com/example/fixture.git
run() { bash "$base/ci/nightly.sh" example/fixture "$scratch/state"; }
run
run | grep -q '同じ内容'
touch fail
git add fail
git commit -qm fail
if run; then exit 1; fi
if run; then exit 1; fi
git rm -q fail
git commit -qm recover
run
SIMULATOR_RUNTIME=iOS-18-0 run | grep -q '検査記録'
printf '#!/bin/sh\nexit 1\n' > "$scratch/bin/xcodebuild"
if run; then exit 1; fi
