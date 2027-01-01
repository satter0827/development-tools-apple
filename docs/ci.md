# アプリの自動検査

GitHub Actionsは文書と設定をLinuxで調べ、Xcode Cloudの検査結果を照合します。App Storeへの提出、配布、タグの作成は行いません。

## 導入と更新

1. 信頼できる基盤のコミットを選びます。製品の `.apple-tools-version` に40桁の小文字のSHAを1行で保存します。
2. 同じ版の [呼び出し例](../ci/consumer.yml) で `TOOLS_REVISION` をそのSHAに置き換え、製品の `.github/workflows/checks.yml` に保存します。更新と切り戻しでも2ファイルを一緒に変えます。
3. 製品に `make check-metadata` を用意します。UbuntuでSwift 6を使い、文書、設定、版、配布条件を検査します。基盤の場所は `APPLE_TOOLS_PATH`、統合先と変更元は `BASE_SHA` と `HEAD_SHA` で渡します。PRのコードを実行するジョブはリポジトリの読み取りだけを許可し、認証情報をGitに保存しません。
4. `App/Version.xcconfig` に `MARKETING_VERSION = 1.0.0` と `CURRENT_PROJECT_VERSION = 1` のように、版と正の整数のビルド番号を各1行で指定します。
5. 保護設定を維持したまま、検証用PRで実際の結果と必須チェックの名前を確認します。検査漏れ、失敗、取消、古い承認で統合できないことを確かめてから移行します。

## 検査環境

