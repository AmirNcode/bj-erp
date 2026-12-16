/**
 * ERP Province / City, defaults and phone dashes (FR-104) on the local :3502 stack. Same set-up as
 * erp-field-types.spec.ts (E2E_BASE_URL = the stack's APP_ORIGIN, NEXT_PUBLIC_SUPABASE_ANON_KEY empty;
 * `npm run cleanup:e2e` after).
 *
 * The admin makes a table, adds a Province and a City field in the builder (the City follows the Province),
 * then a list with a default and a phone field. A form row saves with the default and a dashed phone; in the
 * grid, changing the province clears the city. Settings › Cities adds a city and hides it.
 */
import { test, expect, type Page } from '@playwright/test';
import { adminSession, rpcAs, signInAsAdmin } from './_erp';
import en from '../../messages/en.json';
import fa from '../../messages/fa.json';

function lookup(root: unknown, path: string): string {
  let v = root as Record<string, unknown> | string;
  for (const k of path.split('.')) v = (v as Record<string, unknown>)[k] as Record<string, unknown> | string;
  return v as string;
}
const esc = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
function M(path: string): RegExp {
  return new RegExp(`${esc(lookup(en, `erp.${path}`))}|${esc(lookup(fa, `erp.${path}`))}`);
}

const grid = (page: Page) => page.getByRole('grid');
const dialog = (page: Page) => page.getByRole('dialog');

test('ERP places: province, city, defaults, phone dashes, Settings › Cities', async ({ browser }) => {
  test.setTimeout(120_000);
  const tag = String(Date.now() % 1_000_000);
  const tableName = `E2E Places ${tag}`;
  const s = await adminSession();
  const rpc = rpcAs(s);
  const ctx = await browser.newContext();
  const page = await ctx.newPage();
  await signInAsAdmin(ctx, s);
  let moduleId: string | null = null;
  try {
    moduleId = (await rpc('app_erp_save_module', { p: { name_fa: `E2E places module ${tag}`, name_en: `E2E places module ${tag}` } })).id;
    const tableId = (await rpc('app_erp_save_table', { p: { module_id: moduleId, name_fa: tableName, name_en: tableName } })).id as string;
    await page.goto(`/erp/t/${tableId}`);

    // ---- Province and City through the builder --------------------------------------------------------
    const addField = async (name: string, search: string, extra?: (d: ReturnType<typeof dialog>) => Promise<void>) => {
      await page.getByRole('button', { name: M('build.addField') }).first().click();
      const dlg = dialog(page);
      await dlg.getByLabel(M('common.nameFa')).fill(name);
      await dlg.getByLabel(M('common.nameEn')).fill(name);
      await dlg.getByRole('combobox', { name: M('build.fieldType') }).click();
      await page.getByRole('searchbox', { name: M('build.searchTypes') }).fill(search);
      await page.getByRole('searchbox', { name: M('build.searchTypes') }).press('Enter');
      await extra?.(dlg);
      await dlg.getByRole('button', { name: M('common.save') }).click();
      await expect(dlg).toBeHidden();
    };
    const provCol = `Prov ${tag}`;
    const cityCol = `City ${tag}`;
    await addField(provCol, 'province');
    // The City dialog preselects the only Province field.
    await addField(cityCol, 'city');

    // A list with a default and a phone: through the API (the dialogs are covered by the unit tests).
    const optId = '11111111-1111-4111-8111-111111111111';
    const listCol = `Status ${tag}`;
    const phoneCol = `Phone ${tag}`;
    const list = await rpc('app_erp_save_field', { p: {
      table_id: tableId, type: 'single_select', name_fa: listCol, name_en: listCol,
      config: { options: [{ id: optId, name_fa: 'New', name_en: 'New', color: 'gray', active: true }], default: optId },
    } });
    await rpc('app_erp_save_field', { p: { table_id: tableId, type: 'phone', name_fa: phoneCol, name_en: phoneCol } });
    const t = await rpc('app_erp_table', { p_table: tableId });
    const fields = t.fields as { id: string; name_en: string }[];
    const prov = fields.find((x) => x.name_en === provCol)!;
    const city = fields.find((x) => x.name_en === cityCol)!;

    // ---- A form row: default applied, phone dashed ----------------------------------------------------
    const form = await rpc('app_erp_save_form', { p: {
      table_id: tableId, kind: 'create', name_fa: `Form ${tag}`, name_en: `Form ${tag}`,
      items: [prov.id, city.id, list.id, fields.find((x) => x.name_en === phoneCol)!.id].map((id: string) => ({ t: 'field', field_id: id, required: false })),
    } });
    await page.goto(`/erp/f/${form.id}`);
    await expect(page.getByRole('combobox', { name: new RegExp(`^${listCol}`) })).toContainText('New');
    const phoneBox = page.getByRole('textbox', { name: phoneCol });
    await phoneBox.fill('09123456789');
    await expect(phoneBox).toHaveValue('09123456789');
    await phoneBox.blur();
    await expect(phoneBox).toHaveValue('0912-345-6789');
    await page.screenshot({ path: 'test-results/shot-form.png', fullPage: true });
    await page.getByRole('button', { name: M('forms.submit') }).click();
    await expect(page.getByRole('status')).toBeVisible();

    // ---- Grid: changing the province clears the city --------------------------------------------------
    await page.goto(`/erp/t/${tableId}`);
    await expect(grid(page)).toContainText('0912-345-6789');
    const row = grid(page).getByRole('row').nth(1);
    const provCell = row.getByRole('gridcell').nth(1);
    const cityCell = row.getByRole('gridcell').nth(2);
    const pick = async (cell: typeof provCell, n: number) => {
      await cell.dblclick();
      await cell.getByRole('combobox').click();
      const option = page.getByRole('option').nth(n);
      const text = (await option.innerText()).trim();
      await option.click();
      await expect(cell).toContainText(text);
      await page.keyboard.press('Escape');
    };
    await pick(provCell, 0);
    await pick(cityCell, 0);
    await page.screenshot({ path: 'test-results/shot-grid.png' });
    await pick(provCell, 1);
    await expect(cityCell).toHaveText('—');
    await page.reload();
    await expect(cityCell).toHaveText('—');

    // ---- Settings › Cities: add a city, then hide it --------------------------------------------------
    const cityName = `Testville ${tag}`;
    await page.goto('/erp/settings?tab=cities');
    await page.getByRole('button', { name: M('settings.addCity') }).click();
    const dlg = dialog(page);
    await dlg.getByLabel(M('settings.colNameFa')).fill(cityName);
    await dlg.getByRole('button', { name: M('common.save') }).click();
    await expect(dlg).toBeHidden();
    await expect(page.getByText(cityName).first()).toBeVisible();
    await page.screenshot({ path: 'test-results/shot-cities.png' });
    await page.getByRole('button', { name: new RegExp(`^(Hide|پنهان).*${esc(cityName)}`) }).click();
    await expect(page.getByText(M('settings.cityHidden')).first()).toBeVisible();
  } finally {
    try { if (moduleId) await rpc('app_erp_retire_module', { p_id: moduleId, p_retired: true }); } catch { /* best effort */ }
    await ctx.close();
  }
});
