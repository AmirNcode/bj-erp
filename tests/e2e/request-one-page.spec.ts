import { expect, test, type Request } from '@playwright/test';
import { ADMIN_CODE, ADMIN_PASSWORD, createEmployee, login, logout } from './_helpers';

test('one Request page clears drafts, switches locally and follows browser history', async ({ page }) => {
  test.setTimeout(180_000);
  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  const { code, password } = await createEmployee(page, {
    name: 'Request Tabs Probe',
    roles: ['employee'],
  });
  await logout(page);
  await login(page, code, password);

  await page.goto('/en/request?form=1&all=1');
  await expect(page.getByTestId('daily-submit')).toHaveText('Submit daily leave');
  await page.locator('#reason').fill('discard this draft');
  // Let initial signature loading and shell prefetches finish before counting requests.
  await page.waitForLoadState('networkidle');
  const requests: string[] = [];
  function record(request: Request) {
    const path = new URL(request.url()).pathname;
    if (!path.startsWith('/stats/')) requests.push(path);
  }
  page.on('request', record);
  await page.getByTestId('request-tab-errand').click();
  await expect(page.getByTestId('errand-submit')).toHaveText('Submit hourly work errand');
  await page.getByTestId('request-tab-daily').click();
  await expect(page.locator('#reason')).toHaveValue('');
  await expect(page).toHaveURL(/\/en\/request\?form=daily&all=1$/);
  await page.goBack();
  await expect(page.getByTestId('request-tab-errand')).toHaveAttribute('aria-selected', 'true');
  await page.goForward();
  await expect(page.locator('#reason')).toHaveValue('');
  await page.getByTestId('request-tab-dailyErrand').click();
  await expect(page.getByTestId('daily-errand-submit')).toHaveText('Submit daily work errand');
  await page.getByTestId('request-tab-hourly').click();
  await expect(page.getByTestId('hourly-submit')).toHaveText('Submit hourly leave');
  await expect(page.getByTestId('request-form-heading')).toHaveText('Hourly leave');
  await page.setViewportSize({ width: 375, height: 812 });
  await page.getByTestId('request-type-select').selectOption('errand');
  await expect(page.getByTestId('request-form-heading')).toHaveText('Hourly Work Errand');
  await page.getByTestId('request-type-select').selectOption('daily');
  await expect(page.locator('#reason')).toHaveValue('');
  page.off('request', record);
  expect(requests).toEqual([]);

  await page.setViewportSize({ width: 1280, height: 800 });
  await page.context().addCookies([{ name: 'bj-locale', value: 'fa', url: new URL(page.url()).origin + '/' }]);
  await page.goto('/request/daily-errand');
  await expect(page).toHaveURL(/\/request\?form=daily-errand$/);
  const tab = page.getByTestId('request-tab-dailyErrand');
  await expect(tab).toHaveAttribute('aria-selected', 'true');
  await expect(page.getByTestId('daily-errand-submit')).toHaveText('ثبت ماموریت روزانه');
  // The streamed tabs start hidden and React wires them up once its scripts are in; a key sent
  // before that is lost. Wait for both, then press once: a retry would hide a lost first press.
  await page.waitForLoadState('networkidle');
  await expect(tab).toBeVisible();
  await tab.press('ArrowLeft');
  await expect(page.getByTestId('request-tab-errand')).toBeFocused();
  await expect(page.getByTestId('request-form-heading')).toHaveText('ماموریت ساعتی');
});
