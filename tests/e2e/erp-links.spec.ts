/**
 * ERP links (FR-102 b) on the local :3502 stack. Same set-up and rules as erp-core.spec.ts (run with
 * E2E_BASE_URL = the stack's APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY empty; `npm run cleanup:e2e` after).
 *
 * Admin builds tables A "E2E Orders" and B "E2E Clients" through app_erp_*; a user whose role has A `edit`
 * only picks a B row in A's grid, sees the lookup, opens the B row from the chip and from the row panel
 * (read-only note, Back); the admin sees B's rollup, deletes one B row from the grid and one from the row
 * panel, both with the link warning; A's cells end up empty and A's History shows the removal.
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
{
  const originHost = (() => { try { return new URL(APP_ORIGIN).hostname; } catch { return null; } })();
  const host = new URL(API).hostname;
  if (!['127.0.0.1', 'localhost'].includes(host) && host !== originHost) {
    throw new Error(`erp-links.spec: refusing host ${host} (local stack only)`);
  }
}

function lookup(root: unknown, path: string): string {
  let v = root as Record<string, unknown> | string;
  for (const k of path.split('.')) v = (v as Record<string, unknown>)[k] as Record<string, unknown> | string;
  return v as string;
}
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
function M(path: string, vars: Record<string, string> = {}): RegExp {
  const one = (root: unknown) => {
    let s = lookup(root, `erp.${path}`);
    for (const [k, v] of Object.entries(vars)) s = s.split(`{${k}}`).join(v);
    return esc(s);
  };
  return new RegExp(`${one(en)}|${one(fa)}`);
}
function prefix(path: string): RegExp {
  const cut = (root: unknown) => esc(lookup(root, `erp.${path}`).split('{')[0].trim());
  return new RegExp(`${cut(en)}|${cut(fa)}`);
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
/** Grid columns: 0 primary, then the fields in creation order. */
const A_COL = { name: 0, client: 1, clientName: 2 } as const;
const cellOf = (page: Page, name: string, col: number): Locator => rowOf(page, name).getByRole('gridcell').nth(col);
const dialog = (page: Page) => page.getByRole('dialog');

