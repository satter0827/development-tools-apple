#!/usr/bin/env bash
# Read-only verification. Never execute files from the calling repository in this process.
# The policy function accepts jq expressions with literal jq variables.
# shellcheck disable=SC2016
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "$*" >&2; exit 1; }
policy() {
  local expression=$1
  shift
  jq -L "$here" -ec "include \"policy\"; $expression" "$@"
}
api() { gh api "repos/$repository/$1" "${@:2}"; }
file_at_head() { api "contents/$1?ref=$head" -H 'Accept: application/vnd.github.raw+json'; }
commit_tree() { api "git/commits/$1" | policy '.tree.sha | select(sha)' -r; }
number() { [[ $1 =~ ^[1-9][0-9]*$ ]]; }
revision() { [[ $1 =~ ^[0-9a-f]{40}$ ]]; }

# Bind a check to the immutable run attempt. Read only artifact metadata on reuse.
receipt() {
  policy '. + {kind: $kind, run: $run}' -S --arg kind "$1" --argjson run "$2" <<< "$3"
}
artifact() {
  local digest
  digest=$(printf '%s\n' "$1" | shasum -a 256) || die '検査記録の計算に失敗しました'
  jq -er --arg hash "${digest%% *}" '"\(.kind)-\(.pr)-\(.run.attempt)-\($hash)"' <<< "$1"
}
require_receipt() {
  local expected id
  expected=$(artifact "$(receipt "$@")")
  id=$(jq -er '.id' <<< "$2")
  api "actions/runs/$id/artifacts?name=$expected" |
    policy '.artifacts | one | .expired == false and .name == $expected' --arg expected "$expected" \
      >/dev/null || die '検査記録を確認できません。対象と検査条件を確認し、再検査してください'
}

run_details() {
  api "actions/runs/$1" | policy '
    select(.head_sha == $sha and .event == $event and .repository.full_name == $repo) |
    verified_run($tools)' --arg sha "$2" --arg event "$3" --arg repo "$repository" --arg tools "$tools"
}
develop_proof() {
  local latest result
  latest=$(api "actions/workflows/checks.yml/runs?event=push&branch=develop&head_sha=$1&per_page=100" |
    policy '.workflow_runs | max_by(.run_number) | .id | select(positive)' -r) || return 1
  result=$(run_details "$latest" "$1" push) || return 1
  jq -c --arg commit "$1" '. + {commit: $commit}' <<< "$result"
}
# Never search backwards for a success after a failed, pending, or cancelled run.
previous_run() {
  local id
  id=$(policy '[.workflow_runs[] | select(.id != $current and .id != $excluded and
    .conclusion != "skipped" and .head_branch == $branch)] |
    max_by(.run_number) | .id | select(positive)' -r --argjson current "$current" \
    --argjson excluded "$1" --arg branch "$branch" <<< "$runs") || die '直近のPR検査がありません'
  run_details "$id" "$head" pull_request
}

# Reopening a PR can add multiple release checks after its last draft verification.
# Walk only completed, successful attempts. Never skip an invalid or newer candidate.
candidate_run() {
  local id run attempt job ordered
  ordered=$(policy '[.workflow_runs[] | select(.id != $current and .head_branch == $branch and
    .conclusion != "skipped")] | sort_by(.run_number) | reverse | .[].id' -r \
    --argjson current "$current" --arg branch "$branch" <<< "$runs") || return 1
  while IFS= read -r id; do
    number "$id" || return 1
    run=$(run_details "$id" "$head" pull_request) || return 1
    attempt=$(jq -er .attempt <<< "$run") || return 1
    job=$(api "actions/runs/$id/attempts/$attempt/jobs" | policy '
      [.jobs[] | select(success and (.name == "gate / candidate" or .name == "gate / release-checks"))]
      | one | .name' -r) || return 1
    if [[ $job == 'gate / candidate' ]]; then
      echo "$run"
      return 0
    fi
  done <<< "$ordered"
  return 1
}

development_scope() {
  local known=''
  if api "contents/.github?ref=$head" | jq -e 'any(.[]; .name == "development-files" and .type == "file")' >/dev/null; then
    known=$(file_at_head .github/development-files) || die '検査対象一覧を取得できません'
  fi
  api "pulls/$pr/files?per_page=100" --paginate --slurp |
    policy 'add | if length == $count then scope($known | split("\n")) else "full" end' -r \
      --argjson count "$changed" --arg known "$known"
}

