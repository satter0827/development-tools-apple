#!/usr/bin/env bash
# Offline stand-in for gh. An unrecognized request indicates an incomplete fixture.
set -euo pipefail
[[ $1 == api && $2 == "repos/$GITHUB_REPOSITORY/"* ]] || exit 1
case ${2#"repos/$GITHUB_REPOSITORY/"} in
  pulls/7) cat "$RUNNER_TEMP/request" ;;
  pulls/7/files*) printf '[%s]\n' "$FILES" ;;
  pulls\?*) printf '[{"number":7,"merged_at":"today","merge_commit_sha":"%s"}]\n' "$GITHUB_SHA" ;;
  git/commits/"$HEAD"|git/commits/"$SELECTED") printf '{"tree":{"sha":"%s"}}\n' "$TREE" ;;
  git/commits/"$GITHUB_SHA")
    jq -cn '{tree:{sha:(env.MERGED_TREE // env.TREE)},parents:
      (if env.GITHUB_EVENT_NAME=="push" and env.GITHUB_REF_NAME=="develop" then [{sha:env.BASE}]
       else [{sha:env.BASE},{sha:env.HEAD}] end)}' ;;
  compare/"$BASE"..."$HEAD"*) printf '{"merge_base_commit":{"sha":"%s"}}\n' "${ANCESTOR:-$BASE}" ;;
  compare/"$HEAD"...develop*) printf '{"merge_base_commit":{"sha":"%s"}}\n' "$SELECTED" ;;
  contents/.github\?*) echo '[{"name":"development-files","type":"file"}]' ;;
  contents/.github/development-files\?*) echo 'Sources/Title.swift' ;;
  contents/.apple-tools-version\?*) echo "${PIN:-$TOOLS_SHA}" ;;
  contents/.github/workflows/checks.yml\?*) sed "s/TOOLS_REVISION/$TOOLS_SHA/" ci/consumer.yml ;;
  contents/App/Version.xcconfig\?*) printf 'MARKETING_VERSION = 1.2.3\nCURRENT_PROJECT_VERSION = 4\n' ;;
  actions/variables/XCODE_CLOUD_APP_ID) echo "$XCODE_CLOUD_APP_ID" ;;
  actions/variables/XCODE_RELEASE_CHECKS) echo "$XCODE_RELEASE_CHECKS" ;;
  commits/*/check-runs*)
    jq -cn --argjson names "$CLOUD_NAMES" --argjson app "$XCODE_CLOUD_APP_ID" \
      --argjson owner "${OWNER:-$DEVICE_APPROVAL_APP_ID}" --argjson extra "${EXTRA:-[]}" '
      def result($name; $app; $id):
        {name:$name,app:{id:$app},id:$id,head_sha:(env.CHECK_HEAD // env.HEAD),
         pull_requests:(if env.CLOSED_CHECKS=="true" then [] else
           [{number:((env.LINKED_PR // "7")|tonumber),head:{sha:env.HEAD},base:{sha:env.BASE}}] end),
         status:"completed",conclusion:"success",completed_at:(env.CHECK_TIME // "today")};
      [{check_runs: ([$names | to_entries[] | result(.value; $app; .key + 1)] +
        [result("device-approval";$owner;8) + {external_id:env.APPROVAL}] + $extra)}]' ;;
  actions/workflows/checks.yml/runs\?event=push*)
    echo '{"workflow_runs":[{"id":10,"run_number":1}]}' ;;
  actions/workflows/checks.yml/runs\?event=pull_request*)
    jq -cn --argjson ids "$PR_RUNS" '{workflow_runs: [$ids[] |
      {id:.,run_number:.,head_branch:env.BRANCH,conclusion:"success"}]}' ;;
  actions/runs/*/attempts/*/jobs)
    case $2 in
      */runs/30/*|*/runs/33/*) kind=candidate ;;
      *) kind=release-checks ;;
    esac
    printf '{"jobs":[{"name":"gate / %s","status":"completed","conclusion":"success"}]}\n' "$kind" ;;
  actions/runs/*/artifacts\?*)
    name=$(cat "$RUNNER_TEMP/${2%/artifacts*}.name")
    printf '{"artifacts":[{"name":"%s","expired":%s}]}\n' "$name" "${EXPIRED:-false}" ;;
  actions/runs/*)
    jq -cn --argjson id "${2##*/}" --argjson attempt "${ATTEMPT:-1}" '
      {id:$id,run_attempt:(if $id == 10 then 1 else $attempt end),repository:{full_name:env.GITHUB_REPOSITORY},
       status:"completed",conclusion:(if $id == 10 then (env.PRIOR // "success") else "success" end),
       referenced_workflows:[{sha:env.TOOLS_SHA,path:("satter0827/development-tools-apple/.github/workflows/app-checks.yml@" + env.TOOLS_SHA)}]} +
      if $id==10 then {head_sha:(if env.GITHUB_REF_NAME=="main" then env.SELECTED else env.BASE end),event:"push"}
      else {head_sha:env.HEAD,event:"pull_request"} end' ;;
  *) echo "Unexpected request $2" >&2; exit 2 ;;
esac
