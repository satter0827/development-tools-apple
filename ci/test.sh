#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
git clone --quiet --local --no-checkout "$PWD" "$scratch/project"
cp -R ci "$scratch/project/"
cd "$scratch/project"
ln -s "$PWD/ci/tests/api.sh" "$scratch/gh"
export PATH="$scratch:$PATH" RUNNER_TEMP=$scratch GITHUB_OUTPUT=$scratch/output GITHUB_EVENT_PATH=$scratch/event
export GITHUB_REPOSITORY=sample/project GITHUB_REF_NAME=develop GITHUB_EVENT_NAME=pull_request
export GITHUB_RUN_ID=20 GITHUB_RUN_ATTEMPT=1 METADATA_RESULT=success BRANCH=task
export BASE=1111111111111111111111111111111111111111 HEAD=2222222222222222222222222222222222222222
export GITHUB_SHA=3333333333333333333333333333333333333333 TREE=4444444444444444444444444444444444444444
export SELECTED=5555555555555555555555555555555555555555
export XCODE_CLOUD_APP_ID=111 DEVICE_APPROVAL_APP_ID=222 PR_RUNS='[]'
export XCODE_FULL_CHECKS='["full phone","full mac"]' XCODE_RELEASE_CHECKS='["release phone","release mac"]'
export XCODE_DEVELOPMENT_CHECKS='["phone","mac"]'
export CLOUD_NAMES=$XCODE_DEVELOPMENT_CHECKS
export FILES='[{"filename":"Sources/Title.swift","status":"modified"}]'
TOOLS_SHA=$(git rev-parse HEAD)
export TOOLS_SHA

request() {
  jq -cn --argjson draft "$1" '
    def repo: {id:42,full_name:env.GITHUB_REPOSITORY};
    {number:7,head:{sha:env.HEAD,ref:env.BRANCH,repo:repo},base:{sha:env.BASE,ref:env.GITHUB_REF_NAME,repo:repo},
      draft:$draft,merged:(env.GITHUB_EVENT_NAME=="push"),merge_commit_sha:env.GITHUB_SHA,
      state:"open",changed_files:1}' > "$scratch/request"
  jq -c '{number:7,pull_request:.,before:env.BASE}' "$scratch/request" > "$GITHUB_EVENT_PATH"
}
verify() {
  : > "$GITHUB_OUTPUT"
  bash ci/checks.sh verify
}
reject() {
  local reason=$1
  shift
  if "$@" >"$scratch/log" 2>&1; then echo "Expected failure: $reason"; exit 1; fi
  grep -Fq "$reason" "$scratch/log" || { cat "$scratch/log"; exit 1; }
}
accept() {
  verify
  jq -e --arg kind "$1" --arg scope "$2" '.kind==$kind and .scope==$scope' "$scratch/proof.json" >/dev/null
  grep -Eq "^name=$1-7-$GITHUB_RUN_ATTEMPT-[a-f0-9]{64}$" "$GITHUB_OUTPUT"
  local prefix="$scratch/repos/$GITHUB_REPOSITORY/actions/runs"
  mkdir -p "$prefix"
  cut -d= -f2 "$GITHUB_OUTPUT" > "$prefix/$GITHUB_RUN_ID.name"
}

request true
accept draft development
request false
METADATA_RESULT=skipped reject 文書と設定 verify
ANCESTOR=$TREE reject 最新の統合先 verify
PIN=$HEAD reject 固定版 verify
XCODE_CLOUD_APP_ID=15368 reject GitHub verify
CLOUD_NAMES='["phone"]' reject 両OS verify
EXTRA='[{"id":9,"name":"phone","conclusion":"failure"}]' reject 最新の検査 verify
CHECK_HEAD=$BASE reject 最新の検査 verify
CLOSED_CHECKS=true reject 両コミット verify
PRIOR=failure CLOUD_NAMES=$XCODE_FULL_CHECKS accept development full
FILES='[{"filename":"README.md","status":"modified"}]' accept development docs
for change in \
  '{"filename":"README.md","status":"removed"}' \
  '{"filename":"Sources/Title.swift","status":"added"}' \
  '{"filename":"README.md","previous_filename":"config","status":"renamed"}' \
  '{"filename":"Sources/Unknown.swift","status":"modified"}' \
  '{"filename":"docs/public/README.md","status":"modified"}'; do
  FILES="[$change]" CLOUD_NAMES=$XCODE_FULL_CHECKS accept development full
