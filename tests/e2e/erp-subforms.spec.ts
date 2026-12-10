/**
 * ERP sub-forms (FR-102 g2) on the local :3502 stack. Same set-up and rules as erp-forms.spec.ts (run with
 * E2E_BASE_URL = the stack's APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY empty; `npm run cleanup:e2e` after).
 *
 * The admin makes tables "E2E Customers" / "E2E Contacts" (Current company: single link, its reverse on Customers
 * is "Contact people"), the forms "E2E New contact" and "E2E Add customer" (Contact people with new_form), a
 * customer A holding contact C-taken and a free contact C-free, and role R with `form` on both tables. User (R,
 * phone viewport) fills "Add customer": adds a new contact (required error on an empty draft), picks C-free,
 * submits (Saved + "Also added"); then picks C-taken and is refused with the sentence naming both rows and field.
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
    throw new Error(`erp-subforms.spec: refusing host ${host} (local stack only)`);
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

const exact = (path: string) => new RegExp(`^(${esc(lookup(en, `erp.${path}`))}|${esc(lookup(fa, `erp.${path}`))})$`);

type Row = { id: string; version: number };
test('ERP sub-forms: new linked contact on a form, taken contact refused', async ({ browser }) => {
  test.setTimeout(300_000);
  const tag = String(Date.now() % 1_000_000);
  const moduleName = `E2E subform module ${tag}`;
  const custTable = `E2E Customers ${tag}`;
  const contTable = `E2E Contacts ${tag}`;
  const roleName = `E2E ERP subforms ${tag}`;
  const childForm = `E2E New contact ${tag}`;
  const parentForm = `E2E Add customer ${tag}`;
  const custA = `Customer A ${tag}`;
  const cTaken = `C-taken ${tag}`;
  const cFree = `C-free ${tag}`;
  const newContact = `New contact ${tag}`;
  const newCust = `Customer new ${tag}`;
  const secondContact = `Second contact ${tag}`;
  const secondCust = `Customer second ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const adminCtx = await browser.newContext();
  const adminPage = await adminCtx.newPage();
  await signInAsAdmin(adminCtx, s);
  const uCtx = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const uPage = await uCtx.newPage();
  let roleId: string | null = null;
  let moduleId: string | null = null;
  const find = async (table: string, search: string): Promise<Row[]> =>
    (await rpc('app_erp_rows', { p_table: table, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search, offset: 0, limit: 20 } })).rows;
  const total = async (table: string): Promise<number> =>
    (await rpc('app_erp_rows', { p_table: table, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search: '', offset: 0, limit: 1 } })).total;
  try {
    roleId = await createErpRole(adminPage, roleName);
    const user = await createEmployee(adminPage, { name: 'E2E ERP Subforms', roles: ['employee', roleId] });

    // ---- admin: module, tables, single link (reverse renamed), forms, rows, access ------------------------
    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: moduleName, name_en: moduleName } })).id;
    const CU = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: custTable, name_en: custTable } })).id as string;
    const CO = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: contTable, name_en: contTable } })).id as string;
    await rpc('app_erp_save_field', { p: { table_id: CO, type: 'text', name_fa: 'Mobile', name_en: 'Mobile' } });
    await rpc('app_erp_save_field', { p: { table_id: CO, type: 'link', name_fa: 'Current company', name_en: 'Current company',
      config: { target_table_id: CU, multiple: false } } });
    const co = await rpc('app_erp_table', { p_table: CO });
    const coF = (n: string) => co.fields.find((f: { name_en: string }) => f.name_en === n).id as string;
    const currentF = coF('Current company');
    const revF = co.fields.find((f: { id: string }) => f.id === currentF).config.reverse_field_id as string;
    await rpc('app_erp_save_field', { p: { id: revF, table_id: CU, name_fa: 'Contact people', name_en: 'Contact people' } });
    const cu = await rpc('app_erp_table', { p_table: CU });

    const childId = (await rpc('app_erp_save_form', { p: { table_id: CO, kind: 'create', name_fa: childForm, name_en: childForm,
      items: [{ t: 'field', field_id: co.primary_field_id, required: true }, { t: 'field', field_id: coF('Mobile'), required: false }] } })).id as string;
    await rpc('app_erp_save_form', { p: { table_id: CU, kind: 'create', name_fa: parentForm, name_en: parentForm,
      items: [{ t: 'field', field_id: cu.primary_field_id, required: true }, { t: 'field', field_id: revF, required: false, new_form: childId }] } });
    const parentId = ((await rpc('app_erp_forms', { p_table: CU })) as { id: string; name_en: string }[]).find((f) => f.name_en === parentForm)!.id;

    await rpc('app_erp_create_row', { p_table: CU, p_id: null, p_cells: { [cu.primary_field_id]: custA }, p_client_op: crypto.randomUUID() });
    await rpc('app_erp_create_row', { p_table: CO, p_id: null, p_cells: { [co.primary_field_id]: cTaken }, p_client_op: crypto.randomUUID() });
    await rpc('app_erp_create_row', { p_table: CO, p_id: null, p_cells: { [co.primary_field_id]: cFree }, p_client_op: crypto.randomUUID() });
    const A = (await find(CU, custA))[0];
    const taken = (await find(CO, cTaken))[0];
    const free = (await find(CO, cFree))[0];
    await rpc('app_erp_save_row', { p_row: A.id, p_base_version: A.version, p_schema_version: cu.schema_version,
      p_cells: { [revF]: [taken.id] }, p_client_op: crypto.randomUUID() });
    const roles = [{ role_id: roleId, level: 'form' }];
    await rpc('app_erp_set_access', { p_table: CU, p_rows: roles });
    await rpc('app_erp_set_access', { p_table: CO, p_rows: roles });
    const contactsBefore = await total(CO);

    // ---- user (phone): add a customer with a new contact and a free one ------------------------------------
    await login(uPage, user.code, user.password);
    await uPage.goto(`/erp/f/${parentId}`);
    const nameOf = (scope: Page | ReturnType<Page['getByRole']>) => scope.getByRole('textbox', { name: /Name|نام/ });
    await nameOf(uPage).first().fill(newCust);
    await uPage.getByRole('button', { name: M('forms.addNew', { name: childForm }) }).click();
    const panel = uPage.getByRole('group', { name: childForm });
    await expect(panel).toBeVisible();
    await panel.getByRole('button', { name: exact('forms.newDone') }).click();
    await expect(panel.getByText(M('errors.required'))).toBeVisible();
    // One sub-form at a time: an incomplete one blocks "+ New contact" (owner feedback 2026-12-08).
    await uPage.getByRole('button', { name: M('forms.addNew', { name: childForm }) }).click();
    await expect(uPage.getByRole('group', { name: childForm })).toHaveCount(1);
    await expect(uPage.getByRole('button', { name: new RegExp([en, fa].map((r) => esc(lookup(r, 'erp.forms.newEdit')
      .replace('{name}', lookup(r, 'erp.forms.newUnnamed')))).join('|')) })).toHaveCount(1);
    await nameOf(panel).fill(newContact);
    // Add while the open draft has entries: refused with a sentence, the draft stays (owner 2026-12-09, rule c).
    await uPage.getByRole('button', { name: new RegExp(`Contact people: ${esc(lookup(en, 'erp.links.add'))}|Contact people: ${esc(lookup(fa, 'erp.links.add'))}`) }).click();
    await expect(uPage.getByRole('alert').filter({ hasText: M('forms.finishNewFirst', { name: newContact }) })).toBeVisible();
    await expect(panel).toBeVisible();
    await panel.getByRole('button', { name: exact('forms.newDone') }).click();
    await expect(uPage.getByRole('button', { name: M('forms.newEdit', { name: newContact }) })).toBeVisible();
    // Add while an empty draft is open: the empty draft is dropped and the picker opens.
    await uPage.getByRole('button', { name: M('forms.addNew', { name: childForm }) }).click();
    await expect(uPage.getByRole('group', { name: childForm })).toBeVisible();
    await uPage.getByRole('button', { name: new RegExp(`Contact people: ${esc(lookup(en, 'erp.links.add'))}|Contact people: ${esc(lookup(fa, 'erp.links.add'))}`) }).click();
    await expect(uPage.getByRole('group', { name: childForm })).toHaveCount(0);
    await expect(uPage.getByRole('button', { name: new RegExp([en, fa].map((r) => esc(lookup(r, 'erp.forms.newEdit')
      .replace('{name}', lookup(r, 'erp.forms.newUnnamed')))).join('|')) })).toHaveCount(0);
    await uPage.getByRole('combobox', { name: M('links.search', { table: contTable }) }).last().click();
    await uPage.getByRole('option', { name: cFree }).click();
    await uPage.getByRole('button', { name: exact('links.done') }).click();
    await uPage.getByRole('button', { name: exact('forms.submit') }).click();
    const saved = uPage.getByRole('status');
    await expect(saved.getByRole('heading', { name: exact('forms.saved') })).toBeVisible({ timeout: 20_000 });
    await expect(saved).toContainText(M('forms.alsoAdded', { names: newContact }));

    const made = (await find(CU, newCust))[0];
    const detail = (await rpc('app_erp_row', { p_row: made.id })).row;
    const heldIds = (detail.computed[revF].rows as { id: string }[]).map((r) => r.id).sort();
    const newC = (await find(CO, newContact))[0];
    expect(newC).toBeTruthy();
    expect(heldIds).toEqual([free.id, newC.id].sort());
    const newCDetail = (await rpc('app_erp_row', { p_row: newC.id })).row;
    expect((newCDetail.computed[currentF].rows as { id: string }[]).map((r) => r.id)).toEqual([made.id]);

    // ---- user: a contact that already has a company is refused with both names ------------------------------
    const after1 = await total(CO);
    expect(after1).toBe(contactsBefore + 1);
    await uPage.goto(`/erp/f/${parentId}`);
    await nameOf(uPage).first().fill(secondCust);
    await uPage.getByRole('button', { name: M('forms.addNew', { name: childForm }) }).click();
    const panel2 = uPage.getByRole('group', { name: childForm });
    await nameOf(panel2).fill(secondContact);
    await panel2.getByRole('button', { name: exact('forms.newDone') }).click();
    await uPage.getByRole('button', { name: new RegExp(`Contact people: ${esc(lookup(en, 'erp.links.add'))}|Contact people: ${esc(lookup(fa, 'erp.links.add'))}`) }).click();
    await uPage.getByRole('combobox', { name: M('links.search', { table: contTable }) }).last().click();
    await uPage.getByRole('option', { name: cTaken }).click();
    await uPage.getByRole('button', { name: exact('links.done') }).click();
    await uPage.getByRole('button', { name: exact('forms.submit') }).click();
    await expect(uPage.getByText(M('errors.link_taken', { row: cTaken, holder: custA, field: 'Current company' }))).toBeVisible({ timeout: 20_000 });
    expect(await total(CO)).toBe(after1);
    expect(await find(CU, secondCust)).toHaveLength(0);
  } finally {
    try { await rpc('app_cleanup_e2e_users'); } catch (e) { console.warn('cleanup users:', (e as Error).message); }
    try { await deleteRoleIfPresent(adminPage, roleId); } catch (e) { console.warn('delete role:', (e as Error).message); }
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch { /* best effort */ }
    await uCtx.close();
    await adminCtx.close();
  }
});
