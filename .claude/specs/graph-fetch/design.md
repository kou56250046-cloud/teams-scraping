# Graph によるチャットの取得 — 設計

## 全体

```
Teamsナレッジを開く.bat
  └ powershell -NoProfile -ExecutionPolicy Bypass -File fetcher/server.ps1
       0. Microsoft.Graph.Authentication が無ければ CurrentUser にインストール（verify.ps1 の Assert-Module）
       1. Connect-MgGraph -Scopes Chat.Read,User.Read → GET v1.0/me で自分の id（失敗 → 理由と案内を出して終了）
       2. HttpListener http://127.0.0.1:<port>/（使用中 → 案内して終了）
       3. 合言葉 k を乱数で作り、窓に URL を出してから Start-Process http://127.0.0.1:<port>/?k=<k>
       4. 要求を 1 件ずつ同期で処理（下の API）。取得中に来た要求は待ち行列で待ち、前が終わってから処理される
          （409 は返さない。二重の取得は画面のボタンを止めて防ぎ、ファイルと state は同期処理なので壊れない）
          窓を閉じると止まる

[ブラウザ] index.html（サーバーが配る。file:// でも従来どおり動く）  ※ 待ち受けは TcpListener（127.0.0.1 だけ）。代替案の表を参照
  取得タブ（location.hostname === '127.0.0.1' のときだけ）
    GET  /api/chats                 → 一覧を描く
    チェックしたチャットを 1 件ずつ:
    POST /api/fetch {chatId, mode}  → {ok, file, count, ...}（このチャットの取得が終わるまで返らない）
        └ ok なら GET /api/raw/<file> → addRaw(text)
    すべて終わったら recompute()
    GET  /api/raws                  → 保存済みの名前の一覧（「保存済みをすべて読み込む」）
```

進み具合は、画面が 1 チャットずつ POST することで出す（n / 全体）。サーバーにジョブの状態は持たない。

## サーバー（fetcher/server.ps1）

### API

| メソッド・パス | 返すもの | 失敗 |
| --- | --- | --- |
| GET `/` `/index.html` | リポジトリ直下の index.html（UTF-8） | — |
| GET `/api/chats` | `{ ok, me:{displayName}, chats:[{id, name, type, updated, lastFetchedAt, hasState}] }` 新しい順 | `{ok:false, status, code}` |
| POST `/api/fetch` 本文 `{chatId, mode:"full"\|"delta"}` | `{ ok, file, mode, count, pages, oldest, newest }`。差分が 0 件なら `file: null, count: 0` | 400（chatId が一覧に無い）、`{ok:false, status, code}` |
| GET `/api/raws` | `{ ok, files:[{name, size, modified}] }`（data/raw の `raw_*.json`） | — |
| GET `/api/raw/<name>` | そのファイルの中身をバイトのまま | 404（名前が `^raw_[^/\\]+\.json$` でない・無い） |

それ以外は 404。`/api/*` は次の検査を通ったものだけ処理し、通らなければ 403。

- Host が `127.0.0.1:<port>` と完全一致
- ヘッダー `X-Key` が合言葉と一致（画面は URL の `?k=` を読んで sessionStorage に入れ、`history.replaceState` で URL から消す。以後は sessionStorage から読む。無ければ取得タブに「bat の窓に出ている URL から開いてください」）
- POST は Origin が `http://127.0.0.1:<port>` と一致し、Content-Type が `application/json`

### 一覧（/api/chats）

`v1.0/me/chats?$expand=members&$top=50` を nextLink で最後まで。各チャットの名前は topic、無ければ members のうち `userId` が起動時の `/me` の id と違う人の displayName を 3 人まで「、」でつなぎ、4 人以上なら「 ほか N 人」を付ける。
結果の chatId の集合をサーバーが持ち、`/api/fetch` の chatId はこの集合にあるものだけを受ける。

### 取得（/api/fetch）

1. state の `chats[chatId].maxModified` を読む。mode が delta でも、これが無ければ full にする
2. full：`v1.0/chats/{id}/messages?$top=50`。
   delta：`…?$top=50&$orderby=lastModifiedDateTime%20desc&$filter=lastModifiedDateTime%20gt%20<maxModified>`
3. nextLink を最後までたどる。各ページは `Invoke-MgGraphRequest -OutputType Json` で**文字列のまま**受け取り、
   Windows PowerShell 5.1 の `ConvertFrom-Json` で読む（5.1 は ISO の文字列を DateTime に変えないので、日時は Graph の文字列のまま残る）。
   429 は Retry-After（無ければ 10 秒）だけ待って同じ URL を再試行する（最大 5 回）。それ以外の失敗は、そのチャットを失敗として返す（ファイルは作らない）
