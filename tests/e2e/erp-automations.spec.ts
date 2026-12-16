/**
 * FR-105 §8. Run serially on the local stack with E2E_BASE_URL = APP_ORIGIN,
 * NEXT_PUBLIC_SUPABASE_ANON_KEY='', ERP_ENV_FILE and ERP_BASE_URL set for that stack.
 * Set ERP_SCREENSHOTS to a local scratch directory for the bilingual visual review.
 */
import { test, expect, type Page, type Locator, type BrowserContext } from '@playwright/test';
import { join } from 'node:path';
import { adminSession, APP_ORIGIN, removeTemporaryEmployee, rpcAs, signInAsAdmin, temporaryEmployeeId } from './_erp';
import { createEmployee, login } from './_helpers';
import type { AutomationInput, ErpRow, ErpTable, FieldConfig, FieldType } from '../../lib/erp/types';
import en from '../../messages/en.json';
import fa from '../../messages/fa.json';

const messages = { en: en.erp, fa: fa.erp };
const desktop = { width: 1440, height: 960 };
const phone = { width: 390, height: 844 };
const languages = ['en', 'fa'] as const;
type Language = typeof languages[number];
type Rpc = ReturnType<typeof rpcAs>;
type Account = { role: string; id: string; name: string; code: string; password: string };

async function open(page: Page, lang: Language, path: string) {
  await page.context().addCookies([{ name: 'bj-locale', value: lang, url: APP_ORIGIN }]);
  await page.goto((lang === 'en' ? '/en' : '') + path);
  await expect(page.locator('html')).toHaveAttribute('lang', lang);
  await expect(page.locator('html')).toHaveAttribute('dir', lang === 'fa' ? 'rtl' : 'ltr');
}

// Hold each state while switching viewports. No extra save or assignment to get the second screenshot.
async function inspect(page: Page, lang: Language, surface: string, element: Locator) {
  for (const [size, viewport] of Object.entries({ desktop, phone })) {
    await page.setViewportSize(viewport);
    await expect(element).toBeVisible();
    await expect(page).toHaveTitle(/\S/);
    await expect(page.locator('nextjs-portal [data-nextjs-dialog-overlay]')).toHaveCount(0);
    await element.scrollIntoViewIfNeeded();
    await expect.poll(() => page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth + 1)).toBe(true);
    if (process.env.ERP_SCREENSHOTS) {
      await page.screenshot({ path: join(process.env.ERP_SCREENSHOTS, surface + '-' + lang + '-' + size + '.png'), animations: 'disabled' });
    }
  }
}

