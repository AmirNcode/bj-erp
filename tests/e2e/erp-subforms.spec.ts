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
import { test, expect, type Page } from '@playwright/test';
import { adminSession, rpcAs, signInAsAdmin } from './_erp';
import { createEmployee, login } from './_helpers';
import { deleteRoleIfPresent } from './_sales';
import en from '../../messages/en.json';
import fa from '../../messages/fa.json';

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
    // One sub-form at a time: "+ New contact" does nothing while one is open, and no chip shows before Done (owner 2026-12-14).
    await uPage.getByRole('button', { name: M('forms.addNew', { name: childForm }) }).click({ force: true });
    await expect(uPage.getByRole('group', { name: childForm })).toHaveCount(1);
    const unnamedChip = uPage.getByRole('button', { name: new RegExp([en, fa].map((r) => esc(lookup(r, 'erp.forms.newEdit')
      .replace('{name}', lookup(r, 'erp.forms.newUnnamed')))).join('|')) });
    await expect(unnamedChip).toHaveCount(0);
    await nameOf(panel).fill(newContact);
    await panel.getByRole('button', { name: exact('forms.newDone') }).click();
    await expect(uPage.getByRole('button', { name: M('forms.newEdit', { name: newContact }) })).toBeVisible();
    // Add existing while a sub-form is open: the sub-form stays; left empty, it is ignored on Submit.
    await uPage.getByRole('button', { name: M('forms.addNew', { name: childForm }) }).click();
    await expect(uPage.getByRole('group', { name: childForm })).toBeVisible();
    await uPage.getByRole('button', { name: new RegExp(`Contact people: ${esc(lookup(en, 'erp.links.add'))}|Contact people: ${esc(lookup(fa, 'erp.links.add'))}`) }).click();
    await uPage.getByRole('combobox', { name: M('links.search', { table: contTable }) }).last().click();
    await uPage.getByRole('option', { name: cFree }).click();
    await uPage.getByRole('button', { name: exact('links.done') }).last().click();
    await uPage.getByRole('button', { name: exact('forms.submit') }).click();
    const saved = uPage.getByRole('status');
    await expect(saved.getByRole('heading', { name: exact('formsUi.savedCreate') })).toBeVisible({ timeout: 20_000 });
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
    await uPage.getByRole('button', { name: exact('links.done') }).last().click();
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