4. 0 件（delta のとき）ならファイルを作らず、state の `lastFetchedAt` だけ更新して `file: null` を返す
5. raw を組み立てて `data/raw/<name>.tmp` に書き、`<name>` に改名する（BOM なし UTF-8、`ConvertTo-Json -Depth 20 -Compress`。1 要素の配列が潰れないよう `messages` は `@()` で包む）
6. state を更新する：`maxModified` は、取れたメッセージの `lastModifiedDateTime` を `[DateTimeOffset]::Parse` で比べて最大のものの**Graph の文字列そのまま**（UTC・`Z` 付き。$filter にそのまま入れる）。0 件なら前の値のまま。ただし「取得を始めた時刻 − 2 分」より後ろには進めない（その場合は前の値か、その時刻の UTC 文字列）。ページをたどる間に読み終えたページの発言が編集されると、今回の raw に入らず次の `gt` からも漏れるため（レビュー FIX-004）。重なった分は normalize が ID で 1 件にまとめる。raw を保存したあとで state だけ書けなかったときは失敗にせず `stateError` を付けて返す。`lastFetchedAt` は今の時刻（UTC の `yyyy-MM-ddTHH:mm:ss.fffZ`）。一時ファイルに書いて置き換える

ファイル名：`raw_graph_<名前の安全な形 30 字まで（文字・数字・- だけを残し、ほかは _。. ・制御文字・絵文字を含めない）>_<chatId の FNV 8 桁>_<YYYYMMDD-HHmmss>[_delta].json`
（`\/:*?"<>|` と空白は `_` にする）

### -Mock

`-Mock` を付けると Connect-MgGraph と Graph の呼び出しをせず、`fetcher/mock/` のダミーを返す。テストとデモで使う。
ダミーは Graph の応答と同じ JSON の文字列で持ち、本番と同じ `ConvertFrom-Json` の経路を通す。ブラウザを開かない `-NoBrowser` と、ポートを決める `-Port`（既定 8770）も持つ。

| ダミーのチャット | 名前の確かめどころ（AC5） | 振る舞い |
| --- | --- | --- |
| topic の無い 1 対 1 | 相手の名前だけが出る（自分は出ない） | メッセージ 120 件・3 ページ |
| topic の無い 5 人のグループ | 「A、B、C ほか 1 人」（自分を除いた 4 人） | 1 ページ目のあと 429 を 1 回返す |
| 会議チャット（topic あり） | topic が出る | 差分用に、2 回目の取得では編集 1 件・新規 2 件を返す |
| topic のあるグループ | topic が出る | 必ず 500 で失敗する |

## データ構造

### graph raw（data/raw/raw_graph_*.json）

```
{
  schema: "teams-raw/1",
  fileId: "raw-YYYYMMDD-HHMM-<乱数4>",         // 既存と同じ書式（並べ替えに使われる）
  meta: {
    source: "graph",
    conversationKey: "<chatId>",
    conversationName: "<一覧と同じ名前>",
    conversationType: "1on1" | "group" | "meeting" | "unknown",
    view: "main",
    url: null,
    extractedAt: "<取得した時刻。時差付きの ISO>",
    extractorVersion: "graph-fetch/1",
    reachedTop: true | false,                  // full で最後まで → true / delta → false
    stopReason: "top" | "delta",
    messageCount: <件数>,
    collapsed: [],
    mode: "full" | "delta",
    since: "<delta の基準時刻>" | null,
    chatType: "<Graph の chatType そのまま>"
  },
  messages: [ <Graph の chatMessage そのまま> ... ]
}
```

### state（data/state.json）

```
{ schema: "teams-fetch-state/1",
  chats: { "<chatId>": { maxModified: "<ISO>", lastFetchedAt: "<ISO>", lastFile: "<name>" } } }
```

読めない・壊れているときは空として扱い、元のファイルを `state.json.broken-<時刻>` に残す。

## index.html の変更

