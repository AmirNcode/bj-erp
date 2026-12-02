/**
 * ERP tables engine (FR-102): the core flow on the local :3502 stack. Run with E2E_BASE_URL set to the
 * stack's APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY empty (that turns the shared global setup off,
 * which would otherwise rewrite the real admin's language).
 *
 * No admin password is used. The admin session comes from the local GoTrue (service role key from the
 * stack's .env: magic-link token, then verify) and is put in the browser as the `bj-auth` cookie. Setup
 * (module, table, fields, currency, access) goes through the app_erp_* functions with that session; the
 * throwaway role and the 999… user are made in the UI, and the user does everything else in the browser.
 * Selectors use accessible names from the message files, matched in either locale.
 */
import { test, expect, type Page, type BrowserContext, type Locator } from '@playwright/test';
import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { createEmployee, login } from './_helpers';
import { deleteRoleIfPresent } from './_sales';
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
// Local stack only: this file sends the stack's service-role key to API (seed-erp-demo.mjs has the same guard).
{
  const originHost = (() => { try { return new URL(APP_ORIGIN).hostname; } catch { return null; } })();
  const host = new URL(API).hostname;
  if (!['127.0.0.1', 'localhost'].includes(host) && host !== originHost) {
    throw new Error(`erp-core.spec: refusing host ${host} (local stack only)`);
  }
}

// ---- messages in both locales ---------------------------------------------------------------
function lookup(root: unknown, path: string): string {
  let v = root as Record<string, unknown> | string;
  for (const k of path.split('.')) v = (v as Record<string, unknown>)[k] as Record<string, unknown> | string;
  return v as string;
}
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
/** Regex matching `erp.<path>` in English or Farsi; `{name}` placeholders are replaced by `vars`. */
function M(path: string, vars: Record<string, string> = {}): RegExp {
  const one = (root: unknown) => {
    let s = lookup(root, `erp.${path}`);
    for (const [k, v] of Object.entries(vars)) s = s.split(`{${k}}`).join(v);
    return esc(s);
  };
  return new RegExp(`${one(en)}|${one(fa)}`);
}
/** Part of a message before its first placeholder, as a regex (for "deal rate {rate}"). */
function prefix(path: string): RegExp {
  const cut = (root: unknown) => esc(lookup(root, `erp.${path}`).split('{')[0].trim());
  return new RegExp(`${cut(en)}|${cut(fa)}`);
}

// ---- admin session without a password -------------------------------------------------------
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

// ---- UI helpers ------------------------------------------------------------------------------
async function createErpRole(page: Page, name: string): Promise<string> {
  await page.goto('/settings/roles/new');
  await page.getByTestId('role-name').fill(name);
  const on = page.getByTestId('perm-erp-read');
  if (!(await on.isVisible())) await page.getByTestId('perm-block-erp').click();
  await on.click();
  await page.getByTestId('role-save').click();
  const confirm = page.getByTestId('sensitive-confirm');
  if (await confirm.isVisible({ timeout: 3_000 }).catch(() => false)) await confirm.click();
  await expect(page).toHaveURL(/\/settings\/roles\/[0-9a-f-]{36}$/, { timeout: 20_000 });
  return page.url().split('/').pop()!;
}

const grid = (page: Page) => page.getByRole('grid');
const rowOf = (page: Page, name: string) => grid(page).getByRole('row').filter({ hasText: name });
/** Column index (0 = primary) in the field order the test creates. */
const COL = { name: 0, amount: 1, stage: 2, due: 3, currency: 4, price: 5, tags: 6, done: 7, notes: 8, no: 9 } as const;
const cellOf = (page: Page, name: string, col: number): Locator => rowOf(page, name).getByRole('gridcell').nth(col);

async function addRow(page: Page, name: string) {
  await page.getByRole('button', { name: M('edit.addRow') }).first().click();
  const input = grid(page).getByRole('textbox').first();
  await input.fill(name);
  await input.press('Enter');
  await expect(rowOf(page, name)).toBeVisible();
}
async function editText(page: Page, name: string, col: number, value: string) {
  const cell = cellOf(page, name, col);
  await cell.dblclick();
  const input = cell.locator('input').first();
  await input.fill(value);
  await input.press('Enter');
}
async function pickOption(page: Page, cell: Locator, optionName: string) {
  await cell.getByRole('combobox').click();
  await page.getByRole('option', { name: optionName }).click();
}