async function configure(rpc: Rpc, moduleId: string, bdm: Account, sales: Account, manager: Account) {
  const table = async (name_en: string, name_fa: string): Promise<ErpTable> =>
    rpc('app_erp_save_table', { p: { module_id: moduleId, name_en, name_fa } });
  const field = async (table_id: string, type: FieldType, name_en: string, config?: FieldConfig): Promise<string> =>
    (await rpc('app_erp_save_field', { p: { table_id, name_en, type, config } })).id;
  const options = (...values: string[]) => values.map((label) => ({
    id: label.split(' ')[0].toLowerCase(), name_en: label, name_fa: label, active: true, color: 'blue' as const,
  }));
  const rule = (p: AutomationInput) => rpc('app_erp_save_automation', { p });
  const copy = (field_id: string, from: string) => ({ field_id, from: [{ t: 'field' as const, field_id: from }] });
  const inquiry = await table('Inquiries', 'استعلام‌ها');
  const sale = await table('Sales', 'فروش');
  const offer = await table('Technical offers', 'پیشنهادهای فنی');
  const status = await field(inquiry.id, 'single_select', 'Status', { options: options('Bid', 'No bid') });
  const names = await field(inquiry.id, 'names', 'Sales to create');
  const number = await field(inquiry.id, 'auto_number', 'Record number', { start_number: 8990 });
  const assigned = await field(inquiry.id, 'person', 'Sales admin', { assign: true });
  const customer = await field(inquiry.id, 'text', 'Customer');
  const deadline = await field(inquiry.id, 'date', 'Deadline');
  const decided = await field(inquiry.id, 'date', 'Decision date');
  const actor = await field(inquiry.id, 'person', 'Decided by');
  const stage = await field(sale.id, 'single_select', 'Stage', { options: options('Technical offer', 'Finished') });
  const saleNo = await field(sale.id, 'text', 'Inquiry no.');
  const saleCustomer = await field(sale.id, 'text', 'Customer');
  const due = await field(sale.id, 'date', 'Due');
  const follow = await field(sale.id, 'person', 'Follow-up', { assign: true });
  const charge = await field(sale.id, 'person', 'In charge', { assign: true });
  const working = await field(sale.id, 'person', 'Working on it', { assign: true, multiple: true });
  const back = await field(sale.id, 'link', 'Inquiry', { target_table_id: inquiry.id, multiple: false });
  const revision = await field(offer.id, 'number', 'Revision', { decimals: 0 });
  const offerNo = await field(offer.id, 'text', 'Inquiry no.');
  const team = await field(offer.id, 'person', 'Assigned', { multiple: true, assign: true });
  const parent = await field(offer.id, 'link', 'Sale', { target_table_id: sale.id, multiple: false });

  await rule({ table_id: inquiry.id, kind: 'create', name_en: 'Bid to Sales', trigger: { field_id: status, values: ['bid'] },
    action: { target_table_id: sale.id, link_field_id: back, names_field_id: names, fills: [
      copy(saleNo, number), copy(saleCustomer, customer), copy(due, deadline), copy(follow, assigned),
      { field_id: charge, from: [{ t: 'fixed', value: manager.id }] },
    ] } });
  await rule({ table_id: inquiry.id, kind: 'fill', name_en: 'Decision', trigger: { field_id: status, values: ['bid', 'no'] },
    action: { fills: [{ field_id: decided, from: [{ t: 'today' }] }, { field_id: actor, from: [{ t: 'actor' }] }] } });
  await rule({ table_id: sale.id, kind: 'create', name_en: 'Technical offer', trigger: { field_id: stage, values: ['technical'] },
    action: { target_table_id: offer.id, link_field_id: parent, fills: [
      copy(offerNo, saleNo), { field_id: revision, from: [{ t: 'fixed', value: 0 }] },
      { field_id: team, from: [{ t: 'fixed', value: manager.id }, { t: 'field', field_id: working }] },
    ] } });
  await rpc('app_erp_save_table_work', { p_table: sale.id, p: {
    finished: { field_id: stage, options: ['finished'] }, reminders: [{ field_id: due, days: 3 }],
  } });

  const form = async (kind: 'create' | 'update', name_en: string, fields: string[]): Promise<string> =>
    (await rpc('app_erp_save_form', { p: { table_id: inquiry.id, kind, name_en,
      items: fields.map((field_id) => ({ t: 'field', field_id, required: field_id === inquiry.primary_field_id })),
    } })).id;
  const create = await form('create', 'New Inquiry', [inquiry.primary_field_id, customer, assigned]);
  const update = await form('update', 'Decide Inquiry', [names, status]);
  await rpc('app_erp_set_access', { p_table: inquiry.id, p_rows: [
    { role_id: bdm.role, level: 'edit' }, { role_id: sales.role, level: 'form' },
  ] });
  await rpc('app_erp_set_form_access', { p_form: create, p_restricted: true, p_roles: [bdm.role] });
  for (const p_table of [sale.id, offer.id]) {
    await rpc('app_erp_set_access', { p_table, p_rows: [
      { role_id: manager.role, level: 'edit' }, { role_id: sales.role, level: 'form' },
    ] });
  }
  return { inquiry, sale, offer, status, names, assigned, deadline, decided, actor, stage, saleNo, saleCustomer, due,
    follow, charge, back, revision, offerNo, team, parent, update };
}

