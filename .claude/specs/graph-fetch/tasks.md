# Graph によるチャットの取得 — タスク

## T0 前提の確認（本人が実行）
- 触るファイル: `fetcher/verify.ps1`（作成済み）に次を足す。いずれも件数・型・成否だけを出す
  - スコープに User.Read を足し、`/me` の id が取れるか
  - `/me/chats?$expand=members` で、参加者の `userId` が取れるか、自分の id と一致する参加者が各チャットに 1 人いるか（件数）
  - `-OutputType Json` で受けて `ConvertFrom-Json` したとき、`createdDateTime` が文字列（`[string]`）で `Z` 付きの ISO か
- やること: `fetcher/検証を実行.bat` を本人が実行し、結果の枠だけを受け取る
- **完了条件:** V4・V5a と上の 3 項目が OK。V5a の件数と最古の日付が Teams の画面と合う、と本人が確かめた。V5a の秒数を記録した（1 チャットの取得時間の目安。AC10c の要否の判断に使う）。V5b が NG なら AC6 の差分取得をこの仕様から外すことを本人と合意した。V4 か V5a が NG なら、ここで止める

## T1 サンプルの graph raw
- 触るファイル: `samples/gen-samples.mjs`・`samples/raw_sample_graph_full.json`・`samples/raw_sample_graph_delta.json`
- やること: 架空の会話で、全件 raw（30 件・メンション・編集・システムメッセージを含む）と差分 raw（新しい 3 件と、編集 1 件・削除 1 件の新しい版）を生成する
- **完了条件:** `node samples/gen-samples.mjs` で 2 ファイルが出て、design.md の graph raw の形に合う

## T2 index.html の graph 取り込み
- 触るファイル: `index.html`
- やること: `validateRaw`・`messagesFromGraph`・normalize の分岐・統合のキーと版の比較・`mixed_sources`・`analyze` の除外・一覧のバッジと絞り込み・傾向・report の分母と発言一覧・取得元と「差分」の表示・report のカバレッジ
- **完了条件:** file:// で開き、T1 の 2 ファイルを読み込むと AC13・AC14・AC17・AC18 を満たす。全件だけなら ⚠ なし、差分だけなら ⚠ あり（AC15）。graph と既存の DOM のサンプルを同じ会話キーにし、ID を 1 件わざと同じにすると、両方が別のレコードとして残り `mixed_sources` が出る（AC16）。除外したもの（システム・削除）が、一覧で「除外」と出て、未分類の絞り込み・傾向の積み上げ・役割別の件数・report の未分類の割合の分母に入らない。既存のサンプルだけを読み込んだときの normalized・analysis が、変更前と同じになる（ただし `flags.system` のレコードの除外分を除く）

## T3 サーバー（-Mock で動くところまで）
- 触るファイル: `fetcher/server.ps1`・`fetcher/mock/*.json`
- やること: TcpListener（127.0.0.1 のみ。理由は design.md の代替案）・検査（Host・合言葉・Origin・Content-Type）・配信・`/api/chats`・`/api/fetch`・`/api/raws`・`/api/raw/<name>`・state・429 の再試行・-Mock・-NoBrowser・-Port
- **完了条件:** `powershell -File fetcher/server.ps1 -Mock -NoBrowser` で起動し、ブラウザで開いた URL に画面が出る。ポートが使用中のときは案内して止まる（AC3）。-Mock で保存した raw の `createdDateTime`・`lastModifiedDateTime` が、ダミーの JSON の文字列と 1 文字も違わない（AC11）

## T4 サーバーのテスト
- 触るファイル: `fetcher/tests/server_mock.ps1`
- やること: -Mock の子プロセスを起動し、API を順に叩いて終了させる
- **完了条件:** `powershell -ExecutionPolicy Bypass -File fetcher/tests/server_mock.ps1` が全項目 OK。項目：配信、合言葉なし・違う Host・違う Origin で 403（AC19）、一覧に無い chatId で 400、2 本を同時に送ると順に処理されて raw が 2 つでき state が壊れない（AC10）、full で raw が保存され `reachedTop:true`（AC12）、delta で `_delta` の raw と `stopReason:"delta"`、差分が 0 件なら `file:null` でファイルが増えない（AC7）、state が更新される、429 のあと成功する、失敗するチャットで raw も state もできない（AC9）、`/api/raw/../` で 404、`data/` と `fetcher/` が配られない（AC22）

## T5 取得タブ
- 触るファイル: `index.html`
- やること: CSP の `connect-src 'self'`、`api()`、取得タブ（一覧・選択・全件／新しい分だけ・進み具合・失敗の一覧・保存済みをすべて読み込む）
- **完了条件:** -Mock のサーバーから開いて、AC4〜AC10c を画面で確かめる（失敗するダミーのチャットを含めて選ぶ）。AC5 は design の表の 4 件の名前を 1 件ずつ確かめる。F5 のあとも取得でき、新しいタブで開くと案内が出る（AC10b）。取得中にサーバーを止めると AC10c の案内が出る。file:// と https で開いたときに取得タブが出ず、`fetch` が呼ばれない（AC4・AC21）

## T6 起動の bat と文書
- 触るファイル: `fetcher/Teamsナレッジを開く.bat`・`README.md`・`.claude/CLAUDE.md`・`.claude/specs/teams-extract-knowledge/requirements.md`
- やること: bat を書く。README に手順を足す。CLAUDE.md を design.md の改定案どおりに直す。元の要件の非目標に注記する
- **完了条件:** -Mock を付けた確認用の起動で、bat から画面が開く（サインインは T7 で本人が確かめる）。CLAUDE.md の説明・制約 2〜4・構成が、design.md の改定案どおりになっている

## T7 実データでの確認（本人）
- やること: 本人が bat を起動し、2〜3 件のチャットを全件取得 → しばらくしてから新しい分だけ取得する
- **完了条件:** 本人が次を確かめた（Claude は実データを見ない）
  - bat からサインインして画面が開く（AC1）。サインインの窓を閉じると、理由と案内が出てサーバーが立たない（AC2）
  - 一覧の名前が Teams の表示と合う（AC5）
  - 件数と最古の日付が Teams の画面と合う。差分で新しい発言だけが増える。⚠ が出ない
