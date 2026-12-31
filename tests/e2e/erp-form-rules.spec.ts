/** Run serially with the disposable ERP sandbox. See tests/e2e/_erp.ts.
 *
 * FR-107. The admin gives a form field "Show only when Bond is ticked" in the builder; the create form hides and shows
 * it; on the update form unticking Bond asks, No keeps everything, Yes clears both fields in the saved row. A currency
 * that follows another by a percent shows its own rate, and the form shows it as today's rate with no rate box.
 * Unnamed views are called by their type, numbered from the second.
 */
import { test, expect, type Page } from '@playwright/test';
import { adminSession, rpcAs, signInAsAdmin } from './_erp';
import en from '../../messages/en.json';
import fa from '../../messages/fa.json';

const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
function M(path: string, vars: Record<string, string> = {}): RegExp {
  const one = (root: unknown) => {
    let v: unknown = root;
    for (const k of `erp.${path}`.split('.')) v = (v as Record<string, unknown>)[k];
    let s = v as string;
    for (const [k, x] of Object.entries(vars)) s = s.split(`{${k}}`).join(x);
    return esc(s);
  };
  return new RegExp(`^(${one(en)}|${one(fa)})$`);
}
const dialog = (page: Page) => page.getByRole('dialog');

test('ERP forms: show only when; percent rate; unnamed views', async ({ browser }) => {
  test.setTimeout(240_000);
  const tag = String(Date.now() % 1_000_000);
  const s = await adminSession();
  const rpc = rpcAs(s);
  const ctx = await browser.newContext();
  await ctx.addCookies([{ name: 'bj-locale', value: 'en', url: 'http://127.0.0.1:3515' }]);
  const page = await ctx.newPage();
  await signInAsAdmin(ctx, s);

  // ---- a table, a base currency and one that follows it ---------------------------------------------------
  const mod = (await rpc('app_erp_save_module', { p: { name_en: `E2E rules ${tag}` } })).id;
  const T = (await rpc('app_erp_save_table', { p: { module_id: mod, name_en: `E2E Bids ${tag}` } })).id as string;
  const add = (name_en: string, type: string, config = {}) => rpc('app_erp_save_field', { p: { table_id: T, type, name_en, config } });
  await add('Bond', 'checkbox');
  await add('Amount', 'number');
  await add('Days', 'number');
  await add('Money', 'currency');
  const table = await rpc('app_erp_table', { p_table: T });
  const fid = (n: string) => table.fields.find((f: { name_en: string }) => f.name_en === n).id as string;
  const code = (c: string) => c + String.fromCharCode(65 + (Number(tag) % 26), 65 + (Math.floor(Number(tag) / 26) % 26));
  const base = await rpc('app_erp_save_currency', { p: { iso_code: code('X'), name_fa: `Base ${tag}`, name_en: `Base ${tag}`, decimals: 2, general_rate: '1000000' } });
  await rpc('app_erp_save_currency', { p: { iso_code: code('Y'), name_fa: `Follow ${tag}`, name_en: `Follow ${tag}`, decimals: 2,
    rate_source: 'percent', rate_base_id: base.id, rate_percent: '-30' } });

  // Through the API, where an UPDATE without WHERE is refused (unlike in the SQL tests' sessions).
  const usd = await rpc('app_erp_save_currency', { p: { iso_code: 'USD', name_fa: `Market ${tag}`, name_en: `Market ${tag}`, decimals: 2, rate_source: 'market' } });
  expect(usd).toMatchObject({ rate_source: 'market', rate_waiting: true });
  await rpc('app_erp_retire_currency', { p_id: usd.id, p_active: false });
  await rpc('app_erp_retire_currency', { p_id: usd.id, p_active: true });

  // ---- builder: the rule is set on screen -------------------------------------------------------------------
  const item = (n: string) => ({ t: 'field', field_id: fid(n), required: n === 'Amount' });
  const primary = { t: 'field', field_id: table.primary_field_id, required: true };
  const saveForm = (kind: string, name_en: string) => rpc('app_erp_save_form', { p: { table_id: T, kind, name_en,
    items: [primary, ...['Bond', 'Amount', 'Days', 'Money'].map(item)] } });
  const create = (await saveForm('create', `Add ${tag}`)).id as string;
  const update = (await saveForm('update', `Change ${tag}`)).id as string;
  for (const f of [create, update]) {
    await page.goto(`/erp/forms/${f}/edit`);
    for (const n of ['Amount', 'Days']) {
      await page.locator('li button[aria-expanded]', { hasText: n }).first().click();
      await page.getByRole('combobox', { name: M('formsUi.showWhen') }).selectOption(fid('Bond'));
    }
    await expect(page.getByText(M('formsUi.tagTicked', { field: 'Bond' }))).toHaveCount(4); // two rows, two in the preview
    await page.getByRole('button', { name: M('common.save') }).click();
    await expect(dialog(page).getByRole('heading', { name: M('forms.savedTitle') })).toBeVisible({ timeout: 15_000 });
  }

  // ---- create: hidden and required does not block; ticking shows; today's rate, no rate box ---------------------
  await page.goto(`/erp/f/${create}`);
  await expect(page.getByRole('checkbox', { name: 'Bond' })).toBeVisible();
  await expect(page.getByRole('textbox', { name: 'Amount' })).toHaveCount(0);
  await page.getByRole('textbox', { name: /Name|نام/ }).first().fill(`Bid ${tag}`);
  await page.getByRole('checkbox', { name: 'Bond' }).check();
  await page.getByRole('textbox', { name: 'Amount' }).fill('500');
  await page.getByRole('textbox', { name: 'Days' }).fill('90');
  await page.getByRole('combobox', { name: /^Money/ }).click();
  await page.getByRole('option', { name: `Follow ${tag}` }).click();
  await expect(page.getByText(M('forms.todayRate', { rate: '700,000' }))).toBeVisible();
  await expect(page.getByRole('textbox', { name: M('edit.dealRate') })).toHaveCount(0);
  await page.getByRole('button', { name: M('forms.submit') }).click();
  await expect(page.getByRole('heading', { name: M('formsUi.savedCreate') })).toBeVisible({ timeout: 15_000 });
  const rows = async () => (await rpc('app_erp_rows', { p_table: T, p_query: { sort: [], filter: { mode: 'and', conds: [] }, search: '', offset: 0, limit: 10 } })).rows;
  const [row] = await rows();
  expect(row.cells).toMatchObject({ [fid('Bond')]: true, [fid('Amount')]: 500, [fid('Days')]: 90, [fid('Money')]: { r: null } });

  // ---- update: No keeps, Yes clears -----------------------------------------------------------------------------
  await page.goto(`/erp/f/${update}?row=${row.id}`);
  const bond = page.getByRole('checkbox', { name: 'Bond' });
  const question = page.getByRole('dialog', { name: M('forms.clearBox', { field: 'Bond', names: 'Amount and Days' }) });
  await expect(bond).toBeChecked({ timeout: 15_000 });
  await bond.click();
  await expect(question).toBeVisible();
  await question.getByRole('button', { name: M('common.no') }).click();
  await expect(bond).toBeChecked();
  await expect(page.getByRole('textbox', { name: 'Amount' })).toHaveValue('500');
  await bond.click();
  await question.getByRole('button', { name: M('common.yes') }).click();
  await expect(bond).not.toBeChecked();
  await expect(page.getByRole('textbox', { name: 'Amount' })).toHaveCount(0);
  await page.getByRole('button', { name: M('forms.saveChanges') }).click();
  await expect(page.getByRole('heading', { name: M('formsUi.savedUpdate') })).toBeVisible({ timeout: 15_000 });
  const cells = (await rows())[0].cells;
  for (const n of ['Bond', 'Amount', 'Days']) expect(cells[fid(n)] ?? null).toBeNull();
  expect(cells[fid('Money')]).toBeTruthy();

  // ---- Settings: the percent row with its tag ---------------------------------------------------------------------
  await page.goto('/erp/settings');
  const line = page.getByRole('row', { name: new RegExp(`Follow ${tag}`) });
  await expect(line).toContainText('700,000');
  await expect(line).toContainText(`Base ${tag}`);
  await expect(line).toContainText('30');

  // ---- views without a name -----------------------------------------------------------------------------------------
  for (let i = 0; i < 2; i++) {
    await rpc('app_erp_save_view', { p: { table_id: T, shared: true, config: { kind: 'group', group: fid('Bond') } } });
  }
  await page.goto(`/erp/t/${T}`);
  const views = page.getByRole('complementary', { name: M('views.views') });
  await expect(views.getByRole('button', { name: M('views.kindGroup') })).toBeVisible({ timeout: 15_000 });
  await expect(views.getByRole('button', { name: 'Grouped 2', exact: true })).toBeVisible();
  await ctx.close();
});
