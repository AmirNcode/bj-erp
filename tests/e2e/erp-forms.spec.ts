/**
 * ERP forms (FR-102 g) on the local :3502 stack. Same set-up and rules as erp-links.spec.ts (run with
 * E2E_BASE_URL = the stack's APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY empty; `npm run cleanup:e2e` after).
 *
 * The admin makes table "E2E Jobs" (Name, Stage, Crew = several people + assignment) through app_erp_*, builds a
 * create and an update form in the builder UI and gives role R `form` in the Access dialog. User A (R, phone
 * viewport) fills the create form (Required error, then Saved), has no + Row in the grid. The admin puts user B
 * (R) in Crew of A's row and adds another row; B's update form lists only A's row, B changes Stage; the admin's
 * row History shows "via form «name»".
 */
import { test, expect, type Page, type BrowserContext } from '@playwright/test';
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
    throw new Error(`erp-forms.spec: refusing host ${host} (local stack only)`);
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

const dialog = (page: Page) => page.getByRole('dialog');
const exact = (path: string) => new RegExp(`^(${esc(lookup(en, `erp.${path}`))}|${esc(lookup(fa, `erp.${path}`))})$`);

/** Table menu › Forms › New <kind> form › name → lands in the builder. */
async function newForm(page: Page, tableId: string, kind: 'create' | 'update', name: string) {
  await page.goto(`/erp/t/${tableId}`);
  await page.getByRole('button', { name: M('build.tableMenu') }).click();
  await page.getByRole('menuitem', { name: M('build.forms') }).click();
  await dialog(page).getByRole('button', { name: M(kind === 'create' ? 'forms.newCreate' : 'forms.newUpdate') }).click();
  await dialog(page).last().getByLabel(M('common.nameFa')).fill(name);
  await dialog(page).last().getByLabel(M('common.nameEn')).fill(name);
  await dialog(page).last().getByRole('button', { name: M('home.create') }).click();
  await expect(page).toHaveURL(/\/erp\/forms\/[0-9a-f-]{36}\/edit$/, { timeout: 20_000 });
  return page.url().split('/').slice(-2)[0];
}
async function addItem(page: Page, fieldName: string) {
  await page.getByRole('button', { name: M('forms.addField') }).click();
  await page.getByRole('menuitem', { name: fieldName }).click();
}

