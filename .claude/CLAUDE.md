# teams-scraping

Teams のチャット・スレッドを抽出し、PM/PL の指示・スケジュール管理の行動をナレッジ化するためのローカル HTML ツール。
チャットは Microsoft Graph から読み取りだけで取得する（`fetcher/server.ps1`）。チャネルは Teams Web からの抽出（ブックマークレット）のまま。
会話を外部（LLM など）へ送信するツールではない。

---

## 絶対的な制約

以下は交渉の余地がない。提案・実装のいずれでも破らない。

### 1. npm 依存ゼロ

- `package.json` の `dependencies` と `devDependencies` は**空のまま維持する**
- ビルドが要る場合も Node 標準モジュール（`node:fs` / `node:path`）だけで書く
- React / Vue / Vite / Tailwind / チャートライブラリ、いずれも使わない

### 2. 分析はオフラインで完全に動く（通信するのは取得だけ）

- CDN からのスクリプト・フォント・画像の読み込みを**しない**
- `index.html` が通信するのは、127.0.0.1 から開いたときの自分の取得サーバーだけ（CSP は `connect-src 'self'`）
- 取得サーバー（`fetcher/server.ps1`）が通信するのは、Microsoft のサインインと graph.microsoft.com への GET だけ。会話データを外へ出さない
- グラフは素の SVG で描く

### 3. `file://` で開ける

- `index.html` はダブルクリックで開いて、取得タブ以外のすべてが機能する
- `file://` で開いたときはデータを `<input type="file">` で読み込み、`fetch()` を使わない。`fetch()` は取得タブの `api()` だけが使う
- 保存はブラウザのダウンロードで行う

### 4. 外部サービスを使わない

Microsoft のサインインと Graph の読み取り（Chat.Read・User.Read）以外の外部サービスは使わない。DB・ホスティング・LLM API は使わない。

---

## 保存の3層（崩さない）

- ① raw：抽出したそのまま。書き換えない
- ② normalized：①から生成。各レコードに `raw_ref`。変換失敗は `warnings` に残す
- ③ analysis：②から生成。根拠キーワードとルールのバージョン。未分類も残す
- report.md：先頭にカバレッジレポート（不完全な会話・警告・未分類の割合）

②③は①からいつでも作り直せること。

---

## 構成

```
index.html          ツール本体（取得・読み込み・整形・分析・出力）
fetcher/            Graph でチャットを取得するローカルサーバー（server.ps1）・起動の bat・検証・テスト・-Mock のダミー
extractor/          Teams Web 上で実行する抽出スクリプト（ブックマークレット。チャネル用）
samples/            ダミー会話データ（検証用。実データは置かない）
data/               取得した実データ（raw と取得記録）。リポジトリ直下にあるが .gitignore で除外
.claude/specs/      仕様書（graph-fetch が Graph 取得、teams-extract-knowledge が全体）
```

実データ（raw_*.json など）はリポジトリに置かない。

よく使うコマンド：

```bash
powershell -ExecutionPolicy Bypass -File fetcher/tests/server_mock.ps1   # 取得サーバーのテスト（-Mock・サインインしない）
node fetcher/mock/gen-mock.mjs                                          # -Mock のダミーを作り直す
```

---

## 守ること

- スタイルは素の CSS
- DOM は `document.createElement` で組む。`innerHTML` に会話由来の文字列を渡さない
- 状態は必要最小限