case ${1:-} in
  scope)
    [[ $# == 3 ]] || die 'usage: checks.sh scope FILES.json DEVELOPMENT_FILES'
    policy 'scope($known | split("\n"))' -r --rawfile known "$3" "$2"
    exit ;;
  candidate)
    [[ $# == 3 ]] || die 'usage: candidate.sh OWNER/REPO PR'
    repository=$2 pr=$3 event=candidate current=0
    [[ $repository =~ ^[a-zA-Z0-9._-]+/[a-zA-Z0-9._-]+$ ]] || die 'リポジトリ名が不正です'
    tools=$(git -C "$here" rev-parse HEAD)
    ;;
  verify)
    repository=$GITHUB_REPOSITORY event=$GITHUB_EVENT_NAME tools=$TOOLS_SHA current=$GITHUB_RUN_ID
    if ! revision "$GITHUB_SHA" || ! number "$current" || ! number "$GITHUB_RUN_ATTEMPT"; then
      die '実行情報が不正です'
    fi
    [[ $tools == "$(git -C "$here" rev-parse HEAD)" ]] || die '基盤の版が実行元と異なります'
    case $event in
      pull_request)
        [[ $METADATA_RESULT == success ]] || die '文書と設定の検査が完了していません'
        pr=$(jq -er '.number' "$GITHUB_EVENT_PATH")
        ;;
      push)
        [[ $GITHUB_REF_NAME == main || $GITHUB_REF_NAME == develop ]] || die '統合先が不正です'
        pr=$(api "pulls?state=closed&base=$GITHUB_REF_NAME&sort=updated&direction=desc&per_page=100" |
          policy '[.[] | select(.merged_at and .merge_commit_sha == $sha)] | one | .number' -r \
            --arg sha "$GITHUB_SHA")
        ;;
      *) die '未対応のイベントです' ;;
    esac
    ;;
  *) die 'usage: checks.sh {verify|scope|candidate}' ;;
esac

if ! number "$pr" || ! revision "$tools"; then die 'PR番号か基盤の版が不正です'; fi
request=$(api "pulls/$pr" | policy '
  select(.number == $pr and .base.repo.full_name == $repo and .head.repo.full_name == $repo and
    .base.repo.id == .head.repo.id and (.base.repo.id | positive) and
    (.base.ref == "develop" or .base.ref == "main") and (.head.sha | sha) and (.base.sha | sha) and
    (.draft | type == "boolean")) |
  {repository: $repo, repository_id: .base.repo.id, pr: .number, target: .base.ref, base: .base.sha,
   head: .head.sha, branch: .head.ref, draft, state, merged, merge_commit_sha, changed_files}' \
  --arg repo "$repository" --argjson pr "$pr") || die '同じリポジトリ内のPRを指定してください'
target=$(jq -r .target <<< "$request")
base=$(jq -r .base <<< "$request")
head=$(jq -r .head <<< "$request")
branch=$(jq -r .branch <<< "$request")
draft=$(jq -r .draft <<< "$request")
changed=$(jq -r .changed_files <<< "$request")
tree=$(commit_tree "$head")

if [[ $event == push ]]; then
  base=$(policy '.before | select(sha)' -r "$GITHUB_EVENT_PATH")
  [[ $target == "$GITHUB_REF_NAME" ]] || die '統合先が一致しません'
  jq -e --arg sha "$GITHUB_SHA" '.merged == true and .merge_commit_sha == $sha' <<< "$request" >/dev/null ||
    die '統合されたPRを確認できません'
  merge=$GITHUB_SHA
else
  jq -e '.state == "open" and .merged == false' <<< "$request" >/dev/null || die 'PRが開いていません'
  if [[ $event == pull_request ]]; then
    jq -e --argjson expected "$request" '.pull_request |
      .head.sha == $expected.head and .base.sha == $expected.base and .base.ref == $expected.target and
      .draft == $expected.draft' "$GITHUB_EVENT_PATH" >/dev/null || die 'PRが更新されました'
    merge=$GITHUB_SHA
  else
    [[ $target == main && $draft == true ]] || die 'main宛てのドラフトPRが必要です'
    merge=$(policy '.merge_commit_sha | select(sha)' -r <<< "$request")
  fi
fi

api "git/commits/$merge" | jq -e --arg tree "$tree" --arg base "$base" --arg head "$head" \
  --arg event "$event" --arg target "$target" '.tree.sha == $tree and
    ([.parents[].sha] == (if $event == "push" and $target == "develop" then [$base] else [$base,$head] end))' \
  >/dev/null || die '統合時のファイルまたは親コミットが一致しません'
api "compare/$base...$head?per_page=1" | jq -e --arg base "$base" '.merge_base_commit.sha == $base' \
  >/dev/null || die '最新の統合先を変更元に取り込んでください'
[[ $(file_at_head .apple-tools-version) == "$tools" ]] || die '基盤の固定版が一致しません'
file_at_head .github/workflows/checks.yml | diff -u <(sed "s/TOOLS_REVISION/$tools/" "$here/consumer.yml") - \
  >/dev/null || die '呼び出し元の設定が基盤と一致しません'

context=$(jq -c --arg base "$base" --arg tree "$tree" --arg tools "$tools" \
  '{repository,repository_id,pr,target,base:$base,head,tree:$tree,tools:$tools}' <<< "$request")
prior=null recovery=false
if [[ $target == main ]]; then
  scope=release
  version=$(file_at_head App/Version.xcconfig | policy 'version' -Rs)
  policy 'release_branch($v.version)' --argjson v "$version" <<< "$(jq -c .branch <<< "$request")" \
    >/dev/null || die '候補ブランチ名と版が一致しません'
  selected=$(api "compare/$head...develop?per_page=1" | policy '.merge_base_commit.sha | select(sha)' -r)
  [[ $(commit_tree "$selected") == "$tree" ]] || die '候補が検査済みのdevelopと異なります'
  prior=$(develop_proof "$selected") || die '選択したdevelopの統合後の合格記録が必要です'
elif [[ $event == push && $GITHUB_RUN_ATTEMPT -gt 1 ]]; then
  # A recovery run must independently test the actual squash commit.
  scope=full recovery=true
else
  scope=$(development_scope)
  if [[ $scope != full && $draft == false ]]; then
    if ! prior=$(develop_proof "$base"); then
      scope=full prior=null
    fi
  fi
fi
echo "検査範囲: $scope" >&2

cloud='[]'
if [[ $target == main || ( $draft == false && $scope != docs ) ]]; then
  if [[ $event == candidate ]]; then
    XCODE_CLOUD_APP_ID=$(api actions/variables/XCODE_CLOUD_APP_ID --jq .value)
    XCODE_RELEASE_CHECKS=$(api actions/variables/XCODE_RELEASE_CHECKS --jq .value)
  fi
  case $scope in
    full) names=$XCODE_FULL_CHECKS ;;
    development) names=$XCODE_DEVELOPMENT_CHECKS ;;
    release) names=$XCODE_RELEASE_CHECKS ;;
  esac
  number "$XCODE_CLOUD_APP_ID" || die 'XCODE_CLOUD_APP_ID が未設定です'
  [[ $XCODE_CLOUD_APP_ID != 15368 ]] || die 'GitHub ActionsをXcode Cloudの提供元には指定できません'
  check_head=$head
  if [[ $recovery == true ]]; then check_head=$GITHUB_SHA; fi
  checks=$(api "commits/$check_head/check-runs?filter=all&per_page=100" --paginate --slurp |
    jq -ce '[.[].check_runs[] | {id,name,app:{id:.app.id},head_sha,pull_requests,status,conclusion,completed_at,external_id}]')
  cloud=$(policy 'cloud($names; $app; $ctx + {head:$commit}; $recovery; $event)' --argjson names "$names" \
    --argjson app "$XCODE_CLOUD_APP_ID" --argjson ctx "$context" --arg commit "$check_head" \
    --arg event "$event" --argjson recovery "$recovery" <<< "$checks") || die '両OSの検査完了後に再実行してください'
