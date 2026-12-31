#!/usr/bin/env bash
# Run only on a dedicated Mac against a trusted repository's protected develop branch.
set -euo pipefail
umask 077
[[ $# == 2 && $1 =~ ^[A-Za-z0-9_-]+/[A-Za-z0-9_-][A-Za-z0-9_.-]*$ && $2 == /* ]] || {
  echo 'Usage: ci/nightly.sh OWNER/REPO ABSOLUTE_PRIVATE_DIRECTORY' >&2; exit 2;
}
repo=$1
root=$2/$repo
mkdir -p "$root"
mkdir "$root/running" || { echo '同じ製品の検査が進行中です。' >&2; exit 1; }
trap 'rmdir "$root/running"' EXIT
url=https://github.com/$repo.git
if [[ ! -e $root/source ]]; then
  git clone --quiet --no-checkout --single-branch --branch develop "$url" "$root/source"
fi
cd "$root/source"
[[ $(git config --local --get remote.origin.url) == "$url" ]]
if git rev-parse --quiet --verify HEAD >/dev/null && [[ -e .apple-tools-version ]]; then
  [[ -z $(git status --porcelain) ]] || { echo '検査専用の作業場所に変更があります。' >&2; exit 1; }
fi
git fetch --quiet --no-tags origin refs/heads/develop:refs/remotes/origin/develop
head=$(git rev-parse --verify 'refs/remotes/origin/develop^{commit}')
git checkout --quiet --detach "$head"
[[ -z $(git status --porcelain) && -f .apple-tools-version ]]
# Only use the pinned package. Do not pass credentials or developer overrides into the build.
unset APPLE_TOOLS_PATH GH_TOKEN GITHUB_TOKEN SIMULATOR_ID
fingerprint=$(
  {
    git rev-parse 'HEAD^{tree}' || exit 1
    sw_vers || exit 1
    xcodebuild -version || exit 1
    swift --version || exit 1
    xcrun simctl list runtimes -j | jq -ceS '[.runtimes[]|select(.isAvailable)|{identifier,buildversion}]|sort_by(.identifier)|select(length>0)' || exit 1
    printf '%s\n' "${SIMULATOR_RUNTIME:-iOS-27-3}" "${SIMULATOR_MODEL:-iPhone 17e}" "${DEVELOPER_DIR:-}"
  } | shasum -a 256 | cut -d' ' -f1
)
if [[ -f $root/success && $(cat "$root/success") == "$fingerprint" ]]; then
  echo '同じ内容と環境の全件検査が完了しています。'
  exit 0
fi
run=$(mktemp -d "$root/run.XXXXXXXX")
printf '%s\n' "$head" "$fingerprint" > "$run/input"
echo "検査記録 $run"
env -i PATH="$PATH" HOME="$HOME" USER="$(id -un)" TMPDIR="${TMPDIR:-/tmp}" \
  LANG="${LANG:-en_US.UTF-8}" DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}" \
  SIMULATOR_RUNTIME="${SIMULATOR_RUNTIME:-iOS-27-3}" SIMULATOR_MODEL="${SIMULATOR_MODEL:-iPhone 17e}" \
  make check-full > "$run/output.log" 2>&1
[[ $(git rev-parse HEAD) == "$head" && -z $(git status --porcelain) ]]
printf '%s\n' "$fingerprint" > "$run/success"
cp "$run/success" "$root/running/success"
mv "$root/running/success" "$root/success"
