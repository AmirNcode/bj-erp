/**
 * ERP formulas (FR-102 c) on the local :3502 stack. Same set-up and rules as erp-links.spec.ts (run with
 * E2E_BASE_URL = the stack's APP_ORIGIN and NEXT_PUBLIC_SUPABASE_ANON_KEY empty; `npm run cleanup:e2e` after).
 *
 * Admin builds table A "E2E Formulas Items" (Qty, Cur, Unit price, Deadline) through app_erp_*, then adds the
 * formula `{Qty} * {Unit price}` in the field dialog (keyboard pick from the suggestions, live message for a bad
 * `{Qty} + {Deadline}`); a row (2 x 10 EUR) shows 20.00; table B "E2E Formulas Bids" links to A and sums the line
 * total; Qty 3 updates both; a `DAYS({Deadline})` formula shows 2 for a deadline two days away. The module is retired.
 */
import { test, expect, type Page, type Locator } from '@playwright/test';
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
/** A number as it may be printed: Latin or Persian digits, `.` or `٫` as the decimal mark. */
function numRe(s: string): string {
  return s.split('').map((c) => (/\d/.test(c) ? `[${c}${'۰۱۲۳۴۵۶۷۸۹'[Number(c)]}]` : c === '.' ? '[.٫]' : esc(c))).join('');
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
