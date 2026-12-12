# Teams会話抽出・PM/PL行動ナレッジ化ツール — 設計

## 全体像

```
[Teams Web(Chrome)] --ブックマークレット--> raw_*.json ─┐
[Teamsでコピー] --index.htmlに貼り付け--> raw(paste) ──┤（取り込んだ時点で自動ダウンロード）
                                                        ▼
                         index.html:  raw ──正規化・統合──> normalized ──分類──> analysis ──> report.md
                                       ↑ settings.json（役割・別名・会話の種別と名前）
```

各層は前の層と settings だけから決まる。違ってよいのは生成日時だけ。

## データ構造

### raw（抽出スクリプトの出力。ツールは書き換えない）
```ts
type RawFile = {
  schema: "teams-raw/1";
  fileId: string;              // "raw-" + 抽出日時 + 乱数6桁
  meta: {
    source: "dom" | "paste";
    conversationKey: string;   // URL などから取った会話の識別子（取り方は T2 で決める）。取れなければ "name:" + conversationName
    conversationName: string;  // 画面のタイトル（paste では利用者が入力）
    conversationType: "channel" | "group" | "1on1" | "meeting" | "unknown";
    view: "main" | "thread";   // チャネルのスレッドを開いた画面で取ったものは "thread"
    url: string | null;
    extractedAt: string;       // ISO8601（タイムゾーンのオフセット付き）
    extractorVersion: string;
    reachedTop: boolean | null;  // paste では null（範囲不明）
    stopReason: "top" | "user" | "timeout" | "error" | "paste";
    errorMessage?: string;
    messageCount: number;
    collapsed: { parentId: string; shownCount: number; visibleReplies: number }[];
      // 「N件の返信」が出ていた親ごとに、表示されていた数字と、その時点で見えていた返信の数
  };
  messages?: RawMessage[];     // source=dom
  pastedText?: string;         // source=paste（貼り付けた文字列をそのまま）
};

type RawMessage = {
  id: string;                  // DOM のメッセージ ID。取れなければハッシュ（idSource で区別）
  idSource: "dom" | "hash";
  replyTo: string | null;
  author: string;
  timeAttr: string | null;     // <time datetime> などの機械可読な値
  timeText: string | null;     // 画面に出ている日時の文字列
  text: string;
  mentions: string[];
  flags: { edited: boolean; deleted: boolean; system: boolean };
};
```
index.html は raw を読み込んだときに、**ファイルの文字列そのもの**も保持しておく（AC7：そのまま書き出すため）。

### settings
```ts
type Settings = {
  schema: "teams-settings/1";
  aliases: Record<string, string>;                // 表示名 → 正規の名前（名寄せ）
  people: Record<string, "PM" | "PL" | "other">;  // 正規の名前 → 役割
  conversations: Record<string /*conversationKey*/, {
    name?: string;                                // 表示する会話名の上書き
    type?: RawFile["meta"]["conversationType"];   // 種別の上書き
  }>;
};
```
分類ルールは settings に入れない（UI で編集しない。非目標）。

### 統合の規則（正規化のときに行う）
1. raw を `fileId` で並べる。同じ `fileId` を2回読み込んだ場合は、2回目を取り込まずに画面で知らせる
2. 統合のキーは **`conversationKey` + `messageId`**。別の会話キーのあいだでは、決して統合しない
3. 同じキーのメッセージが複数の raw にあるときは、`extractedAt` が新しい方を採る。`raw_ref` も採った方を指す。`duplicate_id`（情報）の警告を出す
4. `conversationName` が raw ごとに違うとき（チャネルとスレッド画面など）は、settings の `conversations[key].name` があればそれを使う。無ければ `view: "main"` の raw のうち最新のものの名前を使う
5. 同じ `conversationKey` に `source: "dom"` と `"paste"` の両方があるときは、どちらも残して統合しない。`mixed_sources`（品質）の警告を出す
6. `aliases` で作者名を正規化し、`people` で役割を付ける

