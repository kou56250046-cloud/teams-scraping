// Teams Web の DOM の「構造だけ」を調べるスニペット。
// 使い方: Teams Web で会話を開き、DevTools のコンソールに全文を貼って Enter（または index.html のブックマークレットを実行）。
// 出力の約束:
//   - 本文・名前などの文字（テキストノード）は «文字N» に置き換える
//   - 属性の値は形だけにする（数字→9、英小文字→a、英大文字→A、日本語などその他の文字→*。同じ文字の連続は a{5} のように縮める）
//     ただし tag 名・role・data-tid・class 名は開発用の識別子なので残す（数字だけは形にする）
//   - URL も形だけにする
// 結果は画面右下の枠に出る。中身を目で確かめてから「コピー」を押し、Claude に渡す。
(() => {
  'use strict';
  const MAX_DEPTH = 14;
  const MAX_CHILDREN = 12;

  // 値の形: 文字の種類だけを残す
  function shape(v) {
    const s = String(v).replace(/[0-9]/g, '9').replace(/[a-z]/g, 'a').replace(/[A-Z]/g, 'A')
      .replace(/[^\x20-\x7e]/g, '*');
    return s.replace(/(.)\1{2,}/g, (m, c) => `${c}{${m.length}}`);
  }
  // 識別子（data-tid・class）: 数字だけを形にする
  // ユーザーIDやGUIDらしいもの（コロンや16進の長い並びを含む）は、識別子でも形だけにする
  const ident = (v) => (/[:@]|[0-9a-f]{8}-[0-9a-f]{4}/i.test(String(v)) ? shape(v) : String(v).replace(/\d+/g, (m) => `9{${m.length}}`));
  const KEEP_AS_IDENT = new Set(['role', 'data-tid', 'data-testid', 'type', 'aria-level', 'aria-expanded', 'aria-setsize', 'aria-posinset', 'aria-selected', 'contenteditable', 'tabindex', 'dir']);

  function attrs(el) {
    const out = [];
    for (const a of el.attributes) {
      if (a.name === 'style' || a.name === 'src' || a.name === 'href' || a.name === 'srcset') continue;
      if (a.name === 'class') {
        const cls = a.value.split(/\s+/).filter(Boolean).slice(0, 4).map(ident).join(' ');
        if (cls) out.push(`class="${cls}"`);
        continue;
      }
      if (KEEP_AS_IDENT.has(a.name)) { out.push(`${a.name}="${ident(a.value)}"`); continue; }
      if (/^aria-label$|^title$|^alt$|^placeholder$/.test(a.name)) { out.push(`${a.name}=«文字${a.value.length}»`); continue; }
      out.push(`${a.name}="${shape(a.value)}"`);
    }
    return out.join(' ');
  }
  function sig(el) {
    const tid = el.getAttribute('data-tid');
    const role = el.getAttribute('role');
    return `${el.tagName.toLowerCase()}${tid ? `[data-tid="${ident(tid)}"]` : ''}${role ? `[role="${role}"]` : ''}`;
  }
  function tree(el, depth, lines) {
    const pad = '  '.repeat(depth);
    if (depth > MAX_DEPTH) { lines.push(`${pad}…（深すぎるので省略）`); return; }
    lines.push(`${pad}<${el.tagName.toLowerCase()} ${attrs(el)}>`);
    let n = 0;
    for (const c of el.childNodes) {
      if (c.nodeType === 3) {
        const t = c.textContent.trim();
        if (t) lines.push(`${pad}  «文字${t.length}»`);
      } else if (c.nodeType === 1) {
        if (++n > MAX_CHILDREN) { lines.push(`${pad}  …（子要素 ${el.children.length} 個のうち ${MAX_CHILDREN} 個まで）`); break; }
        if (c.tagName === 'SVG' || c.tagName === 'svg') { lines.push(`${pad}  <svg>`); continue; }
        tree(c, depth + 1, lines);
      }
    }
  }
  const chain = (el, stop) => {
    const out = [];
    for (let p = el; p && p !== stop && out.length < 25; p = p.parentElement) out.push(sig(p));
    return out.reverse().join(' > ');
  };
  // 同じ形の兄弟が3つ以上ある祖先（＝メッセージ1件の単位らしいもの）
  function repeatedAncestor(el) {
    for (let p = el; p && p.parentElement; p = p.parentElement) {
      const same = [...p.parentElement.children].filter((s) => sig(s) === sig(p));
      if (same.length >= 3 && p.parentElement.children.length >= 3) return p;
    }
    return null;
  }

  const docs = [document];
  for (const f of document.querySelectorAll('iframe')) {
    try { if (f.contentDocument) docs.push(f.contentDocument); } catch { /* 別オリジン */ }
  }

  const report = [];
  const add = (s) => report.push(s);
  add('# Teams DOM probe（文字は伏せてある）');
  add(`url形: ${shape(location.host)}${shape(location.pathname)}${shape(location.search)}${shape(location.hash)}`);
  add(`iframe: ${document.querySelectorAll('iframe').length} 個（中を読めたもの ${docs.length - 1} 個）`);
  add(`userAgent: ${/Chrome\/\d+/.exec(navigator.userAgent)?.[0] || '不明'}`);

  docs.forEach((doc, di) => {
    add(`\n## 文書 ${di}${di ? '（iframe）' : '（トップ）'}`);
    // data-tid の集計
    const tids = new Map();
    for (const el of doc.querySelectorAll('[data-tid]')) {
      const k = ident(el.getAttribute('data-tid'));
      tids.set(k, (tids.get(k) || 0) + 1);
    }
    const tidList = [...tids].filter(([k]) => /message|chat|reply|replies|post|thread|author|time|body|content|list|scroll/i.test(k))
      .sort((a, b) => b[1] - a[1]).slice(0, 60);
    add(`data-tid（関係しそうなもの ${tidList.length} 種）:`);
    for (const [k, n] of tidList) add(`  ${k} × ${n}`);

    // time 要素
    const times = [...doc.querySelectorAll('time')];
    add(`\n<time> 要素: ${times.length} 個`);
    for (const t of times.slice(0, 3)) add(`  datetime形="${shape(t.getAttribute('datetime') || '')}"  経路: ${chain(t, doc.body)}`);

    // スクロール領域
    const scrollers = [...doc.querySelectorAll('*')].filter((el) => {
      const s = getComputedStyle(el);
      return /(auto|scroll)/.test(s.overflowY) && el.scrollHeight > el.clientHeight + 50 && el.clientHeight > 150;
    }).sort((a, b) => b.clientHeight * b.clientWidth - a.clientHeight * a.clientWidth).slice(0, 5);
    add(`\nスクロール領域（大きい順に最大5つ）:`);
    for (const s of scrollers) add(`  ${chain(s, doc.body)}  [表示 ${s.clientHeight}px / 全体 ${s.scrollHeight}px / scrollTop ${Math.round(s.scrollTop)}]`);

    // メッセージ単位らしい要素
    const seed = times[0] || doc.querySelector('[data-tid*="message" i]');
    const unit = seed && repeatedAncestor(seed);
    if (unit) {
      const siblings = [...unit.parentElement.children];
      add(`\nメッセージ単位の候補: ${sig(unit)}（兄弟 ${siblings.length} 個）`);
      add(`  経路: ${chain(unit, doc.body)}`);
      const picks = [siblings[0], siblings[Math.floor(siblings.length / 2)], siblings[siblings.length - 1]].filter((v, i, a) => v && a.indexOf(v) === i);
      picks.forEach((p, i) => {
        add(`\n### 候補の中身 ${i + 1}（兄弟の ${siblings.indexOf(p) + 1} 番目）`);
        const lines = [];
        tree(p, 0, lines);
        add(lines.join('\n'));
      });
    } else {
      add('\nメッセージ単位の候補: 見つからない（会話を開いた状態で実行しているか確認）');
    }

    // 返信の折りたたみ（文字は数字以外を出さない）
    const replyBtns = [...doc.querySelectorAll('button, [role="button"], a')]
      .filter((el) => /^\s*\d+\s*件の返信|返信を表示|^\s*\d+\s*repl/i.test(el.innerText || ''));
    add(`\n「N件の返信」らしいボタン: ${replyBtns.length} 個`);
    for (const b of replyBtns.slice(0, 3)) {
      const label = (b.innerText || '').trim().replace(/\d+/g, 'N').replace(/[^\sN件の返信を表示]/g, '*');
      add(`  文言形「${label}」  経路: ${chain(b, doc.body)}`);
    }
  });

  add('\n# 確認: 上に人名・本文・会話名が出ていないことを目で確かめてから渡してください。');
  const text = report.join('\n');

  // 結果を枠に出す（会話の文字は含まない）
  const old = document.getElementById('__teams_probe');
  if (old) old.remove();
  const box = document.createElement('div');
  box.id = '__teams_probe';
  box.style.cssText = 'position:fixed;right:12px;bottom:12px;width:560px;height:60vh;z-index:2147483647;background:#fff;color:#111;border:2px solid #444;border-radius:8px;display:flex;flex-direction:column;font:12px/1.4 monospace;box-shadow:0 4px 20px rgba(0,0,0,.3)';
  const ta = document.createElement('textarea');
  ta.value = text;
  ta.readOnly = true;
  ta.style.cssText = 'flex:1;margin:8px;font:12px/1.4 monospace;white-space:pre';
  const bar = document.createElement('div');
  bar.style.cssText = 'display:flex;gap:8px;padding:0 8px 8px';
  const mk = (label, fn) => { const b = document.createElement('button'); b.textContent = label; b.style.cssText = 'padding:4px 12px'; b.onclick = fn; bar.appendChild(b); return b; };
  const copyBtn = mk('コピー', async () => {
    try { await navigator.clipboard.writeText(text); } catch { ta.select(); document.execCommand('copy'); }
    copyBtn.textContent = 'コピーしました';
  });
  mk('閉じる', () => box.remove());
  box.append(ta, bar);
  document.body.appendChild(box);
  console.log(text);
})();
