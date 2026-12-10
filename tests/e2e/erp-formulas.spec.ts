/**
 * ERP formulas (FR-102 c) on the local :3502 stack. Same set-up and rules as erp-links.spec.ts (run with
 * E2E_BASE_URL = the stack's APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY empty; `npm run cleanup:e2e` after).
 *
 * Admin builds table A "E2E Formulas Items" (Qty, Cur, Unit price, Deadline) through app_erp_*, then adds the
 * formula `{Qty} * {Unit price}` in the field dialog (keyboard pick from the suggestions, live message for a bad
 * `{Qty} + {Deadline}`); a row (2 x 10 EUR) shows 20.00; table B "E2E Formulas Bids" links to A and sums the line
 * total; Qty 3 updates both; a `DAYS({Deadline})` formula shows 2 for a deadline two days away. The module is retired.
 */
import { test, expect, type Page, type BrowserContext, type Locator } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import en from '../../messages/en.json';
import fa from '../../messages/fa.json';

const ENV_FILE = process.env.ERP_ENV_FILE ?? '/Users/amir/Workspace/bj/.bj-deploy/erp-tables/.env';
const env: Record<string, string> = {};
for (const line of readFileSync(ENV_FILE, 'utf8').split('\n')) {
  const m = line.match(/^\s*([A-Z0-9_]+)\s*=\s*(.*?)\s*$/);
  if (m) env[m[1]] = m[2].replace(/^["']|["']$/g, '');
}
const APP_ORIGIN = env.APP_ORIGIN;
const API = (process.env.ERP_BASE_URL ?? 'http://127.0.0.1:3502').replace(/\/$/, '');
{
  const originHost = (() => { try { return new URL(APP_ORIGIN).hostname; } catch { return null; } })();
  const host = new URL(API).hostname;
  if (!['127.0.0.1', 'localhost'].includes(host) && host !== originHost) {
    throw new Error(`erp-formulas.spec: refusing host ${host} (local stack only)`);
  }
}

function lookup(root: unknown, path: string): string {
  let v = root as Record<string, unknown> | string;
  for (const k of path.split('.')) v = (v as Record<string, unknown>)[k] as Record<string, unknown> | string;
  return v as string;
}
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
function M(path: string): RegExp {
  return new RegExp(`${esc(lookup(en, `erp.${path}`))}|${esc(lookup(fa, `erp.${path}`))}`);
}
/** A number as it may be printed: Latin or Persian digits, `.` or `٫` as the decimal mark. */
function numRe(s: string): string {
  return s.split('').map((c) => (/\d/.test(c) ? `[${c}${'۰۱۲۳۴۵۶۷۸۹'[Number(c)]}]` : c === '.' ? '[.٫]' : esc(c))).join('');
}

type Session = { access_token: string; [k: string]: unknown };
async function body(res: Response) {
  const text = await res.text();
  if (!res.ok) throw new Error(`${res.status} ${res.url.replace(API, '')}: ${text}`.slice(0, 500));
  return text ? JSON.parse(text) : null;
}
async function adminSession(): Promise<Session> {
  const email = execFileSync('docker', ['exec', 'bj-approvals-finance-db-1', 'psql', '-U', 'supabase_admin', '-d', 'erp', '-tAc',
    "select u.email from auth.users u join public.user_roles r on r.user_id = u.id where r.role = 'admin' limit 1"],
  { encoding: 'utf8' }).trim();
  const link = await body(await fetch(`${API}/auth/v1/admin/generate_link`, {
    method: 'POST',
    headers: { apikey: env.SERVICE_ROLE_KEY, Authorization: `Bearer ${env.SERVICE_ROLE_KEY}`, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'magiclink', email }),
  }));
  return body(await fetch(`${API}/auth/v1/verify`, {
    method: 'POST',
    headers: { apikey: env.ANON_KEY, 'Content-Type': 'application/json' },
    body: JSON.stringify({ type: 'magiclink', token_hash: link.hashed_token ?? link.properties?.hashed_token }),
  }));
}
async function signInAsAdmin(ctx: BrowserContext, s: Session) {
  const value = 'base64-' + Buffer.from(JSON.stringify(s)).toString('base64url');
  const cookies: { name: string; value: string; url: string }[] = [];
  for (let i = 0; i * 3000 < value.length; i++) {
    cookies.push({ name: `bj-auth.${i}`, value: value.slice(i * 3000, (i + 1) * 3000), url: APP_ORIGIN });
  }
  await ctx.addCookies(cookies);
}
function rpcAs(s: Session) {
  return async (name: string, args: Record<string, unknown> = {}) =>
    body(await fetch(`${API}/rest/v1/rpc/${name}`, {
      method: 'POST',
      headers: { apikey: env.ANON_KEY, Authorization: `Bearer ${s.access_token}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    }));
}

const grid = (page: Page) => page.getByRole('grid');
const rowOf = (page: Page, name: string) => grid(page).getByRole('row').filter({ hasText: name });
const cellOf = (page: Page, name: string, col: number): Locator => rowOf(page, name).getByRole('gridcell').nth(col);
const dialog = (page: Page) => page.getByRole('dialog');

async function addFormulaField(page: Page, name: string): Promise<{ formula: Locator; save: Locator }> {
  await page.getByRole('button', { name: M('build.addField') }).first().click();
  const dlg = dialog(page);
  await dlg.getByLabel(M('common.nameFa')).fill(name);
  await dlg.getByLabel(M('common.nameEn')).fill(name);
  await dlg.getByRole('combobox', { name: M('build.fieldType') }).click();
  await page.getByRole('searchbox', { name: M('build.searchTypes') }).fill('formula');
  await page.getByRole('searchbox', { name: M('build.searchTypes') }).press('Enter');
  return { formula: dlg.getByRole('combobox', { name: M('formulas.label') }), save: dlg.getByRole('button', { name: M('common.save') }) };
}

test.describe.configure({ mode: 'serial' });

test('ERP formulas: builder, line total, rollup, DAYS', async ({ browser }) => {
  test.setTimeout(300_000);
  const tag = String(Date.now() % 1_000_000);
  const aName = `E2E Formulas Items ${tag}`;
  const bName = `E2E Formulas Bids ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const ctx = await browser.newContext();
  const page = await ctx.newPage();
  await signInAsAdmin(ctx, s);
  let moduleId: string | null = null;
  try {
    const boot = await rpc('app_erp_bootstrap');
    const eur = (boot.currencies as { id: string; iso_code: string; symbol?: string | null; decimals: number; active?: boolean }[])
      .find((c) => c.iso_code === 'EUR' && c.active !== false);
    if (!eur) throw new Error('no EUR currency (run npm run seed:erp)');
    const eurSym = eur.symbol || eur.iso_code;

    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: `E2E Formulas module ${tag}`, name_en: `E2E Formulas module ${tag}` } })).id;
    const A = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: aName, name_en: aName } })).id as string;
    const B = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: bName, name_en: bName } })).id as string;
    const mk = async (type: string, name: string, config?: unknown) =>
      (await rpc('app_erp_save_field', { p: { table_id: A, type, name_fa: name, name_en: name, ...(config ? { config } : {}) } })).id as string;
    const qty = await mk('number', 'Qty', { decimals: 0 });
    const cur = await mk('currency', 'Cur');
    const price = await mk('money', 'Unit price', { decimals: 2, currency_field_id: cur, show_rial: false });
    const deadline = await mk('date', 'Deadline');

    // ---- the field dialog: a bad formula is explained, the good one saves --------------------------------
    await page.goto(`/erp/t/${A}`);
    await page.waitForLoadState('networkidle');
    let dlgParts = await addFormulaField(page, 'Line total');
    await dlgParts.formula.fill('{Qty} + {Deadline}');
    await expect(dialog(page).getByText(/Can't do number \+ date\. Allowed:|ممکن نیست\. مجاز:/)).toBeVisible();
    await expect(dlgParts.save).toBeDisabled();
    await dlgParts.formula.fill('');
    await dlgParts.formula.pressSequentially('{Q');
    await expect(dialog(page).getByRole('listbox')).toBeVisible();
    await dlgParts.formula.press('ArrowDown');
    await dlgParts.formula.press('Enter');
    await expect(dlgParts.formula).toHaveValue(/^\{Qty\}/);
    await dlgParts.formula.pressSequentially(' * {Unit price}');
    await expect(dlgParts.save).toBeEnabled({ timeout: 15_000 });
    await dlgParts.save.click();
    await expect(dialog(page)).toHaveCount(0, { timeout: 15_000 });

    // ---- a row: Qty 2, EUR, 10 -> Line total 20.00 ---------------------------------------------------------
    const t1 = await rpc('app_erp_table', { p_table: A });
    const line = (t1.fields as { id: string; name_fa: string }[]).find((f) => f.name_fa === 'Line total')!.id;
    const rowName = `Row ${tag}`;
    const r1 = (await rpc('app_erp_create_row', { p_table: A, p_id: null, p_client_op: crypto.randomUUID(),
      p_cells: { [t1.primary_field_id]: rowName, [qty]: 2, [cur]: { c: eur.id, r: null }, [price]: 10 } })).id as string;
    const money = (n: string) => new RegExp(`${esc(eurSym)}\\s*${numRe(n)}`);
    await page.reload();
    // columns: name 0, Qty 1, Cur 2, Unit price 3, Deadline 4, Line total 5
    await expect(cellOf(page, rowName, 5)).toHaveText(money('20.00'), { timeout: 15_000 });

    // ---- table B links to A and sums the line total ------------------------------------------------------------
    const link = (await rpc('app_erp_save_field', { p: { table_id: B, type: 'link', name_fa: 'Items', name_en: 'Items',
      config: { target_table_id: A, multiple: true } } })).id as string;
    await rpc('app_erp_save_field', { p: { table_id: B, type: 'rollup', name_fa: 'Bid total', name_en: 'Bid total',
      config: { link_field_id: link, fn: 'sum', target_field_id: line } } });
    const bTable = await rpc('app_erp_table', { p_table: B });
    const bidName = `Bid ${tag}`;
    await rpc('app_erp_create_row', { p_table: B, p_id: null, p_client_op: crypto.randomUUID(),
      p_cells: { [bTable.primary_field_id]: bidName, [link]: [r1] } });
    const bPage = await ctx.newPage();
    await bPage.goto(`/erp/t/${B}`);
    // columns: name 0, Items 1, Bid total 2
    await expect(cellOf(bPage, bidName, 2)).toContainText(money('20.00'), { timeout: 15_000 });

    // ---- Qty 3 -> both update ---------------------------------------------------------------------------------------
    const edit = async (cells: Record<string, unknown>) => {
      const row = (await rpc('app_erp_row', { p_row: r1 })).row as { version: number };
      const t = await rpc('app_erp_table', { p_table: A });
      await rpc('app_erp_save_row', { p_row: r1, p_base_version: row.version, p_schema_version: t.schema_version,
        p_cells: cells, p_client_op: crypto.randomUUID() });
    };
    await edit({ [qty]: 3 });
    await page.reload();
    await bPage.reload();
    await expect(cellOf(page, rowName, 5)).toHaveText(money('30.00'), { timeout: 15_000 });
    await expect(cellOf(bPage, bidName, 2)).toContainText(money('30.00'), { timeout: 15_000 });

    // ---- DAYS({Deadline}) with a deadline two days from today (Tehran) -----------------------------------------------
    const today = new Date(new Date().toLocaleString('en-US', { timeZone: 'Asia/Tehran' }));
    const iso = (d: Date) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
    const plus2 = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 2);
    await edit({ [deadline]: iso(plus2) });
    await page.reload();
    await page.waitForLoadState('networkidle');
    dlgParts = await addFormulaField(page, 'Days left');
    await dlgParts.formula.fill('DAYS({Deadline})');
    await expect(dlgParts.save).toBeEnabled({ timeout: 15_000 });
    await dlgParts.save.click();
    await expect(dialog(page)).toHaveCount(0, { timeout: 15_000 });
    // the reverse link column from B sits before it: find Days left by its header
    const headers = await grid(page).getByRole('columnheader').allTextContents();
    // headers start with the select-all column; gridcells do not (Line total is gridcell 5)
    const daysCol = headers.findIndex((h) => h.includes('Days left')) - (headers.findIndex((h) => h.includes('Line total')) - 5);
    expect(daysCol).toBeGreaterThan(5);
    await expect(cellOf(page, rowName, daysCol)).toHaveText(/^\s*[2۲]\s*$/, { timeout: 15_000 });
  } finally {
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch (e) { console.warn('retire module:', (e as Error).message); }
    await ctx.close();
  }
});