test('ERP forms: build, fill (phone), assignment, update via form, history', async ({ browser }) => {
  test.setTimeout(420_000);
  const tag = String(Date.now() % 1_000_000);
  const moduleName = `E2E form module ${tag}`;
  const tableName = `E2E Jobs ${tag}`;
  const roleName = `E2E ERP forms ${tag}`;
  const createName = `E2E add job ${tag}`;
  const updateName = `E2E job stage ${tag}`;
  const job1 = `Job one ${tag}`;
  const job2 = `Job two ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const adminCtx = await browser.newContext();
  const adminPage = await adminCtx.newPage();
  await signInAsAdmin(adminCtx, s);
  const aCtx = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const aPage = await aCtx.newPage();
  const bCtx = await browser.newContext();
  const bPage = await bCtx.newPage();
  let roleId: string | null = null;
  let moduleId: string | null = null;
  try {
    roleId = await createErpRole(adminPage, roleName);
    const ua = await createEmployee(adminPage, { name: 'E2E ERP Forms A', roles: ['employee', roleId] });
    const ub = await createEmployee(adminPage, { name: 'E2E ERP Forms B', roles: ['employee', roleId] });

    // ---- admin: module, table (Name, Stage, Crew) ------------------------------------------------------
    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: moduleName, name_en: moduleName } })).id;
    const T = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: tableName, name_en: tableName } })).id as string;
    const opts = [{ id: 'open', name_fa: 'Open', name_en: 'Open', color: 'blue', active: true }, { id: 'done', name_fa: 'Done', name_en: 'Done', color: 'green', active: true }];
    await rpc('app_erp_save_field', { p: { table_id: T, type: 'single_select', name_fa: 'Stage', name_en: 'Stage', config: { options: opts } } });
    await rpc('app_erp_save_field', { p: { table_id: T, type: 'person', name_fa: 'Crew', name_en: 'Crew', config: { multiple: true, assign: true } } });
    const table = await rpc('app_erp_table', { p_table: T });
    const fid = (n: string) => table.fields.find((f: { name_en: string }) => f.name_en === n).id as string;
    const nameF = table.primary_field_id as string;
    const stageF = fid('Stage');
    const crewF = fid('Crew');

    // ---- admin: create + update forms in the builder, then Access = form ----------------------------------
    const formsOf = async () => (await rpc('app_erp_forms', { p_table: T })) as { name_en: string; kind: string; items: unknown[] }[];
    await newForm(adminPage, T, 'create', createName);
    await addItem(adminPage, 'Name');
    await addItem(adminPage, 'Stage');
    const req = adminPage.getByRole('checkbox', { name: M('forms.required') });
    await expect(req).toHaveCount(2);
    await req.nth(0).check();
    await req.nth(1).check();
    await adminPage.getByRole('button', { name: exact('common.save') }).click();
    await expect.poll(async () => (await formsOf()).find((f) => f.name_en === createName)?.items.length, { timeout: 15_000 }).toBe(2);
    await expect(dialog(adminPage).getByRole('heading', { name: exact('forms.savedTitle') })).toBeVisible();
    await dialog(adminPage).getByRole('button', { name: exact('forms.keepEditing') }).click();
    await expect(dialog(adminPage)).toHaveCount(0);

    // "Add all fields" adds every input field (Name, Stage, Crew), never the automatic ones (owner 2026-12-09).
    await newForm(adminPage, T, 'create', `E2E every field ${tag}`);
    await adminPage.getByRole('button', { name: exact('forms.addAll') }).click();
    await expect(adminPage.getByRole('checkbox', { name: M('forms.required') })).toHaveCount(3); // Name, Stage, Crew
    await expect(adminPage.getByRole('button', { name: exact('forms.addAll') })).toBeDisabled();
    await adminPage.getByRole('button', { name: M('forms.addField') }).click();
    await expect(adminPage.getByRole('menuitem', { name: 'Name' })).toHaveCount(0);
    await expect(adminPage.getByRole('menuitem', { name: /Created time|زمان ایجاد/ })).toBeVisible();
    await adminPage.keyboard.press('Escape');

    await newForm(adminPage, T, 'update', updateName);
    await addItem(adminPage, 'Stage');
    await adminPage.getByRole('checkbox', { name: M('forms.required') }).check();
    await adminPage.getByRole('button', { name: exact('common.save') }).click();
    await expect.poll(async () => (await formsOf()).find((f) => f.name_en === updateName)?.items.length, { timeout: 15_000 }).toBe(1);

    await adminPage.goto(`/erp/t/${T}`);
    await adminPage.getByRole('button', { name: M('build.tableMenu') }).click();
    await adminPage.getByRole('menuitem', { name: M('build.access') }).click();
    const group = dialog(adminPage).getByRole('radiogroup', { name: M('build.levelFor', { role: roleName }) });
    await group.getByText(exact('build.levelForm')).click();
    await dialog(adminPage).getByRole('button', { name: exact('common.save') }).click();
    await expect(dialog(adminPage)).toHaveCount(0, { timeout: 15_000 });

    // ---- user A (phone): home lists both forms, create form, required error, saved ------------------------
    await login(aPage, ua.code, ua.password);
    await aPage.goto('/erp');
    const forms = aPage.getByRole('group', { name: M('home.forms') });
    await expect(forms.getByRole('link', { name: updateName })).toBeVisible();
    await forms.getByRole('link', { name: createName }).click();
    await expect(aPage).toHaveURL(/\/erp\/f\/[0-9a-f-]{36}$/);
    const nameInput = aPage.getByRole('textbox', { name: /Name|نام/ }).first();
    await nameInput.fill(job1);
    await aPage.getByRole('button', { name: exact('forms.submit') }).click();
    await expect(aPage.getByText(M('errors.required'))).toBeVisible();
    await expect(aPage.locator('[aria-invalid="true"]').first()).toBeVisible();
    await aPage.getByRole('combobox', { name: /Stage/ }).click();
    await aPage.getByRole('option', { name: 'Open' }).click();
    await aPage.getByRole('button', { name: exact('forms.submit') }).click();
    await expect(aPage.getByRole('status').getByRole('heading', { name: exact('forms.saved') })).toBeVisible({ timeout: 15_000 });
    await expect(aPage.getByRole('button', { name: exact('forms.fillAgain') })).toBeVisible();

    // A's grid has no + Row at form level
    await aPage.goto(`/erp/t/${T}`);
    await expect(aPage.getByRole('button', { name: new RegExp(esc(job1)) })).toBeVisible({ timeout: 15_000 }); // phone: a list, not the grid
    await expect(aPage.getByRole('button', { name: M('edit.addRow') })).toHaveCount(0);

    // ---- admin: B into Crew of A's row, a second row of the admin's own -----------------------------------
    const people = (await rpc('app_erp_people', { p_search: 'E2E ERP Forms B', p_limit: 20 })) as { id: string; full_name: string }[];
    const bId = people.find((p) => p.full_name.includes('Forms B'))?.id;
    expect(bId).toBeTruthy();
    const page1 = await rpc('app_erp_rows', { p_table: T, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search: job1, offset: 0, limit: 10 } });
    expect(page1.rows).toHaveLength(1);
    const row1 = page1.rows[0];
    await rpc('app_erp_save_row', { p_row: row1.id, p_base_version: row1.version, p_schema_version: table.schema_version,
      p_cells: { [crewF]: [bId] }, p_client_op: crypto.randomUUID() });
    await rpc('app_erp_create_row', { p_table: T, p_id: null, p_cells: { [nameF]: job2, [stageF]: 'open' }, p_client_op: crypto.randomUUID() });

    // ---- user B: picker lists only A's row; update the stage ------------------------------------------------
    await login(bPage, ub.code, ub.password);
    await bPage.goto('/erp');
    await bPage.getByRole('group', { name: M('home.forms') }).getByRole('link', { name: updateName }).click();
    await expect(bPage.getByRole('heading', { name: M('forms.pickRow') })).toBeVisible();
    await expect(bPage.getByRole('link', { name: new RegExp(esc(job1)) })).toBeVisible({ timeout: 15_000 });
    await expect(bPage.getByRole('link', { name: new RegExp(esc(job2)) })).toHaveCount(0);
    await bPage.getByRole('link', { name: new RegExp(esc(job1)) }).click();
    await expect(bPage).toHaveURL(/\?row=/);
    await expect(bPage.getByRole('combobox', { name: /Stage: Open/ })).toBeVisible({ timeout: 15_000 }); // the row is loaded
    await bPage.getByRole('combobox', { name: /Stage/ }).click();
    await bPage.getByRole('option', { name: 'Done' }).click();
    await expect(bPage.getByRole('combobox', { name: /Stage: Done/ })).toBeVisible();
    await bPage.getByRole('button', { name: exact('forms.saveChanges') }).click();
    await expect(bPage.getByRole('status').getByRole('heading', { name: exact('forms.saved') })).toBeVisible({ timeout: 15_000 });
    await expect(bPage.getByRole('link', { name: exact('forms.backToList') }).or(bPage.getByRole('button', { name: exact('forms.backToList') }))).toBeVisible();

    // ---- admin: History says "via form «name»" ---------------------------------------------------------------
    await adminPage.goto(`/erp/t/${T}`);
    await adminPage.getByRole('button', { name: M('edit.openRow', { name: job1 }) }).click();
    await adminPage.getByRole('tab', { name: M('row.tabHistory') }).click();
    await expect(adminPage.getByRole('tabpanel', { name: M('row.tabHistory') })).toContainText(M('row.viaForm', { name: updateName }), { timeout: 15_000 });
    await expect(adminPage.getByRole('tabpanel', { name: M('row.tabHistory') })).toContainText(M('row.viaForm', { name: createName }));
  } finally {
    try { await rpc('app_cleanup_e2e_users'); } catch (e) { console.warn('cleanup users:', (e as Error).message); }
    try { await deleteRoleIfPresent(adminPage, roleId); } catch (e) { console.warn('delete role:', (e as Error).message); }
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch { /* best effort */ }
    await aCtx.close();
    await bCtx.close();
    await adminCtx.close();
  }
});
