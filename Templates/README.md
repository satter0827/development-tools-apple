# iPhone・Macアプリの検査例

カウンターを例に、Swiftパッケージを単独で検査する手順と共通基盤の導入を確認します。

- 単体テストは swift test で実行します。
- 文書と設定は make check-metadata で検査します。
- 代表的な検査は make check、全件とカバレッジは make check-full、最適化ビルドは make release で確認します。

この例には配布できるアプリは含まれません。実際の製品ではXcodeの共有スキーム、テスト計画、両OSの主要操作、署名と配布物の検査を追加します。
