# 取得サーバーを index.html からダウンロードする — 要件

## 背景

Graph の取得（graph-fetch）は `fetcher/Teamsナレッジを開く.bat` と `fetcher/server.ps1` が要る。
今はリポジトリを丸ごと手元に置かないと使えない。
ツール本体は、GitHub Pages で開いて「ツールをダウンロード」すれば 1 ファイルで手に入る（tool-download）。
取得サーバーも同じように、画面のボタンから手に入るようにしたい。

ブラウザのダウンロードはフォルダを作れない。受け取ったファイルは同じフォルダに平らに並ぶ。
今の server.ps1 は「自分の 1 つ上のフォルダの index.html」を配る作りなので、平らに並べると動かない。

## 用語

- **リポジトリの配置**：`<root>/index.html`・`<root>/fetcher/server.ps1`・`<root>/fetcher/Teamsナレッジを開く.bat`（今の形）
- **平らな配置**：新しく作った 1 つのフォルダに `teams-knowledge-tool.html`・`server.ps1`・`Teamsナレッジを開く.bat` を並べた形（ダウンロードフォルダには直接置かない）

## 受入条件

- [ ] AC1：取り込みタブに「Graph で取得する準備」の節があり、「server.ps1」と「Teamsナレッジを開く.bat」をそれぞれダウンロードするボタンがある。`file://`・`https://`・`http://127.0.0.1` のどれで開いても出る
- [ ] AC2：ダウンロードは index.html に埋め込んだ中身から作る（`fetch()` を使わない。通信しない）。保存されたファイルは、リポジトリの `fetcher/server.ps1`・`fetcher/Teamsナレッジを開く.bat` とバイト単位で一致する（server.ps1 は UTF-8 BOM 付き・CRLF、bat は ASCII・CRLF のまま）
- [ ] AC3：節には手順を出す。
  1. 新しい空のフォルダを作る（例：ドキュメントの中に `Teamsナレッジ`）。ダウンロードフォルダにそのまま置かない
  2. ツール本体を `teams-knowledge-tool.html`、ほか 2 つをボタンで保存し、3 つともそのフォルダへ移す。ブラウザが「危険なファイル」などの警告を出したら、ファイル名を確かめて「保存（保持）」を選ぶ
  3. 名前に ` (1)` などが付いたら元の名前に直し、古いファイルは消す（bat は `server.ps1` という名前で呼ぶため）
  4. bat をダブルクリックする。初回に Windows の警告が出たら内容を確かめて実行する
  - ツール本体を `file://` で開いているときは「いま開いているこのファイルを、名前を teams-knowledge-tool.html にして同じフォルダに置く」と出す
- [ ] AC4：平らな配置で bat を起動すると、server.ps1 は同じフォルダの `teams-knowledge-tool.html` を配り、取得したものを同じフォルダの `data\` に保存する。リポジトリの配置では今までどおり `<root>/index.html` を配り `<root>/data/` に保存する。server.ps1 と同じフォルダの `index.html` は配らない（ダウンロードフォルダなどにある無関係な index.html を配らないため）
- [ ] AC5：ツール本体が見つからないときは、黒い窓に「server.ps1 と同じフォルダに teams-knowledge-tool.html を置いてください。名前に (1) などが付いていたら直してください」と出して止まる
- [ ] AC6：`node build.mjs` で埋め込みを更新できる。`node build.mjs --check` は、埋め込みとリポジトリのファイルが食い違っていれば理由を出して exit 1、一致していれば exit 0。`--check` は `fetcher/tests/server_mock.ps1` の 1 項目として走る（server.ps1 を直して build を忘れたら、テストが NG になる）
- [ ] AC7：既存の機能は変わらない（`fetcher/tests/server_mock.ps1` が全項目 OK、ブックマークレットの埋め込みも今までどおり）

## 非目標

- ZIP にまとめること、フォルダごとのダウンロード
- ブラウザが付けた ` (1)` などの名前で動かすこと（手順で元の名前に直してもらう）
- 平らな配置で `index.html` という名前のツール本体を使うこと（`teams-knowledge-tool.html` だけ）
- `verify.ps1`・テスト・`-Mock` のダミー（`fetcher/mock/`）の配布。平らな配置では `-Mock` は使えなくてよい
- Windows の警告（Mark of the Web）を自動で外すこと。`Unblock-File` などで回避しない
- 版の表示・更新の通知・古い server.ps1 の検出
- `file://` で開いたツール本体そのものの保存（今の「ツールをダウンロード」は URL で開いたときだけのまま）
- GitHub Pages への公開作業（push とデプロイは /ship で別に確認する）
- macOS・Linux 向けの起動スクリプト
- 取得タブ（127.0.0.1 のとき）の見た目や動きの変更

## 制約

- npm 依存ゼロ。build.mjs は `node:fs`・`node:path` などの標準モジュールだけ
- index.html は `file://` でオフラインに動く。ダウンロードは Blob で作り、通信しない
- 埋め込む文字列が `</script>` で script を閉じないようにする（ブックマークレットの埋め込みと同じ対策）
- server.ps1 は Windows PowerShell 5.1 で動き、UTF-8 BOM を保つ
