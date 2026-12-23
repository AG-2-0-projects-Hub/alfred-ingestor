import type { BrowserContext } from 'playwright';

// Collects uncaught app errors so a scenario can fail on them. Test builds have an empty SENTRY_DSN, and
// Flutter then swallows async errors without a word: no pageerror, no console line (2026-12-22, the
// readOnly crash). So the page is given a dummy DSN and its reports are caught here; nothing leaves the
// browser. Call it before the first page opens, then check that the returned list is empty.
export async function watchAppErrors(ctx: BrowserContext): Promise<string[]> {
  const errors: string[] = [];
  ctx.on('weberror', (e) => {
    const line = e.error().message.split('\n')[0];
    // A scenario's own init script in a frame without storage (about:blank), not the app.
    if (!/'(local|session)Storage' property from 'Window'/.test(line)) errors.push(line);
  });
  await ctx.route('**/assets/.env', async (r) => {
    const res = await r.fetch();
    const settings = (await res.text()).replace(/^SENTRY_DSN=.*$/m, '');
    await r.fulfill({ response: res, body: `${settings}\nSENTRY_DSN=https://qa@sentry.invalid/1\n` });
  });
  await ctx.route(/sentry\.invalid|sentry\.io/, (r) => {
    const report = (r.request().postData() ?? '').match(/"exception":.{0,160}/);
    if (report) errors.push(report[0]);
    return r.fulfill({ status: 200, headers: { 'access-control-allow-origin': '*' }, body: '{}' });
  });
  return errors;
}
