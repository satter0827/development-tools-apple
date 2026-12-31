# Only ordinary text edits in explicitly classified files can narrow the test scope.
def document:
  test("^(README|AGENTS|CONTRIBUTING|SECURITY)\\.md\\z|^docs/(engineering-log|specifications|changes|templates)/[a-zA-Z0-9_./-]+\\.md\\z");

def scope($known):
  if length == 0 or any(.[]; .status != "modified" or .previous_filename != null) then "full"
  elif all(.[]; .filename | document) then "docs"
  elif all(.[]; .filename as $path | ($path | document) or
    (($path | endswith(".swift")) and ($known | index($path) != null))) then "development"
  else "full" end;

def positive: type == "number" and . > 0 and floor == .;
def sha: type == "string" and test("^[0-9a-f]{40}\\z");
def success: .status == "completed" and .conclusion == "success";
def one: if length == 1 then first else error("対象を1件に特定できません") end;

def version:
  def value($key; $pattern):
    [splits("\n") | select(test("^\\s*" + $key + "\\b"))] | one |
    capture("^\\s*" + $key + "\\s*=\\s*(?<value>" + $pattern + ")\\s*\\z").value;
  {version: value("MARKETING_VERSION"; "[0-9]+\\.[0-9]+\\.[0-9]+"),
   build: value("CURRENT_PROJECT_VERSION"; "[1-9][0-9]*")};

def release_branch($version):
  ("release/" + $version + "-rc.") as $prefix |
  startswith($prefix) and (ltrimstr($prefix) | test("^[1-9][0-9]*\\z"));

def latest_check($name; $provider; $head):
  map(select(.name == $name)) | max_by(.id) |
  if success and (.id | positive) and .app.id == $provider and .head_sha == $head
    and (.completed_at | type == "string" and length > 0)
  then . else error("最新の検査が成功していないか、検査元が一致しません: " + $name) end;

def cloud($names; $provider; $context; $recovery; $event):
  if (($provider | positive) and ($names | type == "array" and length >= 2
    and length == (unique | length) and all(.[]; type == "string" and test("\\S"))))
    | not then error("Xcode Cloudの提供元と両OSの検査名を設定してください") end |
  [($names | sort[]) as $name |
    latest_check($name; $provider; $context.head) |
    # After a merge GitHub can clear the PR list. A push still has to match
    # the exact pre-merge receipt, including the check ID and completion time.
    if $recovery or ($event == "push" and .pull_requests == []) or
      any(.pull_requests[]?; .number == $context.pr and
      .base.sha == $context.base and .head.sha == $context.head) then
      {name, id, completed_at, provider: .app.id}
    else error("Xcode Cloudで検査したPRと両コミットを特定できません") end];

def approval($provider; $context; $external):
  latest_check("device-approval"; $provider; $context.head) |
  if .external_id == $external then {id, external_id, provider: .app.id}
  else error("この候補の最新の検査に対する実機承認が必要です") end;

def verified_run($tools):
  if success and (.id | positive) and (.run_attempt | positive) and
    any(.referenced_workflows[]?; .sha == $tools and
      .path == "satter0827/development-tools-apple/.github/workflows/app-checks.yml@" + $tools)
  then {id, attempt: .run_attempt}
  else error("直近の検査の成功と基盤の版を確認できません") end;
