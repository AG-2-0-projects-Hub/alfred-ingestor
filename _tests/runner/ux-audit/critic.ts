// Cheap visual critic for the UX audit: one Qwen call per screenshot, strict JSON back.
// Assessment A: Qwen via OpenRouter (approved substitute for sub-agents). Every issue it
// returns must still be checked against the screenshot by a person/Claude before it counts.
//
//   npx tsx ux-audit/critic.ts test <model> <file...>     reliability test
//   npx tsx ux-audit/critic.ts run <model> [dark-400,light-1280]
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { env } from '../lib/env.ts';

const DIR = resolve(fileURLToPath(import.meta.url), '../../../reports/ux_audit_B1');
const RESULTS = `${DIR}/critic_results.json`;
const CAP_USD = 2.5; // the audit's hard cap is $3

const RUBRIC = `You are a strict UX reviewer of ONE screenshot of a web app used by vacation-rental hosts (and, on
the guest chat, by their guests). The AI butler is called Sebastian. Judge only what is visible in the image.

The founder's rule, "the next step is always obvious":
1. One primary action per view, and it is the next step. Everything else is visibly secondary.
2. A blocked/disabled button says why, next to it.
3. Empty and first-run states: one short sentence plus the button to press.
4. On a phone the primary action is visible without scrolling.
5. Busy work shows progress; success and errors appear next to the thing that changed, in plain words.
6. Destructive actions ask first.
Also check (usability heuristics): the user can tell what is happening and where they are; plain words a
non-technical host understands (never "ingest", "scrape", "merge", "JSON", raw status codes); a way back or
out; readable contrast; text that is cut off, overlapping or squeezed; touch targets that are tiny; more than
4 competing choices at once; colour used with meaning (an attention colour such as amber/gold means "a person
is needed", red means urgent or failed; neither should be decoration).
The brand colours are not applied yet: do NOT report that a button is not gold, or that colours/fonts differ
from a brand.

Rules for your answer:
- Report at most 4 issues, the ones that matter most. Zero issues is a correct answer for a good screen.
- Never invent. "evidence" must quote text exactly as it appears in the image, or name a clearly visible element.
- Do not report what you only guess (hover states, keyboard behaviour, what happens after a click).
- Do not propose new features.
severity: P0 blocks or misleads the user; P1 slows them or causes doubt; P2 polish.
Answer with ONLY this JSON:
{"next_step":"what the user should do now, in a few words","next_step_is_clear":true,"issues":[{"severity":"P1","where":"top bar","evidence":"exact visible text","problem":"plain words","fix":"plain words"}]}`;

type Issue = { severity: string; where: string; evidence: string; problem: string; fix: string };
type Result = { file: string; model: string; cost: number; next_step?: string; next_step_is_clear?: boolean; issues?: Issue[]; error?: string };

async function critique(model: string, file: string, context: string): Promise<Result> {
  const url = `data:image/jpeg;base64,${readFileSync(`${DIR}/${file}`).toString('base64')}`;
  let last = '';
  for (let attempt = 1; attempt <= 3; attempt++) {
    try {
      const res = await fetch('https://openrouter.ai/api/v1/chat/completions', {
        method: 'POST',
        headers: { Authorization: `Bearer ${env.openrouterApiKey}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model, temperature: 0, max_tokens: 1200, usage: { include: true },
          reasoning: { enabled: false }, response_format: { type: 'json_object' },
          messages: [{ role: 'user', content: [{ type: 'text', text: `${RUBRIC}\n\nScreen: ${context}` }, { type: 'image_url', image_url: { url } }] }],
        }),
        signal: AbortSignal.timeout(90_000),
      });
      const json: any = await res.json();
      if (!res.ok) throw new Error(`${res.status}: ${JSON.stringify(json).slice(0, 200)}`);
      const text: string = json.choices?.[0]?.message?.content ?? '';
      const body = JSON.parse(text.slice(text.indexOf('{'), text.lastIndexOf('}') + 1));
      return { file, model, cost: json.usage?.cost ?? 0, ...body };
    } catch (err) {
      last = (err as Error).message.slice(0, 200);
      await new Promise((r) => setTimeout(r, 1000 * 3 ** (attempt - 1)));
    }
  }
  return { file, model, cost: 0, error: last };
}

type Entry = { file: string; id: string; screen: string; state: string; theme: string; width: number };
const manifest: Entry[] = existsSync(`${DIR}/manifest.json`) ? JSON.parse(readFileSync(`${DIR}/manifest.json`, 'utf8')) : [];
const context = (file: string) => {
  const e = manifest.find((m) => m.file === file);
  return e ? `${e.screen}, state "${e.state}", ${e.width}px wide, ${e.theme} theme` : file;
};
const saved: Result[] = existsSync(RESULTS) ? JSON.parse(readFileSync(RESULTS, 'utf8')) : [];
const spent = () => saved.reduce((s, r) => s + r.cost, 0);
const save = () => writeFileSync(RESULTS, JSON.stringify(saved, null, 1));

const [cmd, model, ...args] = process.argv.slice(2);
if (cmd === 'test') {
  for (const file of args) {
    const r = await critique(model, file, context(file));
    saved.push({ ...r, file: `test:${file}` });
    save();
    console.log(JSON.stringify(r, null, 1));
  }
} else if (cmd === 'run') {
  const variants = (args[0] ?? 'dark-400,light-1280').split(',');
  const todo = manifest.filter((m) => variants.includes(`${m.theme}-${m.width}`) && !m.id.endsWith('--stuck')
    && !saved.some((r) => r.file === m.file && r.model === model && !r.error));
  let done = 0;
  const worker = async () => {
    for (let m = todo.shift(); m; m = todo.shift()) {
      if (spent() > CAP_USD) return console.log('spend cap reached');
      const r = await critique(model, m.file, context(m.file));
      const old = saved.findIndex((x) => x.file === m.file && x.model === model);
      if (old >= 0) saved.splice(old, 1);
      saved.push(r);
      save();
      done++;
    }
  };
  await Promise.all(Array.from({ length: 6 }, worker));
  const errors = saved.filter((r) => r.error);
  console.log(`judged ${done}; issues ${saved.filter((r) => !r.file.startsWith('test:')).reduce((s, r) => s + (r.issues?.length ?? 0), 0)}; errors ${errors.length}; total spent $${spent().toFixed(4)}`);
} else {
  console.log('usage: critic.ts test <model> <file...> | run <model> [variants]');
}