製品ごとに[開始条件](https://developer.apple.com/documentation/xcode/configuring-start-conditions)とテスト計画を設定します。通常はiPhoneとMacを各1環境で確認します。全件では同じ環境で回帰検査を行い、配布構成に影響する変更も検査します。候補では対応下限と現行版、署名、配布物、カバレッジを確認します。テスト0件や必須操作の欠落で失敗することを確かめてください。

GitHubのリポジトリ変数には、実行して確認した値を登録します。各配列に両OSの独立した検査名を重複なく含めます。OSの追加や検査条件の変更時はテスト計画と検査名も更新します。

| 変数 | 登録する値 |
| --- | --- |
| `XCODE_CLOUD_APP_ID` | Xcode CloudのGitHub App ID |
| `XCODE_DEVELOPMENT_CHECKS` | 通常検査の名前のJSON配列。例は `["Daily iPhone","Daily Mac"]` |
| `XCODE_FULL_CHECKS` | 全件検査の名前のJSON配列 |
| `XCODE_RELEASE_CHECKS` | 候補に必要な検査すべての名前のJSON配列 |
| `DEVICE_APPROVAL_APP_ID` | 実機の本人承認専用のGitHub App ID |

Xcode Cloudの重複実行を避けるため、候補はPRとブランチのどちらか一方で開始します。自動開始できない場合は該当のPRを選んで手動で開始します。GitHub Actionsは完了を待ち続けません。結果がないときは失敗するので、完了後に失敗したジョブを再実行します。

[GitHub Checks](https://docs.github.com/en/rest/checks/runs) で提供元、検査名、変更元、PR番号、統合先のコミット、最新試行の完了と成功を特定できることが前提です。提供元がこれらを返さない場合は導入を保留します。

## 検査の流れ

| 契機 | 確認する内容 |
| --- | --- |
| `develop` 宛てのドラフト | 文書と設定を調べ、必要な検査範囲を表示します。 |
| `develop` 宛てのレビュー依頼と更新 | 文書と設定に加え、変更に必要な検査の結果を照合します。 |
| `develop` への統合 | 変更を1コミットにまとめ、直前の統合先を親とすることとPRの合格記録を照合します。 |
| `main` 宛てのドラフト | `release/1.0.0-rc.1` のように版と候補番号を含むブランチで、合格した `develop` と同じファイル一式を検査します。 |
| `main` 宛てのレビュー依頼 | 同じ候補の検査結果と本人の実機承認を照合します。 |
| `main` への統合 | 親が直前の統合先と承認対象の順に並ぶマージコミットで、検査済みの内容と一致することを確認します。 |

説明だけの編集では検査をやり直しません。PRは同じリポジトリ内で作り、変更元に最新の統合先を含めます。

PRを開いている間は両OSの検査結果からPR番号と両コミットを確認します。統合後にGitHubの検査結果から関連PRの一覧が空になった場合は、統合したPRの合格記録と照合します。PR番号、両コミット、検査の提供元、実行ID、完了日時が一致しないときや、別のPRだけが関連付けられているときは再利用しません。候補の実機承認も引き続き照合します。

文書だけで済むのは [分類規則](../ci/policy.jq) にある開発用Markdownの編集です。通常検査で十分なSwiftファイルは、製品の `.github/development-files` に相対パスで1行1件ずつ記載します。追加、改名、削除、未分類、設定変更や前回の統合先を確認できない場合は全件を対象にします。

## 候補を開発版と区別する

検査済みの `develop` と同じファイルを使い、候補には専用のコミットを用意します。開発版と同じコミットを使うと、GitHubがXcode Cloudの結果を `develop` に関連付け、候補のPR番号を取得できない場合があります。

次の例は履歴を確認して候補番号を決めた後に実行します。競合やファイル差分が残った場合は、原因を調べて先に `develop` で修正します。

```sh
(
  set -eu
  changes=$(git status --porcelain)
  test -z "$changes"
  git fetch origin
  selected=$(git rev-parse origin/develop)
  git switch --no-track -c release/1.0.0-rc.2 "$selected"
  git merge --no-ff --no-edit origin/main
  if [ "$(git rev-parse HEAD)" = "$selected" ]; then
    git commit --allow-empty -m "$(git branch --show-current) の検査対象を固定する"
  fi
  git diff --exit-code "$selected" HEAD
)
```

差分がないことを確認して候補を送信し、`main` 宛てのドラフトPRを作ります。Xcode CloudでこのPRを選び、両OSの結果が候補のコミットとPRに関連付けられたことを確認します。

## 必須チェックと再検査

- `develop` は `development-checks`、`main` は `release-checks` を必須にします。再利用ワークフローでは `gate / ` が付くことがあるため、実際に表示された名前を使います。`main` ではさらに `device-approval` を専用の提供元に限定して必須にします。呼び出し側や検査設定の変更は内容を確認してから統合します。
- 基盤は[呼び出されたワークフロー自身の版](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts#job-context)で固定します。判定ジョブは製品コードを実行しません。検査記録にはコミット、Gitツリー、検査範囲、[実行IDと試行番号](https://docs.github.com/en/rest/actions/workflow-runs)、外部検査IDを残します。再利用時に記録を再計算して成果物名のSHA-256と照合し、期限切れや別試行を拒否します。
- `develop` の統合後に照合できない場合は、統合済みのコミットを対象に両OSで全件検査を実行してから、統合後のジョブを再実行します。2回目以降はそのコミットに対する全件検査が必須です。
- `main` の照合に失敗した場合は統合と配布を止めます。原因を調べ、候補の検査と実機承認をやり直してください。

## 手元での確認

`bash ci/test.sh` は合成データとローカルのGitリポジトリを使います。実際のサービスにアクセスせず、合格、欠落、失敗、古いコミットや承認、再検査、統合後の再利用を確認できます。

## 外部検査の再実行

実際の試行で、各構成にiPhoneとMacの両方のテスト結果が含まれることを確認します。候補ではアーカイブも必要です。ビルド専用のジョブでテストやアーカイブを代替できないように、検査名と開始条件を確認します。

候補の自動検査に合格した後で、同じコミットの外部検査だけをやり直した場合、既存の判定が自動で更新されないことがあります。候補で必ず実行する各外部検査も、提供元をXcode Cloudに限定して `main` の必須チェックに指定します。対象の記録が変わったら統合を止め、ドラフトで候補を再検査し、改めて実機の合格と本人承認を確認します。