test('ERP core: build, edit, sort, filter, hide, history, conflict, delete', async ({ page, browser }) => {
  test.setTimeout(420_000);
  const tag = String(Date.now() % 1_000_000);
  const moduleName = `E2E module ${tag}`;
  const tableName = `E2E table ${tag}`;
  const currencyName = `E2E EUR ${tag}`;
  const roleName = `E2E ERP ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const adminCtx = await browser.newContext();
  const adminPage = await adminCtx.newPage();
  await signInAsAdmin(adminCtx, s);
  const userCtx = await browser.newContext();
  const userB = await userCtx.newPage();
  let roleId: string | null = null;
  let moduleId: string | null = null;
  let currencyId: string | null = null;
  try {
    // ---- admin: role, user, module, table, one field of each type, currency, access -----------
    roleId = await createErpRole(adminPage, roleName);
    const u = await createEmployee(adminPage, { name: 'E2E ERP User', roles: ['employee', roleId] });

    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: moduleName, name_en: moduleName } })).id;
    currencyId = (await rpc('app_erp_save_currency', {
      p: { iso_code: 'EUR', name_fa: currencyName, name_en: currencyName, decimals: 2, general_rate: '1050000' },
    })).id;
    const t = await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: tableName, name_en: tableName } });
    const tableId: string = t.id;
    const field = async (type: string, nm: string, config?: unknown) =>
      (await rpc('app_erp_save_field', { p: { table_id: tableId, type, name_fa: nm, name_en: nm, ...(config ? { config } : {}) } })).id as string;
    await field('number', 'Amount', { decimals: 0 });
    await field('single_select', 'Stage', {
      options: [{ id: 'won', name_fa: 'Won', name_en: 'Won', color: 'green' }, { id: 'lost', name_fa: 'Lost', name_en: 'Lost', color: 'red' }],
    });
    await field('date', 'Due');
    const curField = await field('currency', 'Cur');
    await field('money', 'Price', { decimals: 2, show_rial: true, currency_field_id: curField });
    await field('multi_select', 'Tags', { options: [{ id: 'a', name_fa: 'Alpha', name_en: 'Alpha' }] });
    await field('checkbox', 'Done');
    await field('long_text', 'Notes');
    await field('auto_number', 'No');
    await field('person', 'Owner');
    await rpc('app_erp_set_access', { p_table: tableId, p_rows: [{ role_id: roleId, level: 'edit' }] });

    // ---- the role's user: sees the table, adds rows ---------------------------------------------
    await login(page, u.code, u.password);
    await page.goto('/erp');
    await page.getByRole('link', { name: tableName }).click();
    await expect(page).toHaveURL(new RegExp(`/erp/t/${tableId}`));
    await expect(page.getByRole('button', { name: M('edit.addRow') }).first()).toBeVisible();

    const r1 = `Row one ${tag}`;
    const r2 = `Row two ${tag}`;
    await addRow(page, r1);
    await addRow(page, r2);

    // text (primary) and number
    await editText(page, r1, COL.amount, '42');
    await expect(cellOf(page, r1, COL.amount)).toHaveText(/42|۴۲/);
    await editText(page, r2, COL.amount, '7');
    await expect(cellOf(page, r2, COL.amount)).toHaveText(/7|۷/);

    // list
    await cellOf(page, r1, COL.stage).dblclick();
    await pickOption(page, cellOf(page, r1, COL.stage), 'Won');
    await expect(cellOf(page, r1, COL.stage)).toContainText('Won');

    // date: pick a day in the calendar
    const due = cellOf(page, r1, COL.due);
    await due.dblclick();
    await due.locator('input').click();
    await page.locator('.rmdp-portal .rmdp-day:not(.rmdp-disabled):not(.rmdp-day-hidden) span').first().click();
    await expect(due.locator('input')).toHaveCount(0, { timeout: 10_000 });
    await expect(due).not.toHaveText('');

    // currency, then "Use today's rate"
    const cur = cellOf(page, r1, COL.currency);
    await cur.dblclick();
    await pickOption(page, cur, currencyName);
    await page.keyboard.press('Tab');
    await expect(cur).toContainText(currencyName);
    await expect(cur).toContainText(M('grid.rateGeneral'));
    await cur.dblclick();
    await page.getByRole('button', { name: M('edit.useTodayRate') }).click();
    await expect(cur).toContainText(prefix('grid.rateTyped'), { timeout: 15_000 });
    await expect(cur).toContainText(/1050000|1[,٬]050[,٬]000|۱٬?۰۵۰٬?۰۰۰/);

    // sort by number (ascending: 7 before 42)
    await page.getByRole('button', { name: M('grid.sort') }).first().click();
    await page.getByRole('button', { name: M('grid.sortAdd') }).click();
    await page.getByLabel(M('grid.sortField')).selectOption({ label: 'Amount' });
    await page.keyboard.press('Escape');
    const bodyRows = grid(page).getByRole('row').filter({ has: page.getByRole('gridcell') });
    await expect(bodyRows.first()).toContainText(r2);
    await expect(bodyRows.nth(1)).toContainText(r1);

    // filter: Stage is any of Won
    await page.getByRole('button', { name: M('grid.filter') }).first().click();
    await page.getByRole('button', { name: M('grid.filterAdd') }).click();
    await page.getByLabel(M('grid.condField')).selectOption({ label: 'Stage' });
    await page.getByLabel(M('grid.condOp')).selectOption({ value: 'any_of' });
    await page.getByRole('combobox', { name: M('grid.condValue') }).click();
    await page.getByRole('option', { name: 'Won' }).click();
    await page.keyboard.press('Escape');
    await page.keyboard.press('Escape');
    await expect(rowOf(page, r1)).toBeVisible();
    await expect(rowOf(page, r2)).toHaveCount(0);
    await page.getByRole('button', { name: M('grid.filter') }).first().click();
    await page.getByRole('button', { name: M('grid.clearFilters') }).click();
    await page.keyboard.press('Escape');
    await expect(rowOf(page, r2)).toBeVisible();

    // hide a column; the reload keeps it
    await expect(grid(page).getByRole('columnheader', { name: /Notes/ })).toBeVisible();
    await page.getByRole('button', { name: M('grid.hide') }).first().click();
    await page.getByRole('checkbox', { name: 'Notes' }).uncheck();
    await page.keyboard.press('Escape');
    await expect(grid(page).getByRole('columnheader', { name: /Notes/ })).toHaveCount(0);
    await page.waitForTimeout(1500); // grid prefs save is debounced
    await page.reload();
    await expect(grid(page)).toBeVisible();
    await expect(grid(page).getByRole('columnheader', { name: /Notes/ })).toHaveCount(0);

    // row panel: History lists the edits
    await page.getByRole('button', { name: M('edit.openRow', { name: r1 }) }).click();
    await expect(page).toHaveURL(/row=/);
    await page.getByRole('tab', { name: M('row.tabHistory') }).click();
    await expect(page.getByRole('tabpanel', { name: M('row.tabHistory') })).toContainText(/Amount/, { timeout: 15_000 });
    await page.keyboard.press('Escape');
    await expect(page).not.toHaveURL(/row=/);

    // conflict: a second session saves the same cell first
    const r3 = `Row three ${tag}`;
    await addRow(page, r3);
    await editText(page, r3, COL.amount, '1');
    await expect(cellOf(page, r3, COL.amount)).toHaveText(/1|۱/);
    await login(userB, u.code, u.password);
    await userB.goto(`/erp/t/${tableId}`);
    await expect(rowOf(userB, r3)).toBeVisible();
    await editText(page, r3, COL.amount, '2'); // session A wins the race
    await expect(cellOf(page, r3, COL.amount)).toHaveText(/2|۲/);
    await editText(userB, r3, COL.amount, '3'); // B is stale
    await expect(userB.getByRole('button', { name: M('edit.keepTheirs') })).toBeVisible({ timeout: 15_000 });
    await userB.getByRole('button', { name: M('edit.keepTheirs') }).click();
    await expect(cellOf(userB, r3, COL.amount)).toHaveText(/2|۲/);
    await expect(userB.getByRole('button', { name: M('edit.keepTheirs') })).toHaveCount(0);

    // delete a row
    await page.getByRole('checkbox', { name: M('edit.selectRow', { name: r2 }) }).check();
    await page.getByRole('button', { name: M('edit.deleteRows') }).first().click();
    await page.getByRole('dialog').getByRole('button', { name: M('edit.deleteRows') }).click();
    await expect(rowOf(page, r2)).toHaveCount(0, { timeout: 15_000 });
  } finally {
    // The 999… user first (the role cannot go while someone holds it), then the role and the currency.
    try { await rpc('app_cleanup_e2e_users'); } catch (e) { console.warn('cleanup users:', (e as Error).message); }
    try { await deleteRoleIfPresent(adminPage, roleId); } catch (e) { console.warn('delete role:', (e as Error).message); }
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch { /* best effort */ }
    try { if (currencyId) await rpc('app_erp_retire_currency', { p_id: currencyId, p_active: false }); } catch { /* best effort */ }
    await adminCtx.close();
    await userCtx.close();
  }
});
