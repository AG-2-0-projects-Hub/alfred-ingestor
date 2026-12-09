// Contact sheet: several screenshots in one labelled image, for cheap review.
//   npx tsx ux-audit/sheet.ts <out.jpg> <columns> <thumbWidth> <file...>   (files relative to the report dir)
import { chromium } from 'playwright';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const DIR = resolve(fileURLToPath(import.meta.url), '../../../reports/ux_audit_B1');
const [out, cols, width, ...files] = process.argv.slice(2);
const cells = files.map((f) =>
  `<figure><figcaption>${f}</figcaption><img src="data:image/jpeg;base64,${readFileSync(resolve(DIR, f)).toString('base64')}"></figure>`);
const browser = await chromium.launch();
const page = await browser.newPage({ viewport: { width: Number(cols) * (Number(width) + 12) + 12, height: 100 } });
await page.setContent(`<body style="margin:6px;background:#f0f;display:flex;flex-wrap:wrap;gap:12px;align-items:flex-start;font:14px monospace">
<style>figure{margin:0;width:${width}px;background:#fff}img{width:100%;display:block}</style>${cells.join('')}</body>`);
await page.screenshot({ path: resolve(DIR, out), type: 'jpeg', quality: 80, fullPage: true });
await browser.close();
