/**
 * FR-103: an editor (here the admin, who holds every edit key and the balance read) corrects an
 * approved leave of someone else. Throwaway 999… users only (the local DB holds the real roster).
 *  1. Extending an approved leave past the balance records the rest as unpaid: the edit preview
 *     warns, and the history line carries the unpaid part.
 *  2. "Cancel leave" works on a leave that starts today and returns its paid time to the balance.
 */
import { test, expect, type Page } from '@playwright/test';
import {
  ADMIN_CODE, ADMIN_PASSWORD, login, logout, createEmployee, allocate, submitLeave,
  approveThroughChain, requestIdFromQueueRow, signApproval, fillDailyDateRange,
  jalali2DayRange, jalaliCurrentMonthRange,
} from './_helpers';

/** Draw a signature in the HR cancel dialog (its fields are prefixed `hr-cancel-<id>`). */
async function signCancel(page: Page, id: string) {
  const prefix = `hr-cancel-${id}`;
  const canvas = page.locator(`[data-testid="${prefix}-signature-canvas"]`);
  await expect(canvas).toBeVisible();
  await canvas.scrollIntoViewIfNeeded();
  const box = await canvas.boundingBox();
  expect(box).not.toBeNull();
  if (!box) return;
  await page.mouse.move(box.x + box.width * 0.2, box.y + box.height * 0.6);
  await page.mouse.down();
  await page.mouse.move(box.x + box.width * 0.4, box.y + box.height * 0.35, { steps: 5 });
  await page.mouse.move(box.x + box.width * 0.6, box.y + box.height * 0.65, { steps: 5 });
  await page.mouse.move(box.x + box.width * 0.8, box.y + box.height * 0.4, { steps: 5 });
  await page.mouse.up();
  await expect(page.locator(`[data-testid="${prefix}-signature-clear"]`)).toBeEnabled();
  await page.locator(`[data-testid="${prefix}-signature-authorized"]`).check();
}

/** The request form shows the employee's annual balance once a type and a range are chosen. */
async function formBalance(page: Page, leaveTypeValue: string): Promise<string> {
  await page.goto('/en/request?form=1&all=1');
  await page.locator(`#leave_type_id input[value="${leaveTypeValue}"]`).locator('xpath=..').click();
  await fillDailyDateRange(page, jalali2DayRange(200));
  const el = page.locator('[data-testid="balance-display"]');
  await expect(el).toBeVisible({ timeout: 10_000 });
  return (await el.textContent()) ?? '';
}

async function approveAsAdmin(page: Page, name: string): Promise<string> {
  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  await page.goto('/manage/approvals');
  const row = page.locator('[data-testid^="approval-row-"]').filter({ hasText: name });
  await expect(row).toBeVisible({ timeout: 20_000 });
  const id = await requestIdFromQueueRow(row);
  await approveThroughChain(page, id);
  return id;
}

test('extending an approved leave past the balance records the rest as unpaid', async ({ page }) => {
  test.setTimeout(300_000);
  const name = `Unpaid Edit ${Date.now() % 100000}`;

  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  const emp = await createEmployee(page, { name, roles: ['employee'] });
  const leaveTypeValue = await allocate(page, emp.code, 2); // exactly the 2 days requested below
  await logout(page);

  await login(page, emp.code, emp.password);
  await submitLeave(page, { leaveTypeValue, reason: 'Unpaid edit probe' });
  await logout(page);

  const id = await approveAsAdmin(page, name);

  // Extend the end date by about a week: the balance is spent, so the extra days are unpaid.
  await page.goto('/en/manage/requests');
  await page.click(`[data-testid="edit-request-${id}"]`);
  const newEnd = jalali2DayRange(7).split(/\s+—\s+/)[1];
  const input = page.locator('[data-testid="edit-end"] input');
  await input.click();
  await input.fill(newEnd);
  await page.keyboard.press('Enter');
  await page.locator('[data-testid="edit-reason"]').click();
  await expect(page.locator('[data-testid="edit-preview"]')).toBeVisible({ timeout: 10_000 });
  await expect(page.locator('[data-testid="edit-unpaid-warning"]')).toContainText('will be recorded as unpaid leave');
  await page.fill('[data-testid="edit-reason"]', 'Stayed away longer');
  await signApproval(page, 'edit');
  await page.click('[data-testid="edit-submit"]');
  await expect(page.locator('[data-testid="edit-submit"]')).toHaveCount(0, { timeout: 20_000 });
  await logout(page);

  // The employee's history line names the unpaid part.
  await login(page, emp.code, emp.password);
  await page.goto('/en/request?form=1&all=1');
  await page.click(`[data-testid="progress-toggle-${id}"]`);
  await expect(page.locator(`[data-testid="progress-corrections-${id}"]`)).toContainText('of which', { timeout: 20_000 });
  await expect(page.locator(`[data-testid="progress-corrections-${id}"]`)).toContainText('unpaid');
});

test('HR cancels an approved leave that starts today; the paid time returns to the balance', async ({ page }) => {
  test.setTimeout(300_000);
  const name = `HR Cancel ${Date.now() % 100000}`;

  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  const emp = await createEmployee(page, { name, roles: ['employee'] });
  const leaveTypeValue = await allocate(page, emp.code, 10);
  await logout(page);

  await login(page, emp.code, emp.password);
  await submitLeave(page, { leaveTypeValue, reason: 'Cancel probe', range: jalaliCurrentMonthRange() });
  await logout(page);

  const id = await approveAsAdmin(page, name);
  await logout(page);

  // Approved leave has been debited: the balance is below the 10 allocated days.
  await login(page, emp.code, emp.password);
  expect(await formBalance(page, leaveTypeValue)).not.toMatch(/\b10 days\b/);
  await logout(page);

  // Admin cancels it from Manage > Requests: reason + signature.
  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  await page.goto('/en/manage/requests');
  await page.click(`[data-testid="hr-cancel-${id}"]`);
  await expect(page.locator('[data-testid="hr-cancel-submit"]')).toBeDisabled();
  await page.fill('[data-testid="hr-cancel-reason"]', 'Came to work');
  await signCancel(page, id);
  await expect(page.locator('[data-testid="hr-cancel-submit"]')).toBeEnabled();
  await page.click('[data-testid="hr-cancel-submit"]');
  await expect(page.locator('[data-testid="hr-cancel-submit"]')).toHaveCount(0, { timeout: 20_000 });
  await page.reload();
  await expect(page.locator(`[data-testid="hr-cancel-${id}"]`)).toHaveCount(0);
  await logout(page);

  // The employee sees Cancelled with the cancel line, and the balance is back at 10 days.
  await login(page, emp.code, emp.password);
  await page.goto('/en/request?form=1&all=1');
  await expect(page.locator(`[data-testid="status-badge-${id}"]`)).toHaveText(/cancel/i, { timeout: 20_000 });
  await page.click(`[data-testid="progress-toggle-${id}"]`);
  await expect(page.locator(`[data-testid="progress-corrections-${id}"]`)).toContainText('Came to work', { timeout: 20_000 });
  expect(await formBalance(page, leaveTypeValue)).toMatch(/\b10 days\b/);
});
