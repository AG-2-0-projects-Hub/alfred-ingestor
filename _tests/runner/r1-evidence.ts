// R1 evidence, not a scenario: the screenshots for the report and text contrast measured from the
// REAL pixels of the built app. Rows are invented in the browser (the same set r1.ts uses).
//   STAGING_FRONTEND_URL=http://localhost:3000 SHOTS_DIR=/tmp/r1/shots npx tsx r1-evidence.ts
import { chromium, type Page } from 'playwright';
import { mkdir, writeFile } from 'node:fs/promises';
import { fakeDashboard, type FakeData } from './lib/fake-dashboard.ts';
import { hydratePage, loginAs, semantics, VP } from './lib/playwright-helpers.ts';
import { qaLocale } from './scenarios/i1.ts';
import { busy } from './scenarios/r1.ts';

const DIR = process.env.SHOTS_DIR ?? '/tmp/r1/shots';
const SCALE = 2;
type Rect = { label: string; x: number; y: number; w: number; h: number };

// Background = the median pixel of the box, text = the pixels furthest from it (as in r0-contrast.ts).
const measureIn = (page: Page, png: Buffer, rects: Rect[]) =>
  page.evaluate(`(async (b64, rects) => {
    const img = new Image(); img.src = 'data:image/png;base64,' + b64; await img.decode();
    const c = document.createElement('canvas'); c.width = img.width; c.height = img.height;
    const g = c.getContext('2d', { willReadFrequently: true }); g.drawImage(img, 0, 0);
    const lin = (v) => { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
    return rects.map((r) => {
      const d = g.getImageData(r.x, r.y, r.w, r.h).data;
      const L = [];
      for (let i = 0; i < d.length; i += 4) L.push(0.2126 * lin(d[i]) + 0.7152 * lin(d[i + 1]) + 0.0722 * lin(d[i + 2]));
      const bg = [...L].sort((a, b) => a - b)[Math.floor(L.length / 2)];
      const far = L.map((l) => [Math.abs(l - bg), l]).sort((a, b) => b[0] - a[0]);
      const k = Math.max(3, Math.floor(far.length * 0.02));
      const text = far.slice(0, k).reduce((s, p) => s + p[1], 0) / k;
      return { label: r.label, ratio: Math.round(((Math.max(bg, text) + 0.05) / (Math.min(bg, text) + 0.05)) * 10) / 10 };
    });
  })(${JSON.stringify(png.toString('base64'))}, ${JSON.stringify(rects)})`) as Promise<{ label: string; ratio: number }[]>;

