// extractor/ のスクリプトを index.html の BOOKMARKLETS に埋め込む（依存ゼロ）。node build.mjs
import { readFileSync, writeFileSync, existsSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = dirname(fileURLToPath(import.meta.url));
const htmlPath = join(root, 'index.html');
const sources = { extractor: 'extractor/extractor.js', probe: 'extractor/dom-probe.js' };

const bm = {};
for (const [key, rel] of Object.entries(sources)) {
  const p = join(root, rel);
  if (!existsSync(p)) { console.log(`skip ${rel}（まだ無い）`); continue; }
  bm[key] = readFileSync(p, 'utf8');
  console.log(`embed ${rel} (${bm[key].length} 文字)`);
}

const html = readFileSync(htmlPath, 'utf8');
const re = /\/\*BM-START\*\/[\s\S]*?\/\*BM-END\*\//;
if (!re.test(html)) throw new Error('index.html に /*BM-START*/ … /*BM-END*/ が無い');
// </script> が埋め込み先の script を閉じないようにする
const json = JSON.stringify(bm).replace(/<\/(script)/gi, '<\\/$1');
writeFileSync(htmlPath, html.replace(re, () => `/*BM-START*/${json}/*BM-END*/`), 'utf8');
console.log('index.html を更新した');