async function selectInGrid(page: Page, row: string, field: string, option: string) {
  const cell = page.locator('[data-cell="' + row + '|' + field + '"]');
  await cell.dblclick();
  await cell.getByRole('combobox').click();
  await page.getByRole('option', { name: option, exact: true }).click();
  return cell;
}

test('ERP: restricted New Inquiry, cancel and confirm Bid, add one sale, revision 0, assigned work', async ({ browser }) => {
  test.setTimeout(420_000);
  const tag = String(Date.now() % 10_000_000);
  const session = await adminSession();
  const rpc = rpcAs(session);
  const errors: string[] = [];
  const contexts: BrowserContext[] = [];
  const newPage = async () => {
    const ctx = await browser.newContext({ viewport: desktop });
    contexts.push(ctx);
    const page = await ctx.newPage();
    page.on('pageerror', (error) => errors.push(error.message));
    page.on('console', (m) => {
      // Chromium reports this browser policy on the plain-HTTP LAN test stack on every navigation.
      if (APP_ORIGIN.startsWith('http://') && m.text().startsWith('The Cross-Origin-Opener-Policy header has been ignored, because the URL')) return;
      if (m.type() === 'error') errors.push(m.text());
      if (m.type() === 'warning') console.warn(m.text());
    });
    return page;
  };
  const admin = await newPage();
  await signInAsAdmin(admin.context(), session);
  const roles: string[] = [];
  const users: { name: string; code: string }[] = [];
  const employee = async (title: string): Promise<Account> => {
    const name = 'E2E ' + title + ' ' + tag;
    const role: string = await rpc('app_save_role', { p_id: null, p_name: name, p_permissions: { erp: 'read' } });
    roles.push(role);
    const account = await createEmployee(admin, { name, roles: ['employee', role] });
    users.push({ name, code: account.code });
    return { ...account, name, role, id: temporaryEmployeeId(account.code, name) };
  };
  const rows = async (p_table: string): Promise<ErpRow[]> =>
    (await rpc('app_erp_rows', { p_table, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search: '', offset: 0, limit: 20 } })).rows;
  let moduleId: string | undefined;
  try {
    const bdm = await employee('BDM');
    const sales = await employee('Sales admin');
    const manager = await employee('Engineer manager');
    const fixture = await rpc('app_erp_save_module', { p: { name_en: 'E2E Automations ' + tag } });
    moduleId = fixture.id;
    const f = await configure(rpc, fixture.id, bdm, sales, manager);

    for (const lang of languages) {
      const t = messages[lang];
      await admin.setViewportSize(desktop);
      await open(admin, lang, '/erp/t/' + f.inquiry.id);
      await admin.getByRole('button', { name: t.build.tableMenu }).click();
      await admin.getByRole('menuitem', { name: t.auto.menu }).click();
      await admin.getByRole('button', { name: t.auto.editFor.replace('{name}', 'Bid to Sales') }).click();
      const editor = admin.getByRole('dialog', { name: t.auto.edit });
      await expect(editor.getByLabel(t.auto.linkField)).toHaveValue(f.back);
      await expect(editor.getByLabel(t.auto.namesField)).toHaveValue(f.names);
      await expect(editor.getByRole('checkbox', { name: t.auto.ask })).toBeChecked();
      await inspect(admin, lang, 'rule', editor);
    }

    const bdmPage = await newPage();
    await login(bdmPage, bdm.code, bdm.password);
    await open(bdmPage, 'en', '/erp');
    await bdmPage.getByRole('link', { name: 'New Inquiry' }).click();
    await bdmPage.getByRole('textbox', { name: 'Name', exact: true }).fill('Pars Refinery');
    await bdmPage.getByRole('textbox', { name: 'Customer' }).fill('Pars');
    await bdmPage.getByRole('combobox', { name: 'Sales admin' }).click();
    await bdmPage.getByRole('combobox', { name: en.erp.grid.searchPeople }).fill(sales.name);
    await bdmPage.getByRole('option', { name: sales.name }).click();
    await bdmPage.getByRole('button', { name: en.erp.forms.submit, exact: true }).click();
    await expect(bdmPage.getByRole('status').getByRole('heading', { name: en.erp.forms.saved })).toBeVisible();
    const [source] = await rows(f.inquiry.id);
    expect(source.auto_no).toBe(8990);
    expect(source.cells[f.assigned]).toBe(sales.id);
    // A fixed past deadline makes the badge deterministic, including across Tehran midnight.
    const table = await rpc('app_erp_table', { p_table: f.inquiry.id });
    await rpc('app_erp_save_row', { p_row: source.id, p_base_version: source.version, p_schema_version: table.schema_version,
      p_cells: { [f.deadline]: '2025-01-02' }, p_client_op: crypto.randomUUID() });

    await bdmPage.goto('/en/erp/t/' + f.inquiry.id);
    const statusCell = await selectInGrid(bdmPage, source.id, f.status, 'Bid');
    await expect(bdmPage.getByRole('dialog')).toContainText('Pars Refinery');
    await bdmPage.getByRole('dialog').getByRole('button', { name: en.erp.common.cancel }).click();
    await expect(statusCell).not.toContainText('Bid');
    expect((await rows(f.inquiry.id))[0].cells[f.status]).toBeUndefined();
    expect(await rows(f.sale.id)).toHaveLength(0);

    const page = await newPage();
    await login(page, sales.code, sales.password);
    await open(page, 'en', '/erp');
    await expect(page.getByRole('link', { name: 'Decide Inquiry' })).toBeVisible();
    await expect(page.getByRole('link', { name: 'New Inquiry' })).toHaveCount(0);
    const updatePath = '/erp/f/' + f.update + '?row=' + source.id;
    const dialog = page.getByRole('dialog');
    const names = ['Pars pumps', 'Pars valves', 'Pars spares'];
    for (const lang of languages) {
      const t = messages[lang];
      await open(page, lang, updatePath);
      const addName = page.getByRole('button', { name: t.names.add });
      await addName.click();
      const boxes = page.getByRole('textbox');
      await boxes.first().fill(names[0]);
      await boxes.first().press('Enter');
      await boxes.nth(1).fill(names[1]);
      await page.getByRole('combobox', { name: 'Status' }).click();
      await page.getByRole('option', { name: 'Bid', exact: true }).click();
      const submit = page.getByRole('button', { name: t.forms.saveChanges, exact: true });
      await submit.click();
      await expect(dialog.getByRole('listitem')).toHaveText(names.slice(0, 2));
      await expect(dialog).toContainText(lang === 'en' ? '#8990' : '۸۹۹۰');
      const cancel = dialog.getByRole('button', { name: t.common.cancel, exact: true });
      await expect(cancel).toBeFocused();
      await inspect(page, lang, 'confirm', dialog);
      await cancel.click();
      await expect(boxes.nth(1)).toHaveValue(names[1]);
      await expect(page.getByRole('combobox', { name: 'Status: Bid' })).toBeVisible();
      expect((await rows(f.inquiry.id))[0].cells[f.actor]).toBeUndefined();
      expect(await rows(f.sale.id)).toHaveLength(0);
    }
    await page.getByRole('button', { name: fa.erp.forms.saveChanges, exact: true }).click();
    await dialog.getByRole('button', { name: 'ایجاد ۲ مورد' }).click();
    await expect(page.getByRole('status').getByRole('listitem')).toHaveText(names.slice(0, 2));
    expect(await rows(f.sale.id)).toHaveLength(2);
    expect((await rows(f.inquiry.id))[0].cells).toMatchObject({ [f.actor]: sales.id, [f.decided]: expect.any(String) });

    await open(page, 'en', updatePath);
    await expect(page.getByRole('textbox').first()).toHaveValue(names[0]);
    await expect(page.getByRole('textbox').first()).not.toBeEditable();
    await page.getByRole('button', { name: en.erp.names.add }).click();
    await page.getByRole('textbox').nth(2).fill(names[2]);
    await page.getByRole('button', { name: en.erp.forms.saveChanges, exact: true }).click();
    await expect(dialog.getByRole('listitem')).toHaveText([names[2]]);
    await dialog.getByRole('button', { name: 'Create 1 entry' }).click();
    await expect(page.getByRole('status').getByRole('listitem')).toHaveText([names[2]]);
    const salesRows = await rows(f.sale.id);
    expect(salesRows.map((r) => r.cells[f.sale.primary_field_id]).sort()).toEqual([...names].sort());
    for (const row of salesRows) {
      expect(row.cells).toMatchObject({ [f.saleNo]: '8990', [f.saleCustomer]: 'Pars', [f.follow]: sales.id,
        [f.charge]: manager.id, [f.due]: '2025-01-02' });
      expect(row.computed?.[f.back]).toMatchObject({ rows: [{ id: source.id }] });
    }

    await admin.setViewportSize(desktop);
    await open(admin, 'en', '/erp/t/' + f.sale.id);
    const first = salesRows.find((r) => r.cells[f.sale.primary_field_id] === names[0])!;
    await expect(admin.locator('[data-cell="' + first.id + '|' + f.saleNo + '"]')).toHaveText('8990');
    await selectInGrid(admin, first.id, f.stage, 'Technical offer');
    await admin.getByRole('dialog').getByRole('button', { name: 'Create 1 entry' }).click();
    await expect.poll(async () => (await rows(f.offer.id)).length).toBe(1);
    const [offer] = await rows(f.offer.id);
    expect(offer.cells).toMatchObject({ [f.revision]: 0, [f.offerNo]: '8990', [f.team]: [manager.id] });
    expect(offer.computed?.[f.parent]).toMatchObject({ rows: [{ id: first.id }] });

    const managerPage = await newPage();
    await login(managerPage, manager.code, manager.password);
    for (const lang of languages) {
      await open(managerPage, lang, '/home');
      const tile = managerPage.getByTestId('home-erp-work');
      await expect(tile).toContainText(lang === 'en' ? '4 new items' : '۴ مورد جدید');
      await expect(tile).toContainText(lang === 'en' ? '3 overdue' : '۳ عقب‌افتاده');
      await inspect(managerPage, lang, 'tile', tile);
      await tile.click();
      await expect(managerPage).toHaveURL(/\/erp$/);
      const list = managerPage.getByRole('region', { name: messages[lang].work.title });
      await expect(list.getByRole('link')).toHaveCount(4);
      await expect(list.getByText(messages[lang].work.overdue, { exact: true })).toHaveCount(3);
      await expect(list.getByText(messages[lang].work.new, { exact: true })).toHaveCount(4);
      for (const name of names) await expect(list).toContainText(name);
      await inspect(managerPage, lang, 'work', list);
    }
    const seen = managerPage.waitForResponse((r) => r.request().method() === 'POST' && r.url().includes('/erp/t/' + f.offer.id) && !!r.request().headers()['next-action']);
    await managerPage.locator('a[href$="?row=' + offer.id + '"]').click();
    await expect(managerPage).toHaveURL(new RegExp('row=' + offer.id));
    await expect(managerPage.getByRole('dialog')).toContainText('Revision');
    await seen;
    await expect(async () => {
      await managerPage.goto('/home');
      await expect(managerPage.getByTestId('home-erp-work')).toContainText('۳ مورد جدید', { timeout: 2000 });
    }).toPass({ timeout: 15000 });
    expect(errors).toEqual([]);
  } finally {
    await Promise.all(contexts.map((ctx) => ctx.close()));
    const cleanups = [];
    if (moduleId) cleanups.push(rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }));
    for (const { code, name } of users) cleanups.push(removeTemporaryEmployee(code, name));
    const done = await Promise.allSettled(cleanups);
    const rolesDone = await Promise.allSettled(roles.map((p_id) => rpc('app_delete_role', { p_id })));
    const failed = [...done, ...rolesDone].filter((r) => r.status === 'rejected');
    expect.soft(failed, 'All ERP fixture users, roles and the temporary module cleaned up').toEqual([]);
  }
});