| 場所 | 変更 |
| --- | --- |
| CSP（7 行目） | `connect-src 'none'` → `connect-src 'self'` |
| `validateRaw` | source が graph なら、messages の各要素に `id` と `createdDateTime` があることを確かめる |
| `messagesFromGraph(f)`（新規） | chatMessage → RawMessage。`text`：body が html なら `DOMParser` で読み、`<br>`・`</p>`・`</div>` を改行にしてから `textContent`。`author`：`from.user.displayName`（無ければ application の表示名、それも無ければ ''）。`timeAttr`：createdDateTime。`replyTo`：replyToId。`mentions`：`mentions[].mentioned.user.displayName`。`flags`：`{edited: !!lastEditedDateTime, deleted: !!deletedDateTime, system: messageType !== 'message'}`。`version`：lastModifiedDateTime |
| `normalize` の source 分岐 | `else if (source === 'graph')` で `messagesFromGraph` を使う |
| 統合のキー（516-524 行） | `conv.merged` のキーを `m.id` から `` `${source}:${m.id}` `` にする。取得元をまたいでは統合しない（graph と DOM の ID が偶然同じでも混ざらない）。dom と paste は今も ID が重ならないので結果は変わらない。レコードの `id` と `raw_ref.messageId` は今までどおり `m.id` を使う（graph と DOM が同じ ID のときはレコード id が重なるので、その場合だけ `id` の末尾に `#<source>` を付ける） |
| 統合の版の比較（519 行目） | 両方に `version` があれば `Date.parse(version)` で、なければ今までどおり `extractedAt` で比べる。同じなら先に読んだ方（fileId 順）を残す。graph 同士の重なりでは `duplicate_id` を出さない（全件と差分の重なりは想定どおりのため） |
| `mixed_sources` の条件（500-503 行） | 同じ会話の source が 2 種類以上なら出す（dom＋paste に限らない）。文言：「取得元が混ざっている（Graph・DOM）。取得元をまたいだ重複は統合していない」 |
| `analyze`（678-695 行） | `flags.system` か `flags.deleted` のレコードは item に `excluded: "system"\|"deleted"`・`categories: []` を付け、byCategory・byRole・未分類の割合の分子と分母から外す。`summary.excluded = {system, deleted}` |
| 一覧のバッジ（931 行） | `excluded` があれば「未分類」ではなく「除外（システム／削除）」を出す |
| 一覧の絞り込み（939 行） | 「未分類」の絞り込みに `excluded` のものを入れない |
| 傾向の積み上げ（1019 行） | `excluded` のものは数えない |
| report の未分類の割合（1141 行） | 母数を `n.records.length` から「除外を引いた件数」に変え、`summary.unclassifiedRatio` と一致させる。カバレッジに「分類から外した件数（システム N・削除 M）」を足す |
| report の発言一覧（1172 行） | 分類の欄に、除外したものは「除外（システム）」「除外（削除）」と書く。※ CSV（normalized.csv）にはもともと分類の列が無いので変えない（実装中に確認） |
| 取り込みタブの表・`reportMd` | 取得元の表示を `{dom:'DOM', paste:'貼り付け', graph:'Graph'}` で引く。stopReason が delta なら「差分」と出す。reachedTop が null の文言（1134 行の「範囲不明（貼り付け）」）は変えない（graph は null を使わない） |
| 取得タブ（新規） | `TABS` に `['fetch','取得']` を先頭に足す。127.0.0.1 以外では描画時に外す。`<section id="tab-fetch">`：ボタン（一覧を更新・全件取得・新しい分だけ取得・保存済みをすべて読み込む）、すべて選ぶ／外す、一覧の表（チェック・名前・種別・最後の更新・前回の取得）、進み具合、失敗の一覧。要素はすべて `h()` で組む |
| `api(path, opts)`（新規） | `fetch` を呼ぶ唯一の関数。`location.hostname !== '127.0.0.1'` なら例外にする。`X-Key` を付ける |

DOM の raw にある `flags.system` も分類から外れるようになる（今まで未分類に数えていたもの）。`RULES_VERSION` は変えない（キーワードは変えないため）。

## 触るファイル

| ファイル | 変更内容 |
| --- | --- |
| `fetcher/server.ps1`（新規・BOM 付き UTF-8） | サインイン・配信・API・取得・state・-Mock |
| `fetcher/Teamsナレッジを開く.bat`（新規・中身は ASCII） | server.ps1 を起動するだけ。終わったら pause |
| `fetcher/mock/*.json`（新規） | -Mock のダミー応答（架空の名前と本文だけ） |
| `fetcher/tests/server_mock.ps1`（新規） | -Mock で起動し、API・403・409・保存・state を確かめる |
| `index.html` | 上の表 |
| `samples/gen-samples.mjs`・`samples/raw_sample_graph_full.json`・`samples/raw_sample_graph_delta.json` | graph raw のダミー（編集・削除・システムメッセージ・メンションを含む） |
| `.claude/CLAUDE.md` | 説明と「絶対的な制約」2・3 を改める（下記） |
| `README.md` | 「Graph で取得する（おすすめ）」の手順を先頭に足す |
| `.claude/specs/teams-extract-knowledge/requirements.md` | 非目標の「Graph API を使った取得」に「graph-fetch で対応（チャットのみ）」と注記 |

### CLAUDE.md の改定案

