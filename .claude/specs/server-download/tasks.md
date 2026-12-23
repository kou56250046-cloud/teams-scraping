# 取得サーバーを index.html からダウンロードする — タスク

## T1 server.ps1 の探し方
- 触るファイル: `fetcher/server.ps1`・`fetcher/tests/server_mock.ps1`
- やること: design の表の順でツール本体と保存先を決める。見つからなければ案内して exit 1。テストに平らな配置の起動を足す
- **完了条件:** `server_mock.ps1` が全項目 OK。足した項目：平らな配置（一時フォルダに server.ps1・teams-knowledge-tool.html・mock）で `/` が 200 で、取得した raw がそのフォルダの `data\raw` にできる。同じフォルダに中身の違う `index.html` も置いて、配られるのが teams-knowledge-tool.html のほうであること。teams-knowledge-tool.html が無いフォルダ（index.html だけ）では exit 1 で案内が出る

## T2 build.mjs の埋め込みと --check
- 触るファイル: `build.mjs`・`index.html`（`/*SRV-START*/{}/*SRV-END*/` の置き場だけ）
- やること: server.ps1 と bat を base64 で埋め込む。`--check` を足す
- **完了条件:** `node build.mjs` のあと `node build.mjs --check` が exit 0。server.ps1 を 1 文字変えると `--check` が exit 1 で名前を出す（確かめたら戻す）。BM の埋め込みは変わらない。`server_mock.ps1` に `--check` の項目が入り、OK になる

## T3 取り込みタブの節
- 触るファイル: `index.html`
- やること: `downloadBytes`、節（ボタン 2 つ・手順・file:// のときの一文）
- **完了条件:** Playwright（127.0.0.1 の簡易サーバー）で開いてボタンを押し、保存された 2 ファイルが `fetcher/` の原本と `cmp` で一致する。file:// のときの文言はコードの分岐で確かめる（Playwright は file:// を開けない）

## T4 README と通し確認
- 触るファイル: `README.md`
- やること: 「リポジトリが無くても使う」手順を足す
- **完了条件:** 一時フォルダに、T3 でダウンロードした 2 ファイルと `teams-knowledge-tool.html`（index.html のコピー）を平らに置き、確認のために `mock\` もコピーして、bat を `-Mock -NoBrowser` で起動すると `/` が 200 を返す（Claude はサインインしない）。実際のサインインと取得は本人が確かめる

## T5 実ブラウザでの確認（本人）
- やること: ふだん使うブラウザ（Edge か Chrome）で index.html を開き、ツール本体・server.ps1・bat を保存して新しいフォルダに移し、bat をダブルクリックする
- **完了条件:** 本人が次を確かめた。保存のときと起動のときに出た警告が、節の手順の文言と合う（合わなければ文言を直す）。会社 PC のポリシーで保存や実行が止められない。サインインして取得タブが開く
