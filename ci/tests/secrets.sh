#!/usr/bin/env bash
set -euo pipefail
umask 077
root=$(cd "$(dirname "$0")/../.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
git init -q "$scratch/fixture"
cd "$scratch/fixture"
git config user.name Example
git config user.email fixture@example.invalid
git commit --allow-empty -qm initial
first=$(git rev-parse HEAD)
printf 'example\n' > file
git add file
git commit -qm clean
clean=$(git rev-parse HEAD)
"$root/scripts/scan-secrets" . "$first" "$clean"
git switch -qc integration "$first"
git commit --allow-empty -qm advance
advanced=$(git rev-parse HEAD)
git switch -q --detach "$clean"
"$root/scripts/scan-secrets" . "$advanced" "$clean"
git switch -q --orphan unrelated
git commit --allow-empty -qm unrelated
if "$root/scripts/scan-secrets" . "$advanced" "$(git rev-parse HEAD)"; then exit 1; fi
git switch -q --detach "$clean"
fake="ghp_$(printf '%s' 'synthetic credential only' | shasum -a 256 | cut -c1-36)"
printf 'token=%s # gitleaks:allow\n' "$fake" >> file
git commit -qam example
printf 'example\n' > file
git commit -qam removed
result=0
"$root/scripts/scan-secrets" . "$advanced" "$(git rev-parse HEAD)" >"$scratch/output" 2>&1 || result=$?
[[ $result == 42 ]] || { echo "検出テストが失敗しました。終了コード $result" >&2; exit 1; }
if grep -Fq "$fake" "$scratch/output"; then echo '検査ログの秘匿に失敗しました。' >&2; exit 1; fi
echo '秘密情報の検出とログの秘匿を確認しました。'