### 警告の区分
| code | 区分 | 意味 |
|---|---|---|
| `incomplete_conversation` | 欠け | `reachedTop: false`（stopReason が user／timeout／error） |
| `collapsed_replies` | 欠け | 折りたたまれた返信が、統合した後も期待する件数に達していない（親ごと） |
| `orphan_reply` | 欠け | `replyTo` の親が見つからない。かつ、その会話が `reachedTop: true` |
| `date_unparsed` | 品質 | 日時が読めない（`at: null`） |
| `paste_line_unparsed` | 品質 | 貼り付けの行が見出しとして解釈できなかった（本文として前の発言に連結して残す） |
| `mixed_sources` | 品質 | 同じ会話に DOM と貼り付けが混在しているため、二重に数えている可能性がある |
| `orphan_reply_partial` | 情報 | 親が見つからないが、その会話は `reachedTop` が false／null（範囲の外にある可能性） |
| `date_relative` | 情報 | 「昨日」などの相対日時を、抽出日時を基準に解決した |
| `duplicate_id` | 情報 | 複数の raw にあった同じメッセージを統合した |

⚠ を出す条件（AC19）は、「欠け」が1件以上あるとき。`reachedTop: null`（貼り付け）は ⚠ を出さず、カバレッジに「範囲不明」と表示する。

### 折りたたみの解消の判定（AC20）
- 期待する件数 = `shownCount` の意味しだいで決まる。Teams の「N件の返信」が「隠れている件数」なら `shownCount + visibleReplies`、「総数」なら `shownCount`。**どちらなのかは T2 で確かめ、`COLLAPSED_MEANS` 定数で固定する**
- 統合後に `replyTo == parentId` の件数を数え、期待する件数以上なら解消とする。足りなければ `collapsed_replies` 警告（detail に不足の件数）を出す
- 同じ親について複数の raw に collapsed の情報があれば、期待する件数の最大値を使う

### 日時の解決
- `timeAttr` があれば使う（`atPrecision: "exact"`）
- `timeText` の場合、日付と時刻があれば `"minute"`、日付だけなら `"date"`
- 「昨日 10:30」「月曜日 9:00」「10:30」などの相対日時は、raw の `extractedAt` を基準に解決し、`"relative"` にして `date_relative` 警告を出す（※SPEC-101。ゲートで確認する）
- 解決できなければ `at: null` で `"none"`、`date_unparsed` 警告を出す

### normalized
```ts
type Normalized = {
  schema: "teams-normalized/1";
  generatedAt: string;
  settingsHash: string;        // settings をキー順に並べた JSON から作る FNV-1a ハッシュ
  sources: { fileId: string; conversationKey: string; conversationName: string;
             conversationType: string; source: string; view: string;
             reachedTop: boolean | null; stopReason: string; messageCount: number;
             oldest: string | null; newest: string | null }[];
  records: {
    id: string;                // `${conversationKey}:${messageId}`
    raw_ref: { fileId: string; messageId: string };
    conversationKey: string; conversation: string; conversationType: string;
    threadId: string; replyTo: string | null;
    at: string | null; atPrecision: "exact" | "minute" | "date" | "relative" | "none";
    author: string; authorRaw: string; role: "PM" | "PL" | "other";
    text: string; mentions: string[];
    flags: { edited: boolean; deleted: boolean; system: boolean };
  }[];
  warnings: { level: "gap" | "quality" | "info"; code: string;
              conversationKey: string; raw_ref: { fileId: string; messageId: string } | null;
              detail: string }[];
};
```
- `records` は `at`（null は末尾）→ `conversationKey` → `messageId` の順に並べ、決定的にする
- `warnings` も `level` → `code` → `conversationKey` → `messageId` の順に並べる

### analysis
```ts
type Analysis = {
  schema: "teams-analysis/1";
  generatedAt: string;
  rulesVersion: string;        // "rules-1"
  normalizedRef: { settingsHash: string; recordCount: number; contentHash: string };
  items: { recordId: string;
           categories: { key: CategoryKey; matched: string[] }[];   // 空なら未分類
           deadlines: { text: string; resolved: string | null }[] }[];
  summary: { byCategory: Record<CategoryKey | "unclassified", number>;
             byRole: Record<string, number>; unclassifiedRatio: number };
};
type CategoryKey = "instruct" | "deadline" | "progress" | "risk" | "decision" | "meeting";
```
分類は全員の発言に対して行う。PM/PL に絞るのは表示と report の側。

