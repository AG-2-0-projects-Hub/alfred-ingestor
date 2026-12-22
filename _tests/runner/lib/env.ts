import 'dotenv/config';
import { config } from 'dotenv';
import { fileURLToPath } from 'node:url';
import { dirname, resolve } from 'node:path';

const __dirname = dirname(fileURLToPath(import.meta.url));
const envPath = resolve(__dirname, '../../fixtures/.env.test');

const result = config({ path: envPath });
if (result.error) {
  console.error(`Failed to load .env.test at ${envPath}`);
  console.error(`Create it from .env.test.example first.`);
  process.exit(1);
}

// Vision judge (screenshot-judge.ts) reads OPENROUTER_API_KEY from the shared root-level
// key (~/AG_master_files/_scripts/.env), the same one graphify's semantic pipeline uses —
// deliberately not a separate per-project test key (2026-09-16 decision). dotenv.config()
// never overwrites an already-set var, so this is additive/safe if both happen to define it.
config({ path: resolve(__dirname, '../../../../../_scripts/.env') });

function required(name: string): string {
  const value = process.env[name];
  if (!value) {
    console.error(`Missing required env var: ${name}`);
    console.error(
      name === 'OPENROUTER_API_KEY'
        ? `Check the shared ~/AG_master_files/_scripts/.env (not .env.test)`
        : `Check _tests/fixtures/.env.test`,
    );
    process.exit(1);
  }
  return value;
}

function optional(name: string): string | undefined {
  const value = process.env[name];
  return value && value.length > 0 ? value : undefined;
}

export const env = {
  stagingFrontend: required('STAGING_FRONTEND_URL'),
  stagingBackend: required('STAGING_BACKEND_URL'),
  stagingScraper: required('STAGING_SCRAPER_URL'),
  supabaseUrl: required('SUPABASE_URL'),
  supabaseAnonKey: required('SUPABASE_ANON_KEY'),
  testHostEmail: required('TEST_HOST_EMAIL'),
  testHostPassword: required('TEST_HOST_PASSWORD'),
  // Each QA host owns its own copy of the trained home, so step sessions can test in parallel.
  testPropertyId: required('TEST_PROPERTY_ID'),
  geminiApiKey: required('GEMINI_API_TEST_KEY'),
  openrouterApiKey: required('OPENROUTER_API_KEY'),
  vercelBypassToken: optional('VERCEL_BYPASS_TOKEN'),
};

// Secrets never reach the terminal or a report (2026-12-09: a failed page.goto error printed the full
// bypass URL). Every import of this module masks them in stdout/stderr, uncaught errors and
// report.ts; one choke point instead of a try/catch at each of the ~30 stagingUrlWithBypass call sites.
const secrets = [
  env.vercelBypassToken,
  env.testHostPassword,
  env.geminiApiKey,
  env.openrouterApiKey,
].filter((s): s is string => !!s && s.length >= 8);

export function redact(text: string): string {
  return secrets.reduce((t, s) => t.split(s).join('***'), text);
}

for (const stream of [process.stdout, process.stderr]) {
  const write = stream.write.bind(stream) as (chunk: unknown, ...rest: unknown[]) => boolean;
  stream.write = ((chunk: unknown, ...rest: unknown[]) =>
    write(typeof chunk === 'string' ? redact(chunk) : chunk, ...rest)) as typeof stream.write;
}
for (const event of ['uncaughtException', 'unhandledRejection'] as const) {
  process.on(event, (e: unknown) => {
    console.error(e instanceof Error ? e.stack ?? e.message : String(e));
    process.exit(1);
  });
}

// Returns the staging frontend URL with Vercel Protection Bypass query params
// appended when a token is configured. `set-bypass-cookie=true` means Vercel
// sets a cookie on first response so subsequent navigations in the same
// browser context bypass automatically without needing to rewrite every URL.
export function stagingUrlWithBypass(path = ''): string {
  const base = env.stagingFrontend.replace(/\/$/, '') + path;
  if (!env.vercelBypassToken) return base;
  const separator = base.includes('?') ? '&' : '?';
  return `${base}${separator}x-vercel-protection-bypass=${env.vercelBypassToken}&x-vercel-set-bypass-cookie=true`;
}