fi
proof=$(jq -c --arg scope "$scope" --argjson prior "$prior" --argjson cloud "$cloud" \
  '. + {scope:$scope,prior:$prior,cloud:$cloud}' <<< "$context")

kind=development
if [[ $target == develop && $draft == true ]]; then kind=draft; fi
if [[ $target == main ]]; then kind=candidate; fi
if [[ $recovery == false && ( $event != pull_request || ( $target == main && $draft == false ) ) ]]; then
  runs=$(api "actions/workflows/checks.yml/runs?event=pull_request&head_sha=$head&per_page=100")
  previous=$(previous_run 0)
  if [[ $target == main ]]; then
    candidate=$(candidate_run) || die '候補の検査を特定できません。ドラフトで再検査してください'
    require_receipt candidate "$candidate" "$proof"
    identity=$(jq -c --argjson run "$candidate" --argjson version "$version" '
      {repository,repository_id,pr,base,head,run_id:$run.id,attempt:$run.attempt} + $version |
      .external_id = ([.repository_id,.pr,.base,.head,.run_id,.attempt] | join(":"))' <<< "$context")
    if [[ $event == candidate ]]; then
      echo "$identity"
      exit
    fi
    if ! number "$DEVICE_APPROVAL_APP_ID" || [[ $DEVICE_APPROVAL_APP_ID == "$XCODE_CLOUD_APP_ID" || $DEVICE_APPROVAL_APP_ID == 15368 ]]; then
      die '実機承認専用のGitHub Appを指定してください'
    fi
    approved=$(policy 'approval($app; $ctx; $identity.external_id)' --argjson app "$DEVICE_APPROVAL_APP_ID" \
      --argjson ctx "$context" --argjson identity "$identity" <<< "$checks")
    proof=$(jq -c --argjson approval "$approved" '. + {approval:$approval}' <<< "$proof")
    kind=release
  fi
  if [[ $event == push ]]; then require_receipt "$kind" "$previous" "$proof"; fi
fi

if [[ $event == push ]]; then
  kind=merged
  proof=$(jq -c --arg commit "$GITHUB_SHA" --argjson recovery "$recovery" \
    --argjson reused "${previous:-null}" '. + {commit:$commit,recovery:$recovery,reused:$reused}' <<< "$proof")
fi
run=$(jq -cn --argjson id "$current" --argjson attempt "$GITHUB_RUN_ATTEMPT" '{id:$id,attempt:$attempt}')
record=$(receipt "$kind" "$run" "$proof")
printf '%s\n' "$record" > "$RUNNER_TEMP/proof.json"
name=$(artifact "$record")
echo "name=$name" >> "$GITHUB_OUTPUT"