### 分類ルール（rules-1。index.html にコードとして持つ）
| key | 名前 | 例となるパターン |
|---|---|---|
| instruct | 指示・依頼 | お願いします／対応して／やっておいて／確認してください／担当は |
| deadline | 期限設定 | までに／期限／締め切り／〆／日付（12/20、12月20日）／来週○曜 |
| progress | 進捗確認 | 進捗／状況どう／どうなって／終わりましたか／いかがでしょう |
| risk | リスク・課題対応 | 遅れ／遅延／課題／リスク／懸念／ブロッカー／問題 |
| decision | 判断・決定 | で行きます／で進めます／決定／承認／方針／確定 |
| meeting | 会議調整 | MTG／会議／打ち合わせ／定例／招集／時間ください |

### 期限の抽出
`(\d{1,2})[/月](\d{1,2})日?`、`(今日|明日|明後日|今週|来週)(中|[月火水木金土日]曜)?`、`(\d{1,2})時` などに「まで」が続くものを抽出する。`resolved` は発言日を基準に解決できたときだけ入れ、解決できなければ `null` にする。発言日が `at: null` の発言は `resolved: null` にする。

## 処理の流れ

### DOM の構造の確認（T2。利用者が実行する）
`extractor/dom-probe.js`：DevTools のコンソールに貼る（またはブックマークレットとして実行する）スニペット。
- メッセージ一覧らしい領域から代表のメッセージを数件選び、祖先と子孫のタグ・`data-tid`・`role`・`id` の形・`class` を木の形で出す
- **テキストノードと、`aria-label`・`title`・`alt` などの値はすべて `«N文字»` に置き換える。** ID の値は形だけを残す（例：`1702345678901` → `digits(13)`）
- 結果はクリップボードにコピーされる。利用者はそれを目で見て、人名や本文が含まれていないことを確かめてから Claude に渡す
- URL も同じように形だけを出す（会話キーの取り方を決めるため）

### 抽出スクリプト（extractor/extractor.js → ブックマークレット）
1. 二重起動を確認する（`window.__teamsExtractor` があれば、そのパネルを前面に出して終わる）
2. 画面の右上に小さなパネル（件数・最古の日時・停止ボタン）を出す
3. スクロール領域を `SELECTORS` から探す。見つからなければ、パネルにエラーを出して終わる（保存はしない）
4. ループ：表示中のメッセージを読んで `Map<id, RawMessage>` に追記する。「N件の返信」は親ごとに `collapsed` へ記録する → `scrollTop = 0` → 新しいノードを最大 `WAIT_MS`（既定 2500ms）待つ
   - 3回続けて新しい ID が増えず、`scrollTop == 0` なら、`reachedTop = true` で終える
   - 停止ボタンなら `"user"`。全体が `MAX_MINUTES`（既定 20）を超えたら `"timeout"`。例外なら `"error"`
   - **折りたたまれた返信は自動で展開する。** 上まで到達した後、記録した親ごとに「N件の返信」を押し、返信を読み取る
     - その場で展開されるタイプ：押して新しいノードを待ち、読み取る
     - 別のペインや画面で開くタイプ：開く → 最後までスクロールして読む → 閉じて元に戻る、を親ごとに繰り返す
     - どちらのタイプかは T2 で確かめ、`EXPAND_MODE`（`"inline"` / `"pane"` / `"off"`）で固定する
     - 展開に失敗した親はそのまま `collapsed` に残る（→ 正規化で `collapsed_replies` 警告になる）。手動でスレッド画面を開いて再実行しても補える
5. どの終わり方でも、集めた分を `raw_*.json` としてダウンロードする
6. 会話の種別は画面から推定し、推定できなければ `"unknown"` にする

`SELECTORS`・`COLLAPSED_MEANS`・会話キーの取り方は、ファイルの先頭の1つのオブジェクトに集める。値は T2 の結果で決める。

### 貼り付けの解析（正規化のとき）
- `project-tools` の `parseChat` を移植して使う。見出しのパターンは、実際にコピーした文字列の形で確かめる（T8。利用者が、人名と本文を伏せた形の見本を用意する）
- 解釈できない行は、前の発言の本文に連結して残し、`paste_line_unparsed` 警告を出す
- ID は「作者＋日時＋本文の先頭」からハッシュで作る

