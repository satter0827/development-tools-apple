# 実機で確認した候補を承認する

本人が信頼できるMacで実機の合否を判断し、合格した候補だけを承認します。実機への導入、画面の表示、レビュー依頼への変更だけでは承認になりません。承認しても統合、配信、ストアへの提出は行いません。

## 導入前の準備

1. 検証用の非公開リポジトリで[自動検査](ci.md)を設定します。実機承認の提供元を限定できること、古い承認や別のPRの承認で統合できないことを確かめるまで、製品の統合を保留します。
2. 本人が[非公開のGitHub App](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/registering-a-github-app)を登録します。Webhookを無効にし、必要なリポジトリだけに導入します。権限はChecksの読み書きと必須のMetadataの読み取りに限ります。App IDをリポジトリ変数 `DEVICE_APPROVAL_APP_ID` に指定します。
3. 候補に固定した基盤を、製品とは別の信頼済みの作業場所で開きます。本人がコードとコミットを確認します。下記のテストは合成データと模擬通信を使います。
4. [データ保護キーチェーンを使える署名と構成](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains)を用意します。専用の明示的なApp ID、Mac用プロビジョニングプロファイル、対応する署名証明書が必要です。キーチェーンのアクセスグループは候補や他のアプリと共有しません。
5. GitHub CLIで対象のPR、検査、Actionsの実行、リポジトリ変数を読み取れるようにします。候補の読み取りと署名に使う権限を分けます。秘密鍵と承認用トークンはCI、製品の作業場所、エージェントに渡しません。

```sh
swift test --package-path Tools/DeviceApproval --disable-xctest -Xswiftc -warnings-as-errors
Tools/DeviceApproval/bundle SIGNING_CERTIFICATE_SHA1 PROFILE.provisionprofile
```

2行目では署名証明書の40桁の識別子とプロファイルのパスを指定します。Releaseビルド、プロファイルの組み込み、署名とその検証を行います。以降の `approve-device` には表示された実行ファイルのパスを使います。ビルド後も同じ場所に基盤のソースを維持します。署名やキーチェーンを利用できない場合は中止します。

## 鍵を登録する

GitHub Appで発行したPKCS #1形式のRSA秘密鍵を、同期対象外の場所に本人だけが読める通常ファイルとして用意します。以下の `APP_ID` は数値、`FILE.pem` は鍵ファイルのパスです。コマンドは本人のターミナルで、署名と内容を確認した実行ファイルを指定して実行します。

```sh
approve-device import APP_ID FILE.pem
```

秘密鍵はこのMacのロック解除中に限り、[本人確認](https://developer.apple.com/documentation/security/secaccesscontrolcreateflags/userpresence)を求める設定で登録します。鍵の登録を確かめたら平文のファイルを残さないでください。

## 候補を承認する

1. `main` 宛てのドラフトPRで候補の自動検査に合格したことを確認します。候補と実機の版、ビルド番号、コミットを照合し、製品の受入項目をすべて確認します。
2. `OWNER/REPO` と `PR` に対象のリポジトリとPR番号を指定します。画面に表示された候補、統合先、版、ビルド番号、自動検査の実行IDと試行番号を確認します。
3. 機種名、OSと版、確認した項目と結果を入力します。記録は対象リポジトリで閲覧できるため、個人情報や端末番号を含めません。
4. 全項目の合格と登録内容を確認した場合だけ「承認」と入力します。候補の再照合に成功するとMacが本人確認を求めます。対象が違う場合は中止してください。

```sh
approve-device approve APP_ID OWNER/REPO PR
```

登録には短時間だけ有効な[GitHub Appの署名](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/obtaining-a-json-web-token-jwt-for-a-github-app)と、対象リポジトリ1件のChecksだけに書き込める[一時トークン](https://docs.github.com/en/rest/apps/apps#create-an-installation-access-token-for-an-app)を使います。登録後にトークンを失効させます。

GitHubの [`device-approval` の記録](https://docs.github.com/en/rest/checks/runs#create-a-check-run) を確認してからレビューを依頼します。通信の中断時は再実行の前に登録状況を確認します。候補、統合先、検査結果が変わった場合は検査と承認をやり直します。

## 鍵の失効と再発行

鍵の紛失や漏えいが疑われる場合は統合を止めます。本人が[GitHub Appの設定](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/managing-private-keys-for-github-apps)で古い鍵を失効させ、直近の承認記録を確認します。Macの該当する `Device Approval APP_ID` の鍵を削除してから新しい鍵を登録し、検証用リポジトリで本人確認と承認の拒否条件を再検査します。