done
accept development development
export GITHUB_EVENT_NAME=push PR_RUNS='[20]' GITHUB_RUN_ID=21
request false
MERGED_TREE=$BASE reject 親コミット verify
EXPIRED=true reject 検査記録 verify
ATTEMPT=2 reject 検査記録 verify
accept merged development
CLOSED_CHECKS=true accept merged development
CLOSED_CHECKS=true CHECK_TIME=tomorrow reject 検査記録 verify
CLOSED_CHECKS=true EXPIRED=true reject 検査記録 verify
LINKED_PR=8 reject 両コミット verify
GITHUB_RUN_ATTEMPT=2 reject 最新の検査 verify
GITHUB_RUN_ATTEMPT=2 CHECK_HEAD=$GITHUB_SHA CLOUD_NAMES=$XCODE_FULL_CHECKS accept merged full

export GITHUB_REF_NAME=main BRANCH=release/1.2.3-rc.1 GITHUB_EVENT_NAME=pull_request
export GITHUB_RUN_ID=30 PR_RUNS='[]' CLOUD_NAMES=$XCODE_RELEASE_CHECKS
request true
PRIOR=failure reject 合格記録 verify
CLOSED_CHECKS=true reject 両コミット verify
accept candidate release
export PR_RUNS='[30]'
approval=$(bash ci/candidate.sh "$GITHUB_REPOSITORY" 7)
jq -e '.repository_id == 42 and .pr == 7 and .run_id == 30 and .attempt == 1 and
  .version == "1.2.3" and .build == "4" and .external_id == ("42:7:"+env.BASE+":"+env.HEAD+":30:1")' \
  <<< "$approval" >/dev/null

export GITHUB_RUN_ID=31
request false
reject 実機承認 verify
export APPROVAL="42:7:$BASE:$HEAD:30:1"
DEVICE_APPROVAL_APP_ID=15368 reject 実機承認 verify
OWNER=333 reject 最新の検査 verify
ATTEMPT=2 reject 検査記録 verify
accept release release
export GITHUB_RUN_ID=32 PR_RUNS='[30,31]'
accept release release
PR_RUNS='[31]' reject 候補の検査 verify
PR_RUNS='[30,31,33]' reject 検査記録 verify
export GITHUB_EVENT_NAME=push GITHUB_RUN_ID=34 PR_RUNS='[30,31,32]'
request false
APPROVAL=stale reject 実機承認 verify
accept merged release
CLOSED_CHECKS=true accept merged release
CLOSED_CHECKS=true APPROVAL=stale reject 実機承認 verify
CLOSED_CHECKS=true CHECK_TIME=tomorrow reject 検査記録 verify
LINKED_PR=8 reject 両コミット verify
echo 'CI verification tests passed.'

mkdir "$scratch/local"
base=$PWD
cd "$scratch/local"
git init -q -b develop
mkdir -p .github Sources
printf 'Sources/Title.swift\n' > .github/development-files
printf 'title\n' > Sources/Title.swift
printf 'guide\n' > README.md
printf 'check-metadata check-development check-full:\n\t@echo selected-$@\n' > Makefile
git add .
git -c user.name=Fixture -c user.email=fixture@example.invalid commit -qm fixture
git update-ref refs/remotes/origin/develop HEAD
local_check() {
  bash "$base/ci/local-check.sh" | grep -Fx "selected-check-$1"
}
local_check full
echo more >> README.md
local_check metadata
echo more >> Sources/Title.swift
local_check development
touch other
local_check full
git add other
local_check full
