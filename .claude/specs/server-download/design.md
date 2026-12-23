# 取得サーバーを index.html からダウンロードする — 設計

## データ構造

index.html に定数を 1 つ足す。build.mjs が書き換える。

```js
// 取得サーバーの一式（build.mjs が fetcher/ から埋め込む。手で直さない）
const SERVER_FILES = /*SRV-START*/{
  "server.ps1": "<base64>",
  "Teamsナレッジを開く.bat": "<base64>"
}/*SRV-END*/;
```

- 中身は **base64**。BOM・CRLF・日本語をバイト単位でそのまま運ぶため（文字列で持つと BOM や改行が途中で変わりうる）。`</script>` も base64 には現れない
- 大きさの目安：server.ps1 約 29KB → base64 約 39KB。bat は 1KB 未満

## 処理の流れ

### ダウンロード（index.html）

1. 取り込みタブの節で、ボタンを押す
2. `SERVER_FILES[name]` を `atob` → `Uint8Array` にし、`Blob([bytes], { type: 'application/octet-stream' })` で `<a download=name>` を押す
   - 既存の `download(filename, text, type)` は文字列用なので、バイト列を受ける `downloadBytes(filename, bytes)` を足す
3. 埋め込みが空（build 前）のときはボタンを出さず「node build.mjs を実行してください」と出す

### 起動（server.ps1）

ツール本体と保存先を、次の順で決める。

| 順 | 条件 | 配る HTML | 既定の保存先 |
|---|---|---|---|
| 1 | `$PSScriptRoot\teams-knowledge-tool.html` がある（平らな配置） | それ | `$PSScriptRoot\data` |
| 2 | `<親>\index.html` がある（リポジトリの配置） | それ | `<親>\data` |
| — | どちらも無い | AC5 の案内を出して exit 1 | — |

- `$PSScriptRoot\index.html` は見ない。平らな配置はダウンロードフォルダの近くに置かれやすく、無関係な index.html を合言葉付きの URL で配ってしまうため（spec-reviewer SPEC-003）
- 平らな配置を誤ってダウンロードフォルダに作っても、`<親>\index.html`（たとえば `C:\Users\<名前>\index.html`）を拾わないよう、2 は `<親>\fetcher` が自分のフォルダであるとき（= `$PSScriptRoot` の名前が `fetcher`）だけ見る

- `-DataDir` を渡したときはそれを使う（今と同じ）
- `$MockDir` は `$PSScriptRoot\mock` のまま（平らな配置には無いので -Mock は失敗してよい。非目標）

### 埋め込み（build.mjs）

- 今の BM の埋め込みに続けて、`fetcher/server.ps1` と `fetcher/Teamsナレッジを開く.bat` を `readFileSync`（Buffer）→ base64 で `/*SRV-START*/…/*SRV-END*/` に入れる
- `--check`：index.html を書き換えず、作るはずの内容と今の埋め込み（BM と SRV の両方）を比べ、違えば `埋め込みが古い: <名前>` を出して exit 1
- `server_mock.ps1` に `node build.mjs --check` の項目を足す。node が無い PC では「node が無いので飛ばした」と出して OK 扱いにする

## 触るファイル

| ファイル | 変更内容 |
|---|---|
| `index.html` | `SERVER_FILES` の定数、`downloadBytes`、取り込みタブの節（ボタン 2 つと手順） |
| `build.mjs` | SRV の埋め込みと `--check` |
| `fetcher/server.ps1` | ツール本体と保存先の探し方（上の表）、見つからないときの案内 |
| `fetcher/tests/server_mock.ps1` | 平らな配置（一時フォルダに server.ps1・index.html・mock をコピー）で起動し、`/` が 200・保存先が同じフォルダの `data` になることを確かめる項目 |
| `README.md` | 「リポジトリが無くても使う」手順（3 つを同じフォルダに置く） |

## 検討した代替案

| 案 | 採らなかった理由 |
|---|---|
| ZIP を画面で組み立てて 1 回でダウンロード | 依存ゼロで ZIP（CRC32 込み）を書くのは数十行で済むが、展開の手間が増え、展開せずに bat を開くと動かない失敗が起きやすい。2 ファイルを並べるほうが単純 |
| 埋め込まず、GitHub Pages から `fetch` で取る | `file://` では動かず、CSP（connect-src 'self'）と「fetch は取得タブだけ」の制約に反する |
| server.ps1 を index.html の中に入れ、bat が index.html から取り出して実行する | 1 ファイルで済むが、bat が HTML を解析する仕組みが要り、壊れたときに直しにくい。実行するものが見えにくい |
| 文字列（JSON）で埋め込む | BOM と CRLF が保てるか読み込み経路に左右される。base64 ならバイト一致を確かめやすい |
| 平らな配置用に別の server.ps1 を用意する | 2 つの版が食い違う。探す順を足すだけで 1 つにできる |
