/** Run serially with the disposable ERP sandbox. See tests/e2e/_erp.ts.
 *
 * The admin makes the table "E2E Field types" with an Auto-number column, then in the grid: adds an Email column
 * through the type picker, types a bad address (error naming the column) and a good one (mailto link), adds a
 * Rating column and picks star 4, shows the automatic "Created by" column (the admin's name), and sets the
 * Auto-number Next number to 8100 (a new row gets it) and then 8000 (refused, naming 8100).
 */
import { test, expect, type Page } from '@playwright/test';
import { adminSession, rpcAs, signInAsAdmin, localAdminName } from './_erp';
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


const grid = (page: Page) => page.getByRole('grid');
const rowOf = (page: Page, name: string) => grid(page).getByRole('row').filter({ hasText: name });
const dialog = (page: Page) => page.getByRole('dialog');
const PERSIAN = '۰۱۲۳۴۵۶۷۸۹';
const fa$ = (s: string) => s.replace(/\d/g, (d) => PERSIAN[Number(d)]);

/** The message with `{max}`-like numbers matched with or without a thousands separator, in either language. */
function Mnum(path: string, vars: Record<string, string>, nums: Record<string, number>): RegExp {
  const one = (root: unknown, persian: boolean) => {
    let s = esc(lookup(root, `erp.${path}`));
    for (const [k, v] of Object.entries(vars)) s = s.split(`\\{${k}\\}`).join(esc(v));
    for (const [k, n] of Object.entries(nums)) {
      const d = String(n);
      const a = persian ? fa$(d) : d;
      const sep = persian ? '[٬,]?' : ',?';
      s = s.split(`\\{${k}\\}`).join(a.length > 3 ? `${a.slice(0, -3)}${sep}${a.slice(-3)}` : a);
    }
    return s;
  };
  return new RegExp(`${one(en, false)}|${one(fa, true)}`);
}

test('ERP field types: email, rating, created by, next number', async ({ browser }) => {
  test.setTimeout(300_000);
  const tag = String(Date.now() % 1_000_000);
  const moduleName = `E2E types module ${tag}`;
  const tableName = `E2E Field types ${tag}`;
  const mailCol = `Mail ${tag}`;
  const starCol = `Stars ${tag}`;
  const noCol = `No ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const ctx = await browser.newContext();
  const page = await ctx.newPage();
  await signInAsAdmin(ctx, s);
  let moduleId: string | null = null;
  const adminName = localAdminName();
  try {
    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: moduleName, name_en: moduleName } })).id;
    const tableId = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: tableName, name_en: tableName } })).id as string;
    await rpc('app_erp_save_field', { p: { table_id: tableId, type: 'auto_number', name_fa: noCol, name_en: noCol } });
    await page.goto(`/erp/t/${tableId}`);

    // ---- Email column through the picker --------------------------------------------------------------
    const addField = async (name: string, search: string) => {
      await page.getByRole('button', { name: M('grid.addColumn') }).first().click();
      const dlg = dialog(page);
      await dlg.getByLabel(M('common.nameFa')).fill(name);
      await dlg.getByLabel(M('common.nameEn')).fill(name);
      await dlg.getByRole('combobox', { name: M('build.fieldType') }).click();
      // The list sits outside the dialog: the mouse wheel must still scroll it (dialog scroll lock).
      const list = page.getByRole('listbox', { name: M('build.fieldType') });
      await list.hover();
      await page.mouse.wheel(0, 400);
      await expect.poll(() => list.evaluate((el) => el.scrollTop)).toBeGreaterThan(0);
      await page.getByRole('searchbox', { name: M('build.searchTypes') }).fill(search);
      await page.getByRole('searchbox', { name: M('build.searchTypes') }).press('Enter');
      await dlg.getByRole('button', { name: M('common.save') }).click();
      await expect(dlg).toBeHidden();
    };
    await addField(mailCol, 'mail');
    await addField(starCol, 'rating');

    // a row; columns: primary 0, number 1, email 2, rating 3
    const r1 = `Row one ${tag}`;
    await page.getByRole('button', { name: M('grid.newRecord') }).first().click();
    const first = page.getByRole('dialog').getByRole('textbox').first();
    await first.fill(r1);
    await page.getByRole('dialog').getByRole('button', { name: M('newRecord.create') }).click();
    await expect(rowOf(page, r1)).toBeVisible();

    const mailCell = rowOf(page, r1).locator('[data-cell]').nth(2);
    await mailCell.dblclick();
    const mailInput = mailCell.locator('input').first();
    await mailInput.fill('ali@');
    await mailInput.press('Enter');
    await expect(mailCell.getByRole('alert')).toHaveText(M('errors.bad_email', { field: mailCol }));
    await mailInput.fill('ali@example.com');
    await mailInput.press('Enter');
    await expect(rowOf(page, r1).locator('a[href="mailto:ali@example.com"]')).toBeVisible();

    // ---- Rating --------------------------------------------------------------------------------------
    const starCell = rowOf(page, r1).locator('[data-cell]').nth(3);
    await starCell.dblclick();
    await starCell.getByRole('button', { name: new RegExp(`^(4 of 5|${fa$('4')} از ${fa$('5')})$`) }).click();
    await expect(starCell.getByRole('img', { name: new RegExp(`^(4 of 5|${fa$('4')} از ${fa$('5')})$`) })).toBeVisible();

    // ---- Created by (automatic, hidden until shown) ---------------------------------------------------
    await expect(rowOf(page, r1)).not.toContainText(adminName);
    await page.getByRole('button', { name: M('grid.manage') }).first().click();
    await page.getByRole('checkbox', { name: M('types.created_by') }).check();
    await page.getByRole('button', { name: M('views.apply') }).click();
    await expect(rowOf(page, r1)).toContainText(adminName);

    // ---- Next number ---------------------------------------------------------------------------------
    const openNoSettings = async () => {
      await page.getByRole('button', { name: M('build.columnMenu', { name: noCol }) }).click();
      await page.getByRole('menuitem', { name: M('build.editSettings') }).click();
    };
    await openNoSettings();
    let dlg = dialog(page);
    await dlg.getByLabel(M('build.nextNumber')).fill('8100');
    await dlg.getByRole('button', { name: M('common.save') }).click();
    await expect(dlg).toBeHidden();
    const r2 = `Row two ${tag}`;
    await page.getByRole('button', { name: M('grid.newRecord') }).first().click();
    const second = page.getByRole('dialog').getByRole('textbox').first();
    await second.fill(r2);
    await page.getByRole('dialog').getByRole('button', { name: M('newRecord.create') }).click();
    await expect(rowOf(page, r2)).toBeVisible();
    await expect(rowOf(page, r2).locator('[data-cell]').nth(2)).toHaveText(/8,?100|۸٬?۱۰۰/);

    await openNoSettings();
    dlg = dialog(page);
    await dlg.getByLabel(M('build.nextNumber')).fill('8000');
    await dlg.getByRole('button', { name: M('common.save') }).click();
    await expect(dlg.getByText(Mnum('errors.next_number_low', {}, { max: 8100 }))).toBeVisible();
  } finally {
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch { /* best effort */ }
    await ctx.close();
  }
});