// What is measured: label, the text (or button name), and which wash it sits on.
const TEXTS: [string, RegExp][] = [
  ['page: summary', /^1 urgent · /],
  ['page: value line', /^This month Sebastian/],
  ['red row: guest · home', /^Ana · Casita Costa$/],
  ['red row: message', /^There is smoke in the kitchen$/],
  ['amber row: guest · home', /^Luis · Casita Costa$/],
  ['amber row: message', /^Photo$/],
  ['red card: name', /^Casita Costa$/],
  ['red card: line', /^Ana wrote: There is smoke/],
  ['green card: name', /^Loft Centro$/],
  ['green card: line', /^Guest: Marta/],
  ['amber-state card: line', /^Some details don't match$/],
  ['tag: Urgent', /^Urgent$/],
  ['tag: Autopilot', /^Autopilot$/],
  ['tag: Check the link', /^Check the link$/],
  ['neutral card: line', /^No guests right now$/],
];
const BUTTONS: [string, string][] = [
  ['red row: View', 'View the chat with Ana'],
  ['amber row: Reply', 'Reply to Luis'],
  ['green card: Open', 'Open Loft Centro'],
  ['red card: Open', 'Open Casita Costa'],
  ['card: Review (conflict)', 'Review: Villa Los Arcos'],
  ['card: Retry', 'Retry: Cabaña Sur'],
  ['card: Guest link', 'Guest link'],
];

await mkdir(DIR, { recursive: true });
const db = await qaLocale();
await db.set('en');
const browser = await chromium.launch({ headless: true, channel: 'chromium' });
const first = await browser.newContext({ viewport: VP });
const p0 = await first.newPage();
await hydratePage(p0);
await loginAs(p0);
const session = await first.storageState();
await first.close();

const low: string[] = [];
if (!process.env.FLOATS_ONLY) for (const theme of ['dark', 'light'] as const) {
  for (const [kind, viewport] of [['phone', { width: 390, height: 844 }], ['desk', { width: 1280, height: 900 }]] as const) {
    const ctx = await browser.newContext({ viewport, deviceScaleFactor: SCALE, storageState: session, hasTouch: viewport.width < 600 });
    await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');` });
    await fakeDashboard(ctx, busy());
    const page = await ctx.newPage();
    await hydratePage(page);
    await semantics(page);
    await page.waitForTimeout(2_000);
    // The two looks asked for: phone light, desktop dark. Contrast is read in all four.
    const shoot = (kind === 'phone' && theme === 'light') || (kind === 'desk' && theme === 'dark');
    const tag = `${kind}-${theme}`;
    if (shoot) await page.screenshot({ path: `${DIR}/home-${tag}.png` });

    // A tall window so every row and card is on screen for the reading (and the full-page picture).
    await page.setViewportSize({ width: viewport.width, height: kind === 'phone' ? 3800 : 1600 });
    await page.waitForTimeout(1_500);
    await semantics(page);
    const rects: Rect[] = [];
    const add = (label: string, b: { x: number; y: number; width: number; height: number } | null, inset = 0) => {
      if (!b) return console.log(`     ----  ${tag} ${label}: not found`);
      rects.push({ label, x: Math.round((b.x + inset) * SCALE), y: Math.round((b.y + inset) * SCALE), w: Math.round((b.width - inset * 2) * SCALE), h: Math.round((b.height - inset * 2) * SCALE) });
    };
    for (const [label, re] of TEXTS) {
      const loc = page.getByText(re);
      let best: { x: number; y: number; width: number; height: number } | null = null;
      for (let i = 0; i < (await loc.count()); i++) {
        const b = await loc.nth(i).boundingBox();
        if (b && b.width > 0 && (!best || b.width * b.height < best.width * best.height)) best = b;
      }
      add(label, best);
    }
    for (const [label, name] of BUTTONS) add(label, await page.getByRole('button', { name, exact: true }).first().boundingBox().catch(() => null), 6);
    const png = await page.screenshot();
    if (shoot) await writeFile(`${DIR}/home-full-${tag}.png`, png);
    console.log(`== ${tag}`);
    for (const m of await measureIn(page, png, rects)) {
      console.log(`${m.ratio >= 4.5 ? 'ok  ' : 'LOW '} ${m.ratio.toString().padStart(5)}  ${m.label}`);
      if (m.ratio < 4.5) low.push(`${tag} ${m.label} ${m.ratio}`);
    }

    await ctx.close();
  }
}
// ── What floats over the content: bell panel, Reply / New link sheet, "no ready home" pill ──
// Measured with the worst photo on every home: near-white in dark, near-black purple in light.
// A node can hold a title and a weaker second line, so each box is split into its pieces (lines,
// then words apart by 6 px) and the weakest piece is the reading. Holes are the child nodes,
// read on their own.
type Box = Rect & { holes?: { x: number; y: number; w: number; h: number }[] };
const linesIn = (page: Page, png: Buffer, rects: Box[]) =>
  page.evaluate(`(async (b64, rects, S) => {
    const img = new Image(); img.src = 'data:image/png;base64,' + b64; await img.decode();
    const c = document.createElement('canvas'); c.width = img.width; c.height = img.height;
    const g = c.getContext('2d', { willReadFrequently: true }); g.drawImage(img, 0, 0);
    const lin = (v) => { v /= 255; return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); };
    const ratio = (a, b) => (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
    const median = (L) => [...L].sort((a, b) => a - b)[Math.floor(L.length / 2)];
    return rects.map((r) => {
      const d = g.getImageData(r.x, r.y, r.w, r.h).data;
      const L = [];
      for (let i = 0; i < d.length; i += 4) L.push(0.2126 * lin(d[i]) + 0.7152 * lin(d[i + 1]) + 0.0722 * lin(d[i + 2]));
      const bg = median(L);
      for (const h of r.holes || []) for (let y = Math.max(0, h.y - r.y); y < Math.min(r.h, h.y + h.h - r.y); y++) for (let x = Math.max(0, h.x - r.x); x < Math.min(r.w, h.x + h.w - r.x); x++) L[y * r.w + x] = bg;
      const ink = (x, y) => ratio(L[y * r.w + x], bg) > 1.35;
      const runs = (n, has, gap) => {
        const out = []; let from = -1, last = -1;
        for (let i = 0; i < n; i++) if (has(i)) { if (from >= 0 && i - last > gap) { out.push([from, last + 1]); from = i; } if (from < 0) from = i; last = i; }
        if (from >= 0) out.push([from, last + 1]);
        return out;
      };
      const read = [];
      for (const [y0, y1] of runs(r.h, (y) => { for (let x = 0; x < r.w; x++) if (ink(x, y)) return true; return false; }, 1)) {
        if (y1 - y0 < 4 * S) continue; // rules and edges
        for (const [x0, x1] of runs(r.w, (x) => { for (let y = y0; y < y1; y++) if (ink(x, y)) return true; return false; }, 6 * S)) {
          if (x1 - x0 < 6 * S) continue; // dots and edges
          if (y1 - y0 < 8 * S && x1 - x0 > 40 * (y1 - y0)) continue; // a card's edge, not words
          const cut = (dx, dy) => { const out = []; for (let y = y0 + dy; y < y1 - dy; y++) for (let x = x0 + dx; x < x1 - dx; x++) out.push(L[y * r.w + x]); return out; };
          let P = cut(0, 0);
          // A filled chip (its own middle is not the node's colour): read inside it, or the
          // corners of the pill would be taken for its text.
          if (ratio(median(P), bg) > 1.35 && x1 - x0 > y1 - y0) P = cut(Math.floor((y1 - y0) / 2), 2 * S);
          const own = median(P);
          const far = P.map((l) => [Math.abs(l - own), l]).sort((a, z) => z[0] - a[0]);
          const k = Math.max(3, Math.floor(far.length * 0.02));
          read.push([ratio(own, far.slice(0, k).reduce((s, p) => s + p[1], 0) / k), [r.x + x0, r.y + y0, x1 - x0, y1 - y0]]);
        }
      }
      read.sort((a, z) => a[0] - z[0]);
      return { label: r.label, ratio: read.length ? Math.round(read[0][0] * 10) / 10 : 0, at: read.length ? read[0][1].join(',') : '' };
    });
  })(${JSON.stringify(png.toString('base64'))}, ${JSON.stringify(rects)}, ${SCALE})`) as Promise<{ label: string; ratio: number; at: string }[]>;

// Every node inside [root] that says something (its own label or text), if it is wholly on screen.
const REST = '(the panel, outside its nodes)';
const nodesIn = (root: import('playwright').Locator) =>
  root.evaluate((el, REST) => {
    const top = el.getBoundingClientRect();
    return [el, ...el.querySelectorAll('flt-semantics')]
      .map((n) => {
        const own = [...n.childNodes].filter((c) => !c.nodeName.startsWith('FLT-SEMANTICS')).map((c) => c.textContent).join(' ');
        // The panel itself is read with its nodes cut out: the title and whatever has no node.
        const label = (n === el ? REST : n.getAttribute('aria-label') || own).trim().replace(/\s+/g, ' ');
        return { label, button: n.getAttribute('role') === 'button', ...(n.getBoundingClientRect().toJSON() as { x: number; y: number; width: number; height: number }), holes: [...n.querySelectorAll('flt-semantics')].map((h) => h.getBoundingClientRect().toJSON() as { x: number; y: number; width: number; height: number }) };
      })
      .filter((n) => n.label && n.width > 8 && n.height > 8 && n.y >= top.y - 1 && n.y + n.height <= top.y + top.height + 1);
  }, REST);

const measureFloat = async (page: Page, tag: string, root: import('playwright').Locator, file: string) => {
  const nodes = await nodesIn(root);
  const px = (v: number) => Math.round(v * SCALE);
  const rects = nodes.map((n) => {
    // Inside the border of a button or a card.
    const i = n.button ? 6 : n.holes.length ? 4 : 0;
    return { label: n.label.slice(0, 60), x: px(n.x + i), y: px(n.y + i), w: px(n.width - i * 2), h: px(n.height - i * 2), holes: n.holes.map((h) => ({ x: px(h.x), y: px(h.y), w: px(h.width), h: px(h.height) })) };
  }).filter((r) => r.w > 4 && r.h > 4 && r.x >= 0 && r.y >= 0);
  const png = await page.screenshot();
  await writeFile(`${DIR}/${file}.png`, png);
  console.log(`== ${tag} (${rects.length} texts)`);
  if (!rects.length) low.push(`${tag}: nothing measured`);
  for (const m of await linesIn(page, png, rects)) {
    if (m.label === REST && !m.ratio) continue; // nothing drawn outside the nodes
    console.log(`${m.ratio >= 4.5 ? 'ok  ' : 'LOW '} ${m.ratio.toString().padStart(5)}  ${m.label}${m.ratio >= 4.5 ? '' : ` @ ${m.at}`}`);
    if (m.ratio < 4.5) low.push(`${tag} ${m.label} ${m.ratio}`);
  }
};

const solidPng = async (colour: string) => {
  const ctx = await browser.newContext();
  const page = await ctx.newPage();
  const url = await page.evaluate((c) => {
    const el = document.createElement('canvas'); el.width = 64; el.height = 36;
    const g = el.getContext('2d')!; g.fillStyle = c; g.fillRect(0, 0, 64, 36);
    return el.toDataURL('image/png');
  }, colour);
  await ctx.close();
  return Buffer.from(url.split(',')[1], 'base64');
};

const quiet = (): FakeData => ({ properties: [{ id: 'p1', name: 'Casita Costa', status: 'Trained', master: true }], host: { nickname: 'Quinn QA', display_name: null }, stats: 'fail' });
// One ready home and two that are not, so every row of the New link sheet is on screen.
const calmHomes = (): FakeData => ({
  properties: busy().properties.filter((h) => ['p1', 'p3', 'p4'].includes(h.id)),
  host: { nickname: 'Quinn QA', display_name: null }, stats: 'fail',
});
const noneReady = (): FakeData => ({
  properties: [
    { id: 'p5', name: 'Depa Norte', status: 'Training', heartbeat: new Date(Date.now() - 7_200_000).toISOString() },
    { id: 'p4', name: 'Cabaña Sur', status: 'Ingest_Error' },
    { id: 'p8', name: 'Ático Sol', status: 'Training', heartbeat: new Date().toISOString() },
  ],
  host: { nickname: 'Quinn QA', display_name: null }, stats: 'fail',
});

for (const [theme, photo] of [['dark', '#FAFAFA'], ['light', '#1A0B2E']] as const) {
  const image = await solidPng(photo);
  for (const [kind, viewport] of [['phone', { width: 390, height: 844 }], ['desk', { width: 1280, height: 900 }]] as const) {
    const tag = `${kind}-${theme}`;
    const open = async (data: FakeData, height: number = viewport.height) => {
      const ctx = await browser.newContext({ viewport: { width: viewport.width, height }, deviceScaleFactor: SCALE, storageState: session, hasTouch: viewport.width < 600 });
      await ctx.addInitScript({ content: `localStorage.setItem('flutter.alfred_theme_mode', '"${theme}"'); localStorage.setItem('flutter.post_training_walkthrough_seen', 'true'); localStorage.setItem('flutter.guest_link_walkthrough_seen', 'true');` });
      await fakeDashboard(ctx, data);
      await ctx.route('**/storage/v1/object/**', (r) => {
        const cors = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': 'GET, POST' };
        if (r.request().method() === 'OPTIONS') return r.fulfill({ status: 204, headers: cors });
        if (!r.request().url().includes('Property_assets')) return r.fallback();
        if (r.request().method() === 'POST') return r.fulfill({ status: 200, contentType: 'application/json', headers: cors, body: JSON.stringify({ signedURL: '/object/sign/Property_assets/x/hero_image/main.jpg?token=x' }) });
        return r.fulfill({ status: 200, contentType: 'image/png', headers: cors, body: image });
      });
      const page = await ctx.newPage();
      await hydratePage(page);
      await semantics(page);
      await page.waitForTimeout(3_000);
      return { ctx, page };
    };
    const click = async (page: Page, name: RegExp) => {
      await page.getByRole('button', { name }).first().click();
      await page.waitForTimeout(1_500);
      await semantics(page);
    };
    const panel = (page: Page, name: string) => page.locator(`flt-semantics[role="group"][aria-label^="${name}"]`).first();

    // The bell: at the real size first (the picture), then tall so every row is read.
    for (const [height, file] of [[viewport.height, `bell-${tag}`], [1500, `bell-full-${tag}`]] as const) {
      const data = busy();
      data.archive = { calls: [], fail: true };
      const { ctx, page } = await open(data, height);
      await click(page, /^Notifications/);
      if (height === 1500) await click(page, /^Archive: Rita/);
      if (height === 1500) await measureFloat(page, `bell ${tag}`, panel(page, 'Notifications'), file);
      else await page.screenshot({ path: `${DIR}/${file}.png` });
      await ctx.close();
    }
    {
      const { ctx, page } = await open(quiet());
      await click(page, /^Notifications/);
      await measureFloat(page, `bell empty ${tag}`, panel(page, 'Notifications'), `bell-empty-${tag}`);
      await ctx.close();
    }
    if (kind !== 'phone') continue;
    // The sheets and the pill are the phone's only.
    for (const [data, button, title, file] of [
      [busy(), /^Reply$/, 'These chats need you', `sheet-reply-${theme}`],
      [calmHomes(), /^\+ New link$/, 'New link for…', `sheet-newlink-${theme}`],
    ] as const) {
      const { ctx, page } = await open(data);
      await click(page, button);
      await measureFloat(page, `${file}`, panel(page, title), file);
      await ctx.close();
    }
    {
      const { ctx, page } = await open(noneReady());
      const pill = page.getByText('No home is ready yet', { exact: true }).last();
      const b = await pill.boundingBox();
      const png = await page.screenshot();
      await writeFile(`${DIR}/pill-${theme}.png`, png);
      console.log(`== pill-${theme}`);
      if (!b) low.push(`pill-${theme}: not found`);
      else for (const m of await linesIn(page, png, [{ label: 'No home is ready yet', x: Math.round(b.x * SCALE), y: Math.round(b.y * SCALE), w: Math.round(b.width * SCALE), h: Math.round(b.height * SCALE) }])) {
        console.log(`${m.ratio >= 4.5 ? 'ok  ' : 'LOW '} ${m.ratio.toString().padStart(5)}  ${m.label}`);
        if (m.ratio < 4.5) low.push(`pill-${theme} ${m.ratio}`);
      }
      await ctx.close();
    }
  }
}
await browser.close();
await db.set(null);
console.log(low.length ? `LOW: ${low.join(' | ')}` : 'every reading is 4.5:1 or better');
process.exit(0);
