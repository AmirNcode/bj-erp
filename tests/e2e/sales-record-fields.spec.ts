/**
 * ERP › Sales Settings › Fields (FR-100): bulk-edit table and Excel export / import. Throwaway
 * 999… user and role. The spec only touches a field it creates (name carries a tag) and switches
 * it off at the end: fields cannot be deleted and the local DB holds the real company.
 */
import { test, expect } from '@playwright/test';
import { ADMIN_CODE, ADMIN_PASSWORD, createEmployee, login } from './_helpers';
import { createSalesRole, deleteRoleIfPresent } from './_sales';

test('sales record fields: add, rename, discard, export then import unchanged', async ({ page, browser }) => {
  test.setTimeout(420_000);
  const tag = String(Date.now() % 100000);
  const name = `E2E Field ${tag}`;
  const name2 = `${name} 2`;
  const rowKey = `x_e2e_field_${tag}`;
  let role: string | null = null;
  const ctx = await browser.newContext();
  const pa = await ctx.newPage();
  try {
    await login(page, ADMIN_CODE, ADMIN_PASSWORD);
    role = await createSalesRole(page, `E2E Fields ${tag}`, ['sales', 'sales_fields', 'sales_fields_io']);
    const u = await createEmployee(page, { name: 'E2E Fields Editor', roles: ['employee', role] });
    await login(pa, u.code, u.password);

    const row = pa.getByTestId(`sales-field-${rowKey}`);
    const enInput = row.locator('[data-testid^="sales-field-input-label_en-"]');

    // Add a List field in the empty last row.
    await pa.goto('/sales/settings');
    await pa.getByTestId('sales-settings-fields').click();
    await expect(pa.getByTestId('sales-fields-rfp')).toBeVisible({ timeout: 20_000 });
    await pa.getByTestId('sales-fields-edit').click();
    const fresh = pa.locator('[data-testid^="sales-field-new-"]').first();
    await fresh.locator('[data-testid^="sales-field-input-label_fa-"]').fill(name);
    await fresh.locator('[data-testid^="sales-field-input-label_en-"]').fill(name);
    await fresh.locator('[data-testid^="sales-field-input-type-"]').selectOption('select');
    await fresh.locator('[data-testid^="sales-field-input-values-"]').fill('a, b');
    await pa.getByTestId('sales-fields-save-top').click();
    await expect(pa.getByTestId('sales-fields-edit')).toBeVisible({ timeout: 30_000 });
    await expect(row).toContainText('a, b');

    // Rename and save.
    await pa.getByTestId('sales-fields-edit').click();
    await enInput.fill(name2);
    await pa.getByTestId('sales-fields-save-top').click();
    await expect(pa.getByTestId('sales-fields-edit')).toBeVisible({ timeout: 30_000 });
    await expect(row).toContainText(name2);

    // Change again, discard, old name stays.
    await pa.getByTestId('sales-fields-edit').click();
    await enInput.fill(`${name2} x`);
    await pa.getByTestId('sales-fields-discard-top').click();
    await pa.getByTestId('sales-confirm').click();
    await expect(pa.getByTestId('sales-fields-edit')).toBeVisible({ timeout: 20_000 });
    await expect(row).toContainText(name2);
    await expect(row).not.toContainText(`${name2} x`);

    // Export, then import the same file: nothing to do.
    const [download] = await Promise.all([
      pa.waitForEvent('download'),
      pa.getByTestId('sales-fields-export').click(),
    ]);
    const file = test.info().outputPath('record-fields.xlsx');
    await download.saveAs(file);
    await pa.getByTestId('sales-fields-import').click();
    await pa.getByTestId('sales-fields-import-file').setInputFiles(file);
    await expect(pa.getByTestId('sales-fields-import-counts')).toBeVisible({ timeout: 20_000 });
    await expect(pa.getByTestId('sales-fields-import-count-new')).toContainText('0');
    await expect(pa.getByTestId('sales-fields-import-count-update')).toContainText('0');
    await expect(pa.getByTestId('sales-fields-import-count-builtin')).toContainText('36');
    await expect(pa.getByTestId('sales-fields-import-count-error')).toContainText('0');
    await expect(pa.getByTestId('sales-fields-import-run')).toBeDisabled();
    await pa.keyboard.press('Escape');

    // Clean up: switch the spec's field off.
    await pa.reload();
    await pa.getByTestId('sales-settings-fields').click();
    await pa.getByTestId('sales-fields-edit').click();
    await row.locator('[data-testid^="sales-field-input-active-"]').uncheck();
    await pa.getByTestId('sales-fields-save-top').click();
    await expect(pa.getByTestId('sales-fields-edit')).toBeVisible({ timeout: 30_000 });
  } finally {
    await ctx.close();
    await deleteRoleIfPresent(page, role).catch((e) => console.warn('role cleanup failed:', e));
  }
});
