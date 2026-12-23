// server.ps1 -Mock が返すダミーの Graph 応答を作る（架空の名前と本文だけ）。node fetcher/mock/gen-mock.mjs
// チャット 4 件：topic の無い 1 対 1（3 ページ）／topic の無い 5 人のグループ（2 ページ目で 429 を 1 回）／
// 会議チャット（差分で編集 1 件・新規 2 件）／必ず 500 で失敗するグループ。差分のファイルが無いチャットは 0 件を返す
import { writeFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const dir = dirname(fileURLToPath(import.meta.url));
const save = (name, obj) => writeFileSync(join(dir, name), JSON.stringify(obj, null, 1) + '\n', 'utf8');
const TENANT = '00000000-0000-0000-0000-0000000000aa';
const ME = { id: 'u-me', name: '自分 モック' };
const P = {
  pm: { id: 'u-m01', name: '青木 PM' }, a: { id: 'u-m02', name: '井上 開発' }, b: { id: 'u-m03', name: '上田 テスト' },
  c: { id: 'u-m04', name: '江口 設計' }, d: { id: 'u-m05', name: '大野 運用' },
};
const chatId = (alias, kind = 'thread.v2') => `19:mock-${alias}@${kind}`;
const member = (p) => ({ '@odata.type': '#microsoft.graph.aadUserConversationMember', id: `m-${p.id}`, roles: [], displayName: p.name, userId: p.id, email: null, tenantId: TENANT });
const user = (p) => ({ '@odata.type': '#microsoft.graph.teamworkUserIdentity', id: p.id, displayName: p.name, userIdentityType: 'aadUser', tenantId: TENANT });

// ミリ秒の id。base からの分で時刻を決める
const BASE = Date.parse('2026-11-02T00:00:00.000Z');
function msg(alias, minute, who, html, extra = {}) {
  const created = new Date(BASE + minute * 60000).toISOString();
  return {
    id: String(BASE + minute * 60000), replyToId: null, etag: String(BASE + minute * 60000), messageType: 'message',
    createdDateTime: created, lastModifiedDateTime: extra.modified || created, lastEditedDateTime: extra.edited || null, deletedDateTime: null,
    subject: null, summary: null, chatId: chatId(alias, alias === 'oneonone' ? 'unq.gbl.spaces' : 'thread.v2'), importance: 'normal', locale: 'ja-jp', webUrl: null,
    channelIdentity: null, policyViolation: null, eventDetail: null,
    from: { application: null, device: null, user: user(who) },
    body: { contentType: 'html', content: html }, attachments: [], mentions: [], reactions: [],
  };
}
// Graph と同じく新しい順に並べ、50 件ずつのページにする。次のページは mock:<alias>:p<n>
function pages(alias, list) {
  const sorted = [...list].sort((x, y) => y.createdDateTime.localeCompare(x.createdDateTime));
  for (let i = 0, n = 1; i < sorted.length; i += 50, n++) {
    const page = { value: sorted.slice(i, i + 50) };
    if (i + 50 < sorted.length) page['@odata.nextLink'] = `mock:${alias}:p${n + 1}`;
    save(`messages-${alias}-p${n}.json`, page);
  }
}

// 1. topic の無い 1 対 1（120 件・3 ページ）
const one = [];
for (let i = 0; i < 120; i++) one.push(msg('oneonone', i * 90, i % 2 ? ME : P.pm, `<p>1対1のダミー発言 ${i + 1}。${i % 10 === 0 ? '進捗いかがでしょう？' : '了解です'}</p>`));
pages('oneonone', one);

// 2. topic の無い 5 人のグループ（自分＋4 人。60 件・2 ページ）
const grp = [];
const g4 = [P.pm, P.a, P.b, P.c];
for (let i = 0; i < 60; i++) grp.push(msg('group5', 1000 + i * 60, g4[i % 4], `<p>グループのダミー発言 ${i + 1}</p>`));
pages('group5', grp);

// 3. 会議チャット（10 件）と、その差分（編集 1 件・新規 2 件）
const mt = [];
for (let i = 0; i < 10; i++) mt.push(msg('meeting', 5000 + i * 30, i % 2 ? P.a : P.pm, `<p>会議のダミー発言 ${i + 1}。${i === 0 ? '議題は 12/5 までにお願いします。' : ''}</p>`));
pages('meeting', mt);
const edited = msg('meeting', 5000, P.pm, '<p>会議のダミー発言 1。議題は 12/6 までにお願いします（変更）。</p>', { edited: '2026-12-10T00:00:00.000Z', modified: '2026-12-10T00:00:00.000Z' });
save('messages-meeting-delta.json', { value: [
  msg('meeting', 54000, P.pm, '<p>差分の新しい発言 2</p>'),
  msg('meeting', 53000, P.a, '<p>差分の新しい発言 1</p>'),
  edited,
].sort((x, y) => y.lastModifiedDateTime.localeCompare(x.lastModifiedDateTime)) });

// 4. 一覧と自分
const chat = (alias, chatType, topic, people, updatedMin, kind) => ({
  id: chatId(alias, kind), topic, createdDateTime: new Date(BASE).toISOString(), lastUpdatedDateTime: new Date(BASE + updatedMin * 60000).toISOString(),
  chatType, webUrl: null, tenantId: TENANT, members: [ME, ...people].map(member),
});
save('chats.json', { value: [
  chat('oneonone', 'oneOnOne', null, [P.pm], 120 * 90, 'unq.gbl.spaces'),
  chat('group5', 'group', null, g4, 5000),
  chat('meeting', 'meeting', '週次進捗会議（モック）', [P.pm, P.a], 6000),
  chat('fail', 'group', 'いつも失敗するグループ', [P.pm, P.d], 100),
] });
save('me.json', { id: ME.id, displayName: ME.name });
console.log('mock を作りました');