- 1 行目の説明：「Graph API を使った取得ツールではない」→「チャットは Microsoft Graph から読み取りだけで取得する（fetcher/server.ps1）。会話を外部（LLM など）へ送信するツールではない」
- 制約 2：「ツールは実行時にネットワークへ一切アクセスしない」→「index.html が通信するのは、127.0.0.1 から開いたときの自分のサーバーだけ。サーバーが通信するのは Microsoft のサインインと graph.microsoft.com への GET だけ」
- 制約 3：「データは `<input type="file">` で読み込む。`fetch()` に頼らない」→「file:// で開いたときは `<input type="file">` で読み込み、`fetch()` を使わない。`fetch()` は取得タブの `api()` だけが使う」
- 制約 2 の見出し：「オフラインで完全に動く」→「分析はオフラインで完全に動く（通信するのは取得だけ）」
- 制約 4：「DB・認証・ホスティング・LLM API はいずれも使わない」→「Microsoft のサインインと Graph の読み取り（Chat.Read・User.Read）以外の外部サービスは使わない。DB・ホスティング・LLM API は使わない」
- 構成に `fetcher/`（取得サーバー・検証）と `data/`（実データ。リポジトリ直下にあるが .gitignore で除外）を足す

## 失敗のとき

| 起きること | 動き |
| --- | --- |
| サインイン失敗 | 窓に理由と案内を出して終了。サーバーは立てない |
| トークンの期限切れ（長時間開いたまま） | Graph が 401 → そのチャットを失敗として返す。画面に「bat を起動し直す」と出す |
| 429 | Retry-After だけ待つ。5 回を超えたら失敗 |
| 1 チャットの失敗 | ファイルも state も作らない。画面の失敗一覧に出し、次へ進む |
| 窓を閉じて途中で止まった | 書きかけは `.tmp` のまま残る（`/api/raws` は `.json` だけを返す）。state は前の値のまま |
| 画面を閉じた | サーバーは動き続ける。開き直しは bat の窓に出ている URL か、bat を起動し直す |
| 画面の側で POST が通信エラー | サーバーの側は取得を終えて保存している場合がある。画面は `/api/chats` を読み直して前回の取得日時を出し直し、「保存済みをすべて読み込む」を案内する（AC10c）。同じ raw を二重に読んでも fileId で弾かれる |
| 同じチャットを全件で 2 回取った | 別のファイルになる。読み込むと ID で 1 件にまとまり、`version` の新しい方が残る |

## 検討した代替案

| 案 | 採らなかった理由 |
| --- | --- |
| bat で取得して JSON を出し、index.html はファイル選択で読む | 画面のボタンだけで済ませたい、という要望に合わない |
| Runspace で取得を裏に回し、ジョブの状態をポーリングする | Runspace の中で Connect-MgGraph の認証を引き継げるか確かめられていない。1 チャットずつの POST で、チャット単位の進み具合は十分に出せる |
| ブラウザから直接 Graph を呼ぶ（MSAL.js） | アプリ登録が要る。CDN も使えない |
| 差分の raw も `reachedTop: true` にする | 差分だけを読んだときに「完全」と誤って表示される |
| 取得中の別の要求に 409 を返す | 同期処理のサーバーでは、取得中に「取得中」を判定する場所が無い（2 本目は待ち行列に入るだけ）。受け付けを分けるには Runspace が要る |
| 自分を表示名で見分ける | 同姓同名で誤る。User.Read を足して `/me` の id で照らす |
| `Invoke-MgGraphRequest` の既定（ハッシュテーブル）で受けて ConvertTo-Json | 日時が DateTime になり、5.1 の ConvertTo-Json で `/Date(ms)/` に化ける |
| サーバーが raw を正規化してから返す | 3 層が崩れる（raw をそのまま残すのが前提）。正規化は今の index.html に任せる |
| HttpListener（mail-ledger-map/push の形） | **実装中に変更（2026-12-23）。** HttpListener（HTTP.sys）は Host ヘッダで振り分けるだけで、127.0.0.1 以外の口でも待ち受けるため、AC19「127.0.0.1 でだけ待ち受ける」を満たせない。ループバックにだけ結び付けられる TcpListener（flow-monitor の形）にし、POST の本文（Content-Length）を自前で読む |

## 流用元

- `bunsekiya-manage/copilot-studio/tools/mail-ledger-map/push/server.ps1`：HttpListener・本文の読み取り・合言葉・Origin の検査・-DryRun・終了
- `bunsekiya-manage/copilot-studio/tools/flow-monitor/server.ps1`・`tests/server_mock.ps1`：Host の検査、配信のヘッダー、-Mock での実起動テスト
- `fetcher/verify.ps1`：`Get-AllPages`・`ConvertTo-Utc`・差分のクエリ
- `index.html`：`messagesFromPaste`（変換の手本）、`setupToolDownload`（開き方での出し分け）、`h()`
