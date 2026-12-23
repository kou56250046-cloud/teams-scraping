// ダミー会話のサンプルを作る（実データではない）。node samples/gen-samples.mjs
// 異常ケース: 日時が読めない / 相対日時 / 重複ID / 別会話の同じID / 孤立した返信 / DOMと貼り付けの混在 / 中断 / 折りたたみ（解消・未解消） / Graph の全件と差分（編集・削除・システムメッセージ・メンション）
import { writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = dirname(fileURLToPath(import.meta.url));
const save = (name, obj) => writeFileSync(join(dir, name), JSON.stringify(obj, null, 2) + '\n', 'utf8');

const PM = '佐藤 PM';
const PM_GUEST = '佐藤 PM (ゲスト)';
const PL = '鈴木 PL';
const M1 = '田中 開発';
const M2 = '高橋 テスト';

let seq = 0;
// iso: JST の 'YYYY-MM-DD HH:mm'。UTC の ISO にして timeAttr に入れる
function msg(id, author, jst, text, extra = {}) {
  seq++;
  const timeAttr = jst ? new Date(jst.replace(' ', 'T') + ':00+09:00').toISOString() : null;
  return {
    id, idSource: 'dom', replyTo: null, author,
    timeAttr, timeText: jst ? jst.slice(5).replace('-', '/') : null,
    text, mentions: [], flags: { edited: false, deleted: false, system: false },
    ...extra,
  };
}
function file(fileId, meta, messages) {
  return {
    schema: 'teams-raw/1', fileId,
    meta: { extractorVersion: 'sample', errorMessage: undefined, collapsed: [], ...meta, messageCount: messages.length },
    messages,
  };
}

// 1. チャネル（メイン画面）
const CH = '19:chan-dev@thread.tacv2';
const chMain = [
  msg('c01', PM, '2026-11-02 09:00', '今週のスプリント計画です。ログイン画面は田中さん、API は鈴木さんで担当お願いします。'),
  msg('c02', PL, '2026-11-02 09:20', '承知しました。API は11/6までに一次版を出します。', { replyTo: 'c01' }),
  msg('c03', M1, '2026-11-02 09:31', '了解です', { replyTo: 'c01' }),
  msg('c04', PM, '2026-11-04 17:30', 'ログイン画面の進捗どうですか？', { mentions: [M1] }),
  msg('c05', M1, '2026-11-04 17:45', '8割です。明日中に終わります。', { replyTo: 'c04' }),
  msg('c06', PL, '2026-11-05 10:00', 'API の認証部分で外部仕様の確認待ちがあり、1日遅れるリスクがあります。'),
  msg('c07', PM, '2026-11-05 10:15', '了解。先方には私から確認します。課題管理表に登録しておいてください。', { replyTo: 'c06' }),
  msg('c08', PM, '2026-11-09 09:00', '仕様確認のスレッドです。認証方式は OAuth で進めます。'),
  msg('c09', M2, '2026-11-09 09:10', 'テスト観点を整理します', { replyTo: 'c08' }),
  msg('c10', PM, '2026-11-11 13:00', '来週の定例は水曜 14時に変更します。'),
  msg('c11', PL, '2026-11-12 18:00', '結合テストの準備状況いかがでしょう？'),
  msg('c12', M2, '2026-11-12 18:30', '環境の構築が遅延しています。ブロッカーは DB の権限です。', { replyTo: 'c11' }),
  msg('c13', PM, '2026-11-16 08:50', 'リリース判定会議は 11/27 で確定です。それまでに残課題を0件にしてください。'),
  msg('c14', PL, '2026-11-16 09:05', '承知しました。残課題の一覧を作ります。', { replyTo: 'c13' }),
  msg('c15', M1, '2026-11-18 11:00', '残課題の一覧を共有しました'),
  msg('c16', PM, '2026-11-19 16:00', 'ありがとうございます。', { replyTo: 'c15' }),
  msg('c17', M1, '2026-11-20 10:00', '（親が取れていない返信）こちらも対応済みです', { replyTo: 'c-missing' }),   // 孤立した返信（reachedTop=true なので欠け）
  msg('c18', PM, '2026-11-23 09:00', 'デモ用のデータ準備をお願いします。期限は 11/25 です。'),
  msg('c19', PL, '2026-11-24 15:00', 'デモデータの件、方針は本番の匿名化データで行きます。'),
  msg('c20', PM, '2026-11-26 19:00', '明日の判定会議、資料の最終確認をお願いします。'),
];
save('raw_sample_channel_main.json', file('raw-20261212-1500-aaaaaa', {
  source: 'dom', conversationKey: CH, conversationName: '開発チャネル', conversationType: 'channel', view: 'main',
  url: 'https://teams.microsoft.com/sample/channel', extractedAt: '2026-12-12T15:00:00+09:00',
  reachedTop: true, stopReason: 'top',
  collapsed: [
    { parentId: 'c08', shownCount: 3, visibleReplies: 1 },   // スレッド画面で解消する
    { parentId: 'c13', shownCount: 2, visibleReplies: 1 },   // 未解消のまま（欠け）
  ],
}, chMain));

// 2. チャネルのスレッド画面（c08 の返信を補う。c08・c09 は重複）
const chThread = [
  msg('c08', PM, '2026-11-09 09:00', '仕様確認のスレッドです。認証方式は OAuth で進めます。'),
  msg('c09', M2, '2026-11-09 09:10', 'テスト観点を整理します', { replyTo: 'c08' }),
  msg('c08r1', PL, '2026-11-09 09:40', 'トークンの有効期限は先方に確認が必要です。', { replyTo: 'c08' }),
  msg('c08r2', PM, '2026-11-09 10:00', '確認しておきます。11/10までに回答をもらいます。', { replyTo: 'c08' }),
  msg('c08r3', M1, '2026-11-09 10:30', '実装はそれまで保留にします', { replyTo: 'c08' }),
];
save('raw_sample_channel_thread.json', file('raw-20261212-1510-bbbbbb', {
  source: 'dom', conversationKey: CH, conversationName: '開発チャネル > 仕様確認', conversationType: 'channel', view: 'thread',
  url: 'https://teams.microsoft.com/sample/thread', extractedAt: '2026-12-12T15:10:00+09:00',
  reachedTop: true, stopReason: 'top',
}, chThread));

// 3. グループチャット（相対日時・日時不明・別会話と同じID m100）
const GR = '19:grp-pmo@thread.v2';
const group = [
  msg('m100', PM, '2026-11-03 08:30', '朝会の議題です。各自の進捗を共有してください。'),
  msg('g02', M1, '2026-11-03 08:35', '画面は予定どおりです'),
  msg('g03', M2, '2026-11-03 08:36', 'テスト計画を作成中です'),
  msg('g04', PL, '2026-11-10 08:30', '今週の打ち合わせは木曜に移します。'),
  msg('g05', PM_GUEST, '2026-11-10 08:40', '了解です。資料は前日までにください。'),   // 別名（ゲスト表記）
  msg('g06', PM, '2026-11-17 08:30', 'スケジュールに遅れが出ている項目はありますか？'),
  msg('g07', M1, '2026-11-17 08:45', 'ありません'),
  msg('g08', PL, '2026-11-24 08:30', 'リリース後の運用体制について、来週MTGを設定します。'),
  msg('g09', PM, '2026-11-24 08:50', 'お願いします。体制案は鈴木さんでまとめてください。'),
  msg('g10', M2, '2026-12-01 09:00', '性能テストの結果を共有します。問題なしです。'),
  msg('g11', PM, '2026-12-08 09:00', '年末の対応方針を決定しました。12/26 で作業を締めます。'),
  { ...msg('g12', PL, null, '昨日の件、対応しました。'), timeText: '昨日 10:30' },   // 相対日時
  { ...msg('g13', M1, null, 'ありがとうございます'), timeText: '時刻不明' },          // 日時が読めない
  msg('g14', PM, '2026-12-11 17:00', '明日までに週報をお願いします。'),
  msg('g15', M2, '2026-12-11 17:30', 'お疲れさまです'),
];
save('raw_sample_group.json', file('raw-20261212-1520-cccccc', {
  source: 'dom', conversationKey: GR, conversationName: 'PMO 定例グループ', conversationType: 'group', view: 'main',
  url: 'https://teams.microsoft.com/sample/group', extractedAt: '2026-12-12T15:20:00+09:00',
  reachedTop: true, stopReason: 'top',
}, group));

// 4. 1対1（m100 が別会話と同じID）
const ONE = '19:1on1-sato-suzuki@unq.gbl.spaces';
const oneOnOne = [
  msg('m100', PM, '2026-11-06 19:00', '来週のレビュー、論点を整理しておいてください。'),
  msg('o02', PL, '2026-11-06 19:10', '承知しました。懸念点も合わせてまとめます。'),
  msg('o03', PM, '2026-11-13 20:00', '先方との調整、状況どうですか？'),
  msg('o04', PL, '2026-11-13 20:20', '回答待ちです。来週月曜までに来なければエスカレーションします。'),
  msg('o05', PM, '2026-11-13 20:25', 'その方針で進めてください。'),
  msg('o06', PM, '2026-11-20 21:00', 'メンバーの稼働、問題ありませんか？'),
  msg('o07', PL, '2026-11-20 21:15', '田中さんが少し逼迫しています。タスクを再配分します。'),
  msg('o08', PM, '2026-11-27 18:00', '判定会議おつかれさまでした。次フェーズの計画を 12/4 までに作ってください。'),
  msg('o09', PL, '2026-12-04 17:00', '次フェーズ計画を送りました。'),
  msg('o10', PM, '2026-12-05 09:00', '確認しました。この案で承認します。'),
];
save('raw_sample_1on1.json', file('raw-20261212-1530-dddddd', {
  source: 'dom', conversationKey: ONE, conversationName: '佐藤 PM / 鈴木 PL', conversationType: '1on1', view: 'main',
  url: 'https://teams.microsoft.com/sample/1on1', extractedAt: '2026-12-12T15:30:00+09:00',
  reachedTop: true, stopReason: 'top',
}, oneOnOne));

// 5. 会議チャット（停止ボタンで中断）
const MT = '19:meeting-review@thread.v2';
const meeting = [
  msg('t01', PM, '2026-12-03 14:00', 'レビュー会議を始めます。議事は鈴木さんお願いします。'),
  msg('t02', PL, '2026-12-03 14:05', '承知しました'),
  msg('t03', M1, '2026-12-03 14:20', '指摘事項は課題表に追加します'),
  msg('t04', PM, '2026-12-03 14:40', '指摘の修正は 12/10 締め切りでお願いします。'),
  msg('t05', M2, '2026-12-03 14:45', '再テストの日程を調整します'),
  msg('t06', PL, '2026-12-03 14:50', '次回のレビューは 12/11 で招集します'),
  msg('t07', PM, '2026-12-03 15:00', '以上で終わります'),
  msg('t08', M1, '2026-12-03 15:01', 'ありがとうございました'),
];
save('raw_sample_interrupted.json', file('raw-20261212-1540-eeeeee', {
  source: 'dom', conversationKey: MT, conversationName: 'レビュー会議', conversationType: 'meeting', view: 'main',
  url: 'https://teams.microsoft.com/sample/meeting', extractedAt: '2026-12-12T15:40:00+09:00',
  reachedTop: false, stopReason: 'user',
}, meeting));

// 6. 貼り付け（グループと同じ会話キー → mixed_sources）
const pasted = [
  '2026年12月1日',
  '高橋 テスト 9:00',
  '性能テストの結果を共有します。問題なしです。',
  '佐藤 PM 9:10',
  'ありがとうございます。本番リリースは 12/15 で進めます。',
  '(編集済み)',
  '鈴木 PL 9:20',
  '承知しました。リリース手順の確認をお願いします。',
].join('\n');
writeFileSync(join(dir, 'paste_sample.txt'), pasted + '\n', 'utf8');
save('raw_sample_paste.json', {
  schema: 'teams-raw/1', fileId: 'raw-20261212-1550-ffffff',
  meta: {
    source: 'paste', conversationKey: GR, conversationName: 'PMO 定例グループ', conversationType: 'group', view: 'main',
    url: null, extractedAt: '2026-12-12T15:50:00+09:00', extractorVersion: 'paste',
    reachedTop: null, stopReason: 'paste', messageCount: 0, collapsed: [],
  },
  pastedText: pasted,
});

// 8. Graph で取得した会議チャット（全件と差分）。messages は Graph の chatMessage の形そのまま（新しい順）
const GC = '19:meeting_sample-weekly@thread.v2';
const TENANT = '00000000-0000-0000-0000-0000000000aa';
const UID = { [PM]: 'u-0001', [PL]: 'u-0002', [M1]: 'u-0003', [M2]: 'u-0004' };
const utc = (jst) => new Date(jst.replace(' ', 'T') + ':00+09:00').toISOString();   // 2026-11-02T00:00:00.000Z
const gUser = (name) => ({ '@odata.type': '#microsoft.graph.teamworkUserIdentity', id: UID[name], displayName: name, userIdentityType: 'aadUser', tenantId: TENANT });
// html: 本文の HTML。at: メンションする人の配列（本文の <at id="n"> と対応）
function gmsg(id, author, jst, html, { at = [], edited = null, deleted = null, modified = null, system = null } = {}) {
  const created = utc(jst);
  return {
    id, replyToId: null, etag: id, messageType: system ? 'systemEventMessage' : 'message',
    createdDateTime: created,
    lastModifiedDateTime: modified ? utc(modified) : created,
    lastEditedDateTime: edited ? utc(edited) : null,
    deletedDateTime: deleted ? utc(deleted) : null,
    subject: null, summary: null, chatId: GC, importance: 'normal', locale: 'en-us', webUrl: null,
    channelIdentity: null, policyViolation: null,
    eventDetail: system || null,
    from: system ? null : { application: null, device: null, user: gUser(author) },
    body: system ? { contentType: 'html', content: '<systemEventMessage/>' } : { contentType: 'html', content: deleted ? '' : html },
    attachments: [],
    mentions: at.map((name, i) => ({ id: i, mentionText: name, mentioned: { application: null, device: null, conversation: null, tag: null, user: gUser(name) } })),
    reactions: [],
  };
}
const ms = (jst) => String(Date.parse(utc(jst)));   // Graph の id はミリ秒の数字
const gfull = [
  gmsg(ms('2026-12-01 09:59'), null, '2026-12-01 09:59', '', { system: { '@odata.type': '#microsoft.graph.callEndedEventMessageDetail', callDuration: 'PT59M' } }),
  gmsg(ms('2026-12-01 09:00'), null, '2026-12-01 09:00', '', { system: { '@odata.type': '#microsoft.graph.callStartedEventMessageDetail' } }),
  gmsg(ms('2026-11-30 18:00'), PM, '2026-11-30 18:00', '<p>明日の定例の議題を送ります。</p><ul><li>進捗</li><li>課題</li></ul>'),
  gmsg(ms('2026-11-28 10:00'), M2, '2026-11-28 10:00', '<p>結合テストの消化率は 80% です。</p>'),
  gmsg(ms('2026-11-27 17:00'), PL, '2026-11-27 17:00', '<p><at id="0">田中 開発</at> 画面の不具合 3 件、12/3 までに修正をお願いします。</p>', { at: [M1] }),
  gmsg(ms('2026-11-27 16:00'), PM, '2026-11-27 16:00', '<p>来週のリリース判定は 12/5 に決定しました。</p>'),
  gmsg(ms('2026-11-26 11:00'), M1, '2026-11-26 11:00', '<p>了解です</p>'),
  gmsg(ms('2026-11-26 10:30'), PL, '2026-11-26 10:30', '<p>環境の切り替えで半日遅れるリスクがあります。<br>対策を検討します。</p>', { edited: '2026-11-26 10:35', modified: '2026-11-26 10:35' }),
  gmsg(ms('2026-11-25 09:00'), PM, '2026-11-25 09:00', '<p>進捗はいかがですか？</p>'),
  gmsg(ms('2026-11-24 15:00'), M2, '2026-11-24 15:00', '<p>テスト環境の準備ができました</p>'),
  gmsg(ms('2026-11-24 09:00'), PM, '2026-11-24 09:00', '<p><at id="0">鈴木 PL</at> <at id="1">高橋 テスト</at> 今週の定例は木曜 10 時に変更します。</p>', { at: [PL, M2] }),
  gmsg(ms('2026-11-21 18:00'), PL, '2026-11-21 18:00', '<p>（取り消された発言）</p>', { deleted: '2026-11-21 18:05', modified: '2026-11-21 18:05' }),
  gmsg(ms('2026-11-21 17:00'), M1, '2026-11-21 17:00', '<p>API の仕様、確認待ちです</p>'),
  gmsg(ms('2026-11-20 13:00'), PM, '2026-11-20 13:00', '<p>先方への確認は私が対応します。課題表に登録をお願いします。</p>'),
  gmsg(ms('2026-11-20 10:00'), PL, '2026-11-20 10:00', '<p>認証の外部仕様が未確定で、ブロッカーになっています。</p>'),
  gmsg(ms('2026-11-19 09:00'), M2, '2026-11-19 09:00', '<p>テスト観点表を共有しました</p>'),
  gmsg(ms('2026-11-18 17:30'), PM, '2026-11-18 17:30', '<p>ありがとうございます。&lt;重要&gt; 金曜までに目を通します &amp; コメントします。</p>'),
  gmsg(ms('2026-11-18 17:00'), M1, '2026-11-18 17:00', '<p>設計書を更新しました</p>'),
  gmsg(ms('2026-11-17 09:30'), PL, '2026-11-17 09:30', '<p>承知しました。11/21 までに一次版を出します。</p>'),
  gmsg(ms('2026-11-17 09:00'), PM, '2026-11-17 09:00', '<p>API 設計は鈴木さん、画面は田中さんで担当お願いします。</p>'),
  gmsg(ms('2026-11-16 16:00'), M2, '2026-11-16 16:00', '<p>よろしくお願いします</p>'),
  gmsg(ms('2026-11-16 15:00'), M1, '2026-11-16 15:00', '<p>よろしくお願いします</p>'),
  gmsg(ms('2026-11-16 14:30'), PL, '2026-11-16 14:30', '<p>体制表を作成しました。確認をお願いします。</p>'),
  gmsg(ms('2026-11-16 14:00'), PM, '2026-11-16 14:00', '<p>キックオフです。スケジュールはマスタ WBS で管理します。</p>'),
  gmsg(ms('2026-11-13 18:00'), PM, '2026-11-13 18:00', '<p>来週月曜にキックオフを設定しました。</p>'),
  gmsg(ms('2026-11-13 17:00'), PL, '2026-11-13 17:00', '<p>メンバーのアサインが確定しました</p>'),
  gmsg(ms('2026-11-12 11:00'), PM, '2026-11-12 11:00', '<p>体制案を 11/13 までにまとめてください。</p>'),
  gmsg(ms('2026-11-12 10:30'), PL, '2026-11-12 10:30', '<p>了解しました</p>'),
  gmsg(ms('2026-11-12 10:00'), PM, '2026-11-12 10:00', '<p>新しい案件の準備を始めます。</p>'),
  gmsg(ms('2026-11-12 09:59'), null, '2026-11-12 09:59', '', { system: { '@odata.type': '#microsoft.graph.chatRenamedEventMessageDetail', chatDisplayName: '週次進捗会議' } }),
];
const gmeta = (extra) => ({
  source: 'graph', conversationKey: GC, conversationName: '週次進捗会議', conversationType: 'meeting', view: 'main',
  url: null, extractorVersion: 'graph-fetch/1', collapsed: [], chatType: 'meeting', ...extra,
});
const fullMax = gfull.map((m) => m.lastModifiedDateTime).sort().at(-1);
save('raw_sample_graph_full.json', {
  schema: 'teams-raw/1', fileId: 'raw-20261212-1600-gggggg',
  meta: gmeta({ extractedAt: '2026-12-12T16:00:00+09:00', reachedTop: true, stopReason: 'top', messageCount: gfull.length, mode: 'full', since: null }),
  messages: gfull,
});
// 差分：新しい 3 件、編集された 1 件（11/30 の議題）、取り消された 1 件（11/28）の新しい版
const gdelta = [
  gmsg(ms('2026-12-03 10:00'), PM, '2026-12-03 10:00', '<p>判定会議の資料、12/4 までに最終版をお願いします。</p>'),
  gmsg(ms('2026-12-02 09:10'), PL, '2026-12-02 09:10', '<p>承知しました</p>'),
  gmsg(ms('2026-11-28 10:00'), M2, '2026-11-28 10:00', '', { deleted: '2026-12-02 09:05', modified: '2026-12-02 09:05' }),
  gmsg(ms('2026-12-02 09:00'), PM, '2026-12-02 09:00', '<p>不具合の修正状況を確認させてください。</p>'),
  gmsg(ms('2026-11-30 18:00'), PM, '2026-11-30 18:00', '<p>明日の定例の議題を送ります。</p><ul><li>進捗</li><li>課題</li><li>リリース判定の準備</li></ul>', { edited: '2026-12-02 08:00', modified: '2026-12-02 08:00' }),
].sort((a, b) => b.lastModifiedDateTime.localeCompare(a.lastModifiedDateTime));
save('raw_sample_graph_delta.json', {
  schema: 'teams-raw/1', fileId: 'raw-20261212-1700-hhhhhh',
  meta: gmeta({ extractedAt: '2026-12-12T17:00:00+09:00', reachedTop: false, stopReason: 'delta', messageCount: gdelta.length, mode: 'delta', since: fullMax }),
  messages: gdelta,
});

// 7. 設定
save('settings_sample.json', {
  schema: 'teams-settings/1',
  aliases: { [PM_GUEST]: PM },
  people: { [PM]: 'PM', [PL]: 'PL', [M1]: 'other', [M2]: 'other' },
  conversations: { [CH]: { name: '開発チャネル' } },
});

console.log('messages:', seq);
