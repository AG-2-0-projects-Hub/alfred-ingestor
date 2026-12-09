import { env } from './env.ts';

export type Verdict = {
  pass: boolean;
  notes: string;
  raw: string;
};

// Vision judge model, chosen 2026-09-16 via a 4-way empirical comparison against known
// PASS/FAIL screenshots (see README.md "Vision judge model"): gemini-3.8-flash (the prior
// model here) and the free OpenRouter candidate both failed live during the comparison
// (a 503 "high demand" and a 429 rate-limit respectively — the exact failure class this
// project's main Gemini reliability work was fighting). This model scored 2/2 correct with
// zero errors, at a fraction-of-a-cent cost per call. Re-run the comparison script before
// changing this if the judge starts misbehaving — don't swap models on a guess.
const MODEL = 'qwen/qwen3-vl-8b-instruct';

// Sends a screenshot + expected description to the judge model and returns PASS/FAIL.
export async function judgeScreenshot(
  screenshotPng: Buffer,
  expectedDescription: string,
): Promise<Verdict> {
  const base64 = screenshotPng.toString('base64');

  // JUDGE_MANUAL=<dir>: no model call. Saves each screenshot + its expected text to <dir> and returns
  // a provisional PASS marked UNJUDGED, so a replay still walks the whole flow while the provider is
  // down; a person (or Claude) then reads the saved pairs. Never use for a real gate.
  if (process.env.JUDGE_MANUAL) {
    const { mkdirSync, writeFileSync, readdirSync } = await import('node:fs');
    mkdirSync(process.env.JUDGE_MANUAL, { recursive: true });
    const n = String(readdirSync(process.env.JUDGE_MANUAL).length / 2 + 1).padStart(3, '0');
    writeFileSync(`${process.env.JUDGE_MANUAL}/${n}.png`, screenshotPng);
    writeFileSync(`${process.env.JUDGE_MANUAL}/${n}.txt`, expectedDescription);
    return { pass: true, notes: 'UNJUDGED (manual review)', raw: 'MANUAL' };
  }

  const prompt =
    `You are a strict UI test judge. Look at the screenshot and decide if it matches the expected description.\n\n` +
    `Expected: ${expectedDescription}\n\n` +
    `Respond on the FIRST LINE with exactly one of:\n` +
    `PASS — <one short sentence describing what matches>\n` +
    `FAIL — <one short sentence describing what is wrong or missing>\n\n` +
    `Do not include any other text on the first line. Only use PASS or FAIL, never both.`;

  // Retry on transient failures (429 rate-limit, 5xx, or a network-level error). Five attempts:
  // 5xx / network errors back off 1 s, 3 s, 9 s...; a 429 waits 20 s, 40 s, 60 s... because the
  // upstream provider's rate limit (seen 2026-12-09, Parasail) lasts a minute or more, not seconds.
  let raw = '';
  let lastErr: Error | undefined;
  // JUDGE_FAST=1: one attempt, for replays while the provider is down (a failure then says how far the flow got).
  const attempts = process.env.JUDGE_FAST === '1' ? 1 : 5;
  for (let attempt = 1; attempt <= attempts; attempt++) {
    try {
      const res = await fetch('https://openrouter.ai/api/v1/chat/completions', {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${env.openrouterApiKey}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          model: MODEL,
          messages: [
            {
              role: 'user',
              content: [
                { type: 'text', text: prompt },
                { type: 'image_url', image_url: { url: `data:image/png;base64,${base64}` } },
              ],
            },
          ],
        }),
      });
      const json: any = await res.json();
      if (!res.ok) {
        const err = new Error(`OpenRouter judge error ${res.status}: ${JSON.stringify(json).slice(0, 300)}`);
        (err as any).status = res.status;
        throw err;
      }
      raw = json.choices?.[0]?.message?.content ?? '';
      break; // success
    } catch (err) {
      lastErr = err as Error;
      const status = (err as any).status;
      const transient = status === 429 || (typeof status === 'number' && status >= 500) || status === undefined;
      if (!transient || attempt === attempts) throw err;
      await new Promise(r => setTimeout(r, status === 429 ? 20_000 * attempt : 1000 * 3 ** (attempt - 1)));
    }
  }
  if (!raw && lastErr) throw lastErr;

  const firstLine = raw.split('\n')[0].trim();

  // Strict parsing: starts with PASS or FAIL, optionally followed by separator + notes
  const passMatch = /^PASS\b\s*[—\-:]?\s*(.*)$/i.exec(firstLine);
  const failMatch = /^FAIL\b\s*[—\-:]?\s*(.*)$/i.exec(firstLine);

  if (passMatch) {
    return { pass: true, notes: passMatch[1].trim() || 'matches expected', raw };
  }
  if (failMatch) {
    return { pass: false, notes: failMatch[1].trim() || 'does not match expected', raw };
  }
  // Defensive: if the model didn't follow the format, treat as fail with a flag
  return {
    pass: false,
    notes: `Judge returned unparseable verdict: "${firstLine.slice(0, 100)}"`,
    raw,
  };
}
