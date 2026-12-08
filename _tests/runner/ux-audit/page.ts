// Builds the self-contained review page: the ranked list from the findings file, linked to
// screenshots grouped by screen (images embedded).   npx tsx ux-audit/page.ts
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = resolve(fileURLToPath(import.meta.url), '../../../..');
const DIR = `${root}/_tests/reports/ux_audit_B1`;
const md = readFileSync(`${root}/_Context/UX_AUDIT_B1_FINDINGS_2026-12.md`, 'utf8');
const manifest: { file: string; id: string; screen: string; state: string; theme: string; width: number }[] =
  JSON.parse(readFileSync(`${DIR}/manifest.json`, 'utf8'));

const esc = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const inline = (s: string) => esc(s).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>').replace(/`(.+?)`/g, '<code>$1</code>');

// Screens in the page: the manifest's, plus the real training run.
const shots = new Map<string, { id: string; screen: string; file: string; label: string }>();
const add = (id: string, screen: string, file: string, label: string) => shots.set(file, { id, screen, file, label });
for (const m of manifest) if (!m.id.endsWith('--stuck')) add(m.id, m.screen, m.file, `${m.state} · ${m.theme} ${m.width}`);
for (const id of ['real-train--waiting-70s', 'real-train--result', 'real-resolve--dashboard', 'real-resolve--drawer', 'real-resolve--result']) {
  if (existsSync(`${DIR}/${id}--dark-1280.jpg`)) add(id, 'Real training run', `${id}--dark-1280.jpg`, `${id.split('--')[1]} · dark 1280`);
}
const ids = new Set([...shots.values()].map((s) => s.id));
const link = (cell: string) => cell.split(',').map((c) => {
  const id = c.trim().split(' ')[0];
  const real = ids.has(id) ? id : [...ids].find((i) => i.startsWith(`${id}--`));
  return real ? `<a href="#${real}">${esc(c.trim())}</a>` : esc(c.trim());
}).join(', ');

let html = '';
let table: string[][] = [];
const flush = () => {
  if (!table.length) return;
  const [head, , ...body] = table;
  const shotCol = head.indexOf('screenshots');
  html += `<div class="t"><table><tr>${head.map((h) => `<th>${inline(h)}</th>`).join('')}</tr>${body.map((r) =>
    `<tr class="${r[0].slice(0, 2)}">${r.map((c, i) => `<td>${i === shotCol ? link(c) : inline(c)}</td>`).join('')}</tr>`).join('')}</table></div>`;
  table = [];
};
for (const line of md.split('\n')) {
  if (line.startsWith('|')) { table.push(line.slice(1, -1).split('|').map((c) => c.trim())); continue; }
  flush();
  if (line.startsWith('## ')) html += `<h2>${inline(line.slice(3))}</h2>`;
  else if (line.startsWith('# ')) html += `<h1>${inline(line.slice(2))}</h1>`;
  else if (line.startsWith('- ')) html += `<li>${inline(line.slice(2))}</li>`;
  else if (line) html += `<p>${inline(line)}</p>`;
}
flush();

const screens = [...new Set([...shots.values()].map((s) => s.screen))];
const seen = new Set<string>();
html += `<h2>Screenshots by screen</h2>${screens.map((screen) => `<details><summary>${esc(screen)}</summary><div class="g">${
  [...shots.values()].filter((s) => s.screen === screen).map((s) => {
    const anchor = seen.has(s.id) ? '' : ` id="${s.id}"`;
    seen.add(s.id);
    return `<figure${anchor}><img loading="lazy" src="data:image/jpeg;base64,${readFileSync(`${DIR}/${s.file}`).toString('base64')}"><figcaption>${esc(s.label)}</figcaption></figure>`;
  }).join('')}</div></details>`).join('')}`;

writeFileSync(`${DIR}/index.html`, `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>UX audit B1</title><style>
body{font:14px/1.5 system-ui,sans-serif;margin:16px;background:#160c24;color:#f4eff8}a{color:#ba96f6}
.t{overflow-x:auto}table{border-collapse:collapse;min-width:760px;width:100%}td,th{border:1px solid #4a3a66;padding:6px;vertical-align:top;text-align:left}
tr.P0 td:first-child{background:#db6d63;color:#160c24;font-weight:700}tr.P1 td:first-child{background:#f4b64c;color:#160c24;font-weight:700}
summary{cursor:pointer;padding:10px 0;font-weight:700}.g{display:flex;flex-wrap:wrap;gap:12px;align-items:flex-start}
figure{margin:0;max-width:min(420px,100%)}img{max-width:100%;max-height:560px;display:block;border:1px solid #4a3a66}figure:target img{outline:4px solid #f4b64c}
</style>${html}<script>
const open=()=>{const e=document.getElementById(location.hash.slice(1));if(e){e.closest('details').open=true;e.scrollIntoView({block:'center'})}};
addEventListener('hashchange',open);open();</script>`);
console.log(`index.html: ${shots.size} screenshots, ${(readFileSync(`${DIR}/index.html`).length / 1e6).toFixed(1)} MB`);