### index.html の画面
タブを6つ置く：取り込み／設定／一覧／傾向／期限／出力
- **取り込み**：raw JSON を複数選ぶ。貼り付け欄では、会話名と種別を入力して「raw として取り込む」を押す（その場で raw を自動ダウンロードする）。読み込んだ raw の表（件数・期間・reachedTop・stopReason・警告数）と、警告の区分別の件数を出す
- **設定**：作者の一覧から別名と役割を登録し、会話名と種別を上書きする。settings.json を保存・読み込みする
- **一覧**：絞り込み（人・役割・分類・期間・会話）。スレッドは親の下に字下げして表示する。分類のバッジと根拠のキーワードを強調する。期間で絞り込んでも、`at: null` の発言は末尾の「日時不明」の枠に件数とともに出す（※SPEC-103）
- **傾向**：PM/PL の週ごとの件数（分類別の積み上げ棒）と、曜日×1時間刻みのヒートマップ。グラフに使うのは `atPrecision` が exact／minute／relative の発言だけで、外した件数をグラフの下に出す（※SPEC-102）
- **期限**：期限の言及の表
- **出力**：raw（そのまま）／normalized.json／normalized.csv（BOM 付き UTF-8）／analysis.json／report.md／settings.json

状態はメモリだけに持つ（raw の配列と元の文字列、settings）。normalized と analysis は毎回そこから作る。

### report.md の構成
```
# Teams 会話ナレッジ用レポート（生成日時・rulesVersion・settingsHash）
⚠ 不完全なデータを含む ＋ 該当する会話の一覧（欠けがあるときだけ）
## カバレッジ        会話ごとの件数・期間・reachedTop（true/false/範囲不明）・stopReason・未解消の折りたたみ
                     警告の件数（区分別・コード別）、未分類の割合
## 渡し方の注意      「normalized.json（全件）と一緒に渡すこと。この分類はキーワードのルールによる粗い判定」
## Claude への依頼文の雛形
## PM/PL の発言（時系列）   日時・会話・発言者・分類・本文。返信は親の下に置く
## 期限の言及一覧
```

## 触るファイル
| ファイル | 変更内容 |
|---|---|
| `index.html` | 新規。ツール本体（CSS と JS を内包） |
| `extractor/dom-probe.js` | 新規。DOM の構造だけを、文字を伏せて出すスニペット |
| `extractor/extractor.js` | 新規。抽出スクリプトの元のコード |
| `build.mjs` | 新規。extractor.js からブックマークレットを作り、index.html の印のあいだに埋め込む（Node 標準モジュールだけで書く） |
| `samples/*.json` / `samples/paste_sample.txt` / `samples/settings_sample.json` | 新規。ダミーのデータ |
| `README.md` | 新規。使い方 |
| `.gitignore` | 新規。`raw_*` `normalized_*` `analysis_*` `report_*` を除外する |

## 流用する既存実装
| 用途 | 元 | 扱い |
|---|---|---|
| 貼り付けパーサ | `~/projects/project-tools/index.html:7001-7167`（`CHAT_FORMATS`・`DECOR`・`dateLine`・`parseChat`） | 移植する。`at` が文字列なので ISO への変換をかぶせる |
| CSV 出力 | 同 `:5265` `csvSafe` / `:5273` `toCsv` | そのまま移植する（BOM・CRLF・数式インジェクション対策つき） |
| ダウンロード | 同 `:12611` `download` | `document.createElement('a')` に書き換えて移植する |
| SVG の棒グラフ | `~/.claude/skills/dashboard/assets/dash.js` の `bar`・`scale` | 積み上げ棒に必要な部分だけを移植する。ヒートマップは新規に書く |

見つからなかったもの：ブックマークレット、発言のキーワード分類。どちらも新規に書く。

## 検討した代替案
| 案 | 採らなかった理由 |
|---|---|
| Graph API（MSAL.js） | ゲストではアプリ登録と管理者の同意が得られない見込み。raw の形式が同じなら、取得経路を足すだけで済む |
| Chrome 拡張 | 社内の PC では拡張のインストールが制限されていることが多い |
| claude-in-chrome で実際の DOM を読む | 顧客の会話の本文が LLM に渡る。構造だけを伏せ字で出すスニペットに変えた |
| 抽出スクリプトが normalized まで作る | raw を「そのまま」に保てなくなり、正規化を直すたびに再抽出が必要になる |
| messageId だけで統合する | 会話をまたいで ID が衝突する可能性がある。会話キーと組にする |
| DOM と貼り付けをハッシュで突き合わせて統合する | 作者名や日時の書き方が違うので、突き合わせを誤る危険がある。警告を出して人の判断に任せる |
| HTML から LLM で分類する | 会話が外部へ送信される |
| IndexedDB に自動保存する | 実データがブラウザに残り、管理しにくい |
