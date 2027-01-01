# 検査コマンド

アプリのルートから実行します。初回は固定した基盤を取得してビルドします。ローカルで基盤を同時に開発する場合に限り、`APPLE_TOOLS_PATH` で作業場所を指定できます。CIでは版の不一致や未コミットの変更がある場合に停止します。

## 日常の確認

`make check` から `scripts/apple-tools check` を呼び出します。最新の `origin/develop` と作業内容の差を調べ、開発文書は `check-metadata`、登録された低リスクのコードは `check-development`、未分類や設定変更は `check-full` を実行します。未追跡のファイルがある場合や比較先が不明な場合も全件を検査します。

`scripts/apple-tools docs` はGitの追跡対象と無視されていない新しいMarkdown文書を調べ、本文中の相対リンクがリポジトリ内に存在することを確認します。外部URL、見出しの識別子、コードブロックは検査しません。

## シミュレータ

```sh
scripts/apple-tools with-simulator -- sh -c 'xcrun simctl getenv "$SIMULATOR_ID" HOME >/dev/null'
```

既定は `iPhone 17e` と `iOS-27-3` です。`SIMULATOR_MODEL` と `SIMULATOR_RUNTIME` で変更します。個別指定には手元の環境変数 `SIMULATOR_ID` を使います。対象が1台に決まらなければ停止します。

ロックはユーザー単位で、同一端末の検査を直列化します。既に起動中の端末はそのままにし、検査のために起動した端末は終了します。端末を作成、初期化、削除しません。ロックの待機は `SIMULATOR_LOCK_TIMEOUT` で既定600秒、起動待機は `SIMULATOR_BOOT_TIMEOUT` で既定180秒です。ビルドと集計をロックの外に置きます。

## Xcode Cloudでテストを引き渡す

テストのビルドと実行では作業場所が変わります。[カスタムスクリプトで作ったファイル](https://developer.apple.com/documentation/xcode/writing-custom-build-scripts)は次の工程で使える保証がないため、検査ツールと必須一覧をテストターゲットのビルド成果物にします。

テストターゲットの「Build Phases」に「Run Script」を追加し、出力に `$(BUILD_DIR)/Verification/apple-tools` と `$(BUILD_DIR)/Verification/required-tests` を指定します。検査内容が切り替わる場合は毎回実行します。アプリ本体には追加しません。

```sh
set -eu
if [ "${CI_XCODE_CLOUD:-}" = TRUE ]; then
    cd "$SRCROOT"
    scripts/apple-tools stage-tests App/required-tests
fi
```

テスト実行後は `ci_scripts/ci_post_xcodebuild.sh` で[テスト用の成果物](https://developer.apple.com/documentation/xcode/environment-variable-reference)を参照します。

```sh
set -eu
test "${CI_XCODEBUILD_EXIT_CODE:?}" = 0
case "${CI_XCODEBUILD_ACTION:?}" in
    build-for-testing) exit 0 ;;
    test-without-building)
        tool=$(find "${CI_TEST_PRODUCTS_PATH:?}" -type f -path '*/Verification/apple-tools')
        test -x "$tool"
        cd "${tool%/*}"
        ./apple-tools verify-tests "${CI_RESULT_BUNDLE_PATH:?}" required-tests Development 'iOS Simulator' ;;
    *) exit 2 ;;
esac
```

この例はリポジトリ直下にプロジェクトを置く場合のiPhoneの日常検査用です。アプリごとに作業場所、必須一覧、テスト構成、対象OSを指定します。

手元でも `xcodebuild build-for-testing` に `-testProductsPath` を指定し、生成した `.xctestproducts` を使って照合します。検査ツールはパッケージの中から探します。格納先の深さや番号は固定せず、見つからないときや複数あるときは検査を止めます。

## 必須テストとカバレッジ

```sh
scripts/apple-tools verify-tests Results.xcresult required.txt Development 'iOS Simulator'
scripts/apple-tools coverage coverage.json mac.lcov iphone.lcov
```

必須テストは `UITests/Flow/testStart` または `Flow/testStart` の形式で1行に1件記載します。実行するテストの一覧、テスト計画内の構成名、実行先（`iOS Simulator`、`iOS`、`macOS` など）を指定します。実行先と構成ごとに結果を分けます。

テストの過不足、重複、失敗、省略、実行時の警告、集計との不一致は合格にしません。Xcode 26.3で集計に実行時の警告欄がない場合に限り、同じ結果に含まれる実行ログの合否と各階層のメッセージを確認します。ほかの版で警告欄が欠けている場合や、代わりに使う実行ログが空の場合は検査を止めます。シミュレータでは `SIMULATOR_ID` が指定されていれば端末も照合します。テストの追加や削除と同時に一覧を更新し、対象の変更をレビューしてください。

[設定例](../Templates/coverage.json)の `sources` で対象ファイル、`groups` で領域別の要件を定義します。`*` はディレクトリ区切りにも一致します。除外する場合は理由を製品の文書に記載します。全体の除外対象も計測が必要です。

同じ実行のLCOV、行番号別のJSON、スクリプト検査のJSONは、ファイルと行ごとに実行の有無を集約します。SwiftPMのLLVM集計済みJSONは同じファイルの複数結果を合算できません。複数OSの測定には行番号別の形式を選びます。入力の版と構成、各OSの必須結果がそろったことは、呼び出し側で確認します。

## 日次検査

信頼済みの保護された `develop` に限り、検査用のMacで次のコマンドを使います。作業場所は非公開の専用ディレクトリにします。

```sh
bash ci/nightly.sh OWNER/REPOSITORY /absolute/private/directory
```

初回の手動実行後に、ログイン中のユーザーのLaunchAgentなどから夜間に実行できます。実行中の重複を防ぎ、ソースのツリー、OS、Xcode、Swift、利用可能なランタイム、端末の条件が一致する合格結果を再利用します。異常終了時に残った `running` ディレクトリは、処理が終了していることと記録を確認してから取り扱います。記録の保存先は製品ごとの `run.*` です。

## 配布物

```sh
scripts/apple-tools verify-bundle Example.app Example.app.dSYM
```

iPhoneまたはMac向けにビルドしたアプリの主実行ファイルを検査し、計測用のセクションと開発環境のパスを検出します。アプリ内の鍵、ログ、計測記録、開発用の設定も拒否します。検出したパスやファイルの内容をログに残しません。

配布用の検査では必ず対応するdSYMも指定します。すべてのアーキテクチャでUUIDが一致し、デバッグ情報が空でないことを確認します。dSYMを生成しない構成を調べる場合だけ、第2引数を省略できます。署名、製品固有の設定、翻訳、プライバシーの検査は各アプリで行います。