test('ERP links: pick, lookup, rollup, panel stack, delete warning', async ({ page, browser }) => {
  test.setTimeout(420_000);
  const tag = String(Date.now() % 1_000_000);
  const moduleName = `E2E link module ${tag}`;
  const aName = `E2E Orders ${tag}`;
  const bName = `E2E Clients ${tag}`;
  const roleName = `E2E ERP links ${tag}`;
  const client1 = `Client one ${tag}`;
  const client2 = `Client two ${tag}`;
  const order1 = `Order one ${tag}`;
  const order2 = `Order two ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const adminCtx = await browser.newContext();
  const adminPage = await adminCtx.newPage();
  await signInAsAdmin(adminCtx, s);
  let roleId: string | null = null;
  let moduleId: string | null = null;
  try {
    roleId = await createErpRole(adminPage, roleName);
    const u = await createEmployee(adminPage, { name: 'E2E ERP Links User', roles: ['employee', roleId] });

    // ---- admin: modules, tables A and B, link A -> B (single), lookup, rollup, two clients ---------
    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: moduleName, name_en: moduleName } })).id;
    const A = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: aName, name_en: aName } })).id as string;
    const B = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: bName, name_en: bName } })).id as string;
    const bTable = await rpc('app_erp_table', { p_table: B });
    const linkField = (await rpc('app_erp_save_field', { p: { table_id: A, type: 'link', name_fa: 'Client', name_en: 'Client',
      config: { target_table_id: B, multiple: false } } })).id as string;
    await rpc('app_erp_save_field', { p: { table_id: A, type: 'lookup', name_fa: 'Client name', name_en: 'Client name',
      config: { link_field_id: linkField, target_field_id: bTable.primary_field_id } } });
    const aAfter = await rpc('app_erp_table', { p_table: A });
    const reverseId = aAfter.fields.find((f: { id: string }) => f.id === linkField).config.reverse_field_id as string;
    await rpc('app_erp_save_field', { p: { table_id: B, type: 'rollup', name_fa: 'Order count', name_en: 'Order count',
      config: { link_field_id: reverseId, fn: 'count' } } });
    await rpc('app_erp_set_access', { p_table: A, p_rows: [{ role_id: roleId, level: 'edit' }] });
    await (await rpc('app_erp_create_row', { p_table: B, p_id: null, p_cells: { [bTable.primary_field_id]: client1 }, p_client_op: crypto.randomUUID() })).id;
    const c2 = (await rpc('app_erp_create_row', { p_table: B, p_id: null, p_cells: { [bTable.primary_field_id]: client2 }, p_client_op: crypto.randomUUID() })).id as string;
    // order two is made by the admin and linked to client two (for the panel delete below)
    await rpc('app_erp_create_row', { p_table: A, p_id: null, p_cells: { [aAfter.primary_field_id]: order2, [linkField]: [c2] }, p_client_op: crypto.randomUUID() });

    // ---- the role's user: picks client one for order one ---------------------------------------------
    await login(page, u.code, u.password);
    await page.goto(`/erp/t/${A}`);
    await page.getByRole('button', { name: M('edit.addRow') }).first().click();
    const input = grid(page).getByRole('textbox').first();
    await input.fill(order1);
    await input.press('Enter');
    await expect(rowOf(page, order1)).toBeVisible();

    const clientCell = cellOf(page, order1, A_COL.client);
    await clientCell.dblclick();
    const search = page.getByRole('combobox', { name: M('links.search', { table: bName }) }).last();
    await search.fill('one');
    await page.getByRole('option', { name: client1 }).click(); // single link: picking closes the picker
    await expect(clientCell.getByRole('button', { name: M('links.open', { name: client1 }) })).toBeVisible({ timeout: 15_000 });
    await expect(cellOf(page, order1, A_COL.clientName)).toContainText(client1);

    // chip in the grid opens the B row read-only
    await clientCell.getByRole('button', { name: M('links.open', { name: client1 }) }).click();
    await expect(dialog(page)).toContainText(client1);
    await expect(dialog(page)).toContainText(M('links.readOnly'));
    await expect(dialog(page).getByRole('button', { name: M('row.deleteRow') })).toHaveCount(0);
    await page.keyboard.press('Escape');
    await expect(dialog(page)).toHaveCount(0);

    // panel stack: A row -> chip -> B row -> Back -> A row
    await page.getByRole('button', { name: M('edit.openRow', { name: order1 }) }).click();
    await expect(dialog(page).getByRole('heading', { name: order1 })).toBeVisible();
    await dialog(page).getByRole('button', { name: M('links.open', { name: client1 }) }).click();
    await expect(dialog(page).getByRole('heading')).toContainText(client1);
    await expect(dialog(page)).toContainText(M('links.readOnly'));
    await dialog(page).getByRole('button', { name: M('common.back') }).click();
    await expect(dialog(page).getByRole('heading', { name: order1 })).toBeVisible();
    await page.keyboard.press('Escape');
    await expect(dialog(page)).toHaveCount(0);

    // ---- admin: B shows the reverse column and the rollup ---------------------------------------------
    await adminPage.goto(`/erp/t/${B}`);
    await expect(grid(adminPage).getByRole('columnheader', { name: new RegExp(esc(aName)) })).toBeVisible();
    await expect(grid(adminPage).getByRole('columnheader', { name: /Order count/ })).toBeVisible();
    await expect(cellOf(adminPage, client1, 1)).toContainText(order1); // reverse column
    await expect(cellOf(adminPage, client1, 2)).toHaveText(/^[1۱]$/); // rollup count

    // delete client one from the grid: warning lists order one
    await adminPage.getByRole('checkbox', { name: M('edit.selectRow', { name: client1 }) }).check();
    await adminPage.getByRole('button', { name: M('edit.deleteRows') }).first().click();
    await expect(dialog(adminPage)).toContainText(new RegExp(`${esc(aName)} ›`));
    await expect(dialog(adminPage)).toContainText(order1);
    await dialog(adminPage).getByRole('button', { name: M('links.deleteAnyway') }).click();
    await expect(rowOf(adminPage, client1)).toHaveCount(0, { timeout: 15_000 });

    // delete client two from its row panel: the panel warns too
    await adminPage.getByRole('button', { name: M('edit.openRow', { name: client2 }) }).click();
    await adminPage.getByRole('dialog').getByRole('button', { name: M('row.deleteRow') }).click();
    const warn = adminPage.getByRole('dialog').last();
    await expect(warn).toContainText(order2);
    await warn.getByRole('button', { name: M('links.deleteAnyway') }).click();
    await expect(rowOf(adminPage, client2)).toHaveCount(0, { timeout: 15_000 });

    // ---- A: both cells are empty and the History shows the removal -----------------------------------
    await page.goto(`/erp/t/${A}`);
    await expect(rowOf(page, order1)).toBeVisible();
    await expect(cellOf(page, order1, A_COL.client).getByRole('button')).toHaveCount(0);
    await expect(cellOf(page, order2, A_COL.client).getByRole('button')).toHaveCount(0);
    await page.getByRole('button', { name: M('edit.openRow', { name: order1 }) }).click();
    await page.getByRole('tab', { name: M('row.tabHistory') }).click();
    await expect(page.getByRole('tabpanel', { name: M('row.tabHistory') })).toContainText(prefix('links.removed'), { timeout: 15_000 });
  } finally {
    try { await rpc('app_cleanup_e2e_users'); } catch (e) { console.warn('cleanup users:', (e as Error).message); }
    try { await deleteRoleIfPresent(adminPage, roleId); } catch (e) { console.warn('delete role:', (e as Error).message); }
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch { /* best effort */ }
    await adminCtx.close();
  }
});
