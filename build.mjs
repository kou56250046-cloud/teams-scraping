// extractor/ のスクリプトを index.html の BOOKMARKLETS に、fetcher/ の取得サーバーを SERVER_FILES に埋め込む（依存ゼロ）。
//   node build.mjs           index.html を更新する
//   node build.mjs --check   index.html を書き換えず、埋め込みが古ければ exit 1（fetcher/tests/server_mock.ps1 から呼ぶ）
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(fileURLToPath(import.meta.url));
const htmlPath = join(root, 'index.html');
const check = process.argv.includes('--check');
const log = (s) => { if (!check) console.log(s); };
const sources = { extractor: 'extractor/extractor.js', probe: 'extractor/dom-probe.js' };
// 取得サーバー：ダウンロードしたときのファイル名 → リポジトリの場所。BOM・CRLF をそのまま運ぶため base64 で持つ
const serverFiles = { 'server.ps1': 'fetcher/server.ps1', 'Teamsナレッジを開く.bat': 'fetcher/Teamsナレッジを開く.bat' };

const bm = {};
for (const [key, rel] of Object.entries(sources)) {
  const p = join(root, rel);
  if (!existsSync(p)) { log(`skip ${rel}（まだ無い）`); continue; }
  bm[key] = readFileSync(p, 'utf8');
  log(`embed ${rel} (${bm[key].length} 文字)`);
}
const srv = {};
for (const [name, rel] of Object.entries(serverFiles)) {
  const p = join(root, rel);
  if (!existsSync(p)) throw new Error(`${rel} が無い`);
  srv[name] = readFileSync(p).toString('base64');
  log(`embed ${rel} (${readFileSync(p).length} バイト)`);
}

const html = readFileSync(htmlPath, 'utf8');
const blocks = [
  { label: 'BOOKMARKLETS', re: /\/\*BM-START\*\/[\s\S]*?\/\*BM-END\*\//, start: '/*BM-START*/', end: '/*BM-END*/',
    // </script> が埋め込み先の script を閉じないようにする
    json: JSON.stringify(bm).replace(/<\/(script)/gi, '<\\/$1') },
  { label: 'SERVER_FILES', re: /\/\*SRV-START\*\/[\s\S]*?\/\*SRV-END\*\//, start: '/*SRV-START*/', end: '/*SRV-END*/',
    json: JSON.stringify(srv, null, 0) },   // base64 には < が出ないので </script> にならない
];
let out = html;
const stale = [];
for (const b of blocks) {
  const m = b.re.exec(out);
  if (!m) throw new Error(`index.html に ${b.start} … ${b.end} が無い`);
  const next = `${b.start}${b.json}${b.end}`;
  if (m[0] !== next) stale.push(b.label);
  out = out.replace(b.re, () => next);
}
if (check) {
  if (stale.length) {
    // どのファイルが古いかを出す
    const cur = /\/\*SRV-START\*\/([\s\S]*?)\/\*SRV-END\*\//.exec(html)[1];
    let old = {};
    try { old = JSON.parse(cur); } catch { /* 空や壊れた埋め込み */ }
    const names = Object.keys(srv).filter((n) => old[n] !== srv[n]);
    console.error(`埋め込みが古い: ${stale.join('・')}${names.length ? `（${names.join('・')}）` : ''}。node build.mjs を実行してください`);
    process.exit(1);
  }
  console.log('埋め込みは最新');
} else {
  writeFileSync(htmlPath, out, 'utf8');
  log('index.html を更新した');
}
