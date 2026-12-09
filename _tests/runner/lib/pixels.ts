// Reading colours off a Flutter page (it draws to a canvas, so there is no CSS to read).
import type { Page } from 'playwright';

export type Box = { x: number; y: number; width: number; height: number };
export type Family = 'red' | 'amber' | 'green' | 'purple' | 'plain';

// A string on purpose: tsx rewrites named functions in a way the browser can't run.
const PIXELS = `async (b64) => {
  const img = new Image();
  img.src = 'data:image/png;base64,' + b64;
  await img.decode();
  const c = document.createElement('canvas');
  c.width = img.width; c.height = img.height;
  const g = c.getContext('2d', { willReadFrequently: true });
  g.drawImage(img, 0, 0);
  return Array.from(g.getImageData(0, 0, c.width, c.height).data);
}`;

export async function pixels(page: Page, clip: Box): Promise<number[][]> {
  const png = (await page.screenshot({ clip })).toString('base64');
  const data = (await page.evaluate(`(${PIXELS})(${JSON.stringify(png)})`)) as number[];
  const out: number[][] = [];
  for (let i = 0; i < data.length; i += 4) out.push([data[i], data[i + 1], data[i + 2]]);
  return out;
}

export const chroma = ([r, g, b]: number[]) => Math.max(r, g, b) - Math.min(r, g, b);

export function hue([r, g, b]: number[]): number {
  const max = Math.max(r, g, b);
  const c = chroma([r, g, b]);
  if (!c) return 0;
  return 60 * (max === r ? ((g - b) / c + 6) % 6 : max === g ? (b - r) / c + 2 : (r - g) / c + 4);
}

// The colour family of a pixel; a washed-out or grey one is plain.
export function family(p: number[], minChroma = 30): Family {
  if (chroma(p) < minChroma) return 'plain';
  const h = hue(p);
  if (h < 15 || h > 345) return 'red';
  if (h >= 25 && h <= 60) return 'amber';
  if (h >= 90 && h <= 175) return 'green';
  if (h >= 235 && h <= 295) return 'purple';
  return 'plain';
}

// The most colourful pixel in a thin strip: a pill's or card's outline is one pixel wide and
// partly transparent, so the family is read from its strongest pixel, not an average.
export async function strongest(page: Page, clip: Box): Promise<number[]> {
  const px = await pixels(page, clip);
  return px.reduce((best, p) => (chroma(p) > chroma(best) ? p : best), px[0]);
}

// Many single pixels from ONE screenshot (page coordinates).
export async function samplePoints(page: Page, points: [number, number][]): Promise<number[][]> {
  const png = (await page.screenshot()).toString('base64');
  const run = `async (b64, pts) => {
    const img = new Image();
    img.src = 'data:image/png;base64,' + b64;
    await img.decode();
    const c = document.createElement('canvas');
    c.width = img.width; c.height = img.height;
    const g = c.getContext('2d', { willReadFrequently: true });
    g.drawImage(img, 0, 0);
    return pts.map(([x, y]) => Array.from(g.getImageData(Math.round(x), Math.round(y), 1, 1).data).slice(0, 3));
  }`;
  return (await page.evaluate(`(${run})(${JSON.stringify(png)}, ${JSON.stringify(points)})`)) as number[][];
}

export async function pixelAt(page: Page, x: number, y: number): Promise<number[]> {
  return (await pixels(page, { x: Math.round(x), y: Math.round(y), width: 1, height: 1 }))[0];
}

export const near = (p: number[], c: number[], tolerance: number) => p.every((v, i) => Math.abs(v - c[i]) <= tolerance);
export const GOLD = [244, 182, 76];
