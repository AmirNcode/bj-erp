import { expect, test, type Page } from '@playwright/test';
import { ADMIN_CODE, ADMIN_PASSWORD, login, SEEDED_EMPLOYEE_CODE, SEEDED_MANAGER_CODE, SEEDED_MANAGER_PASSWORD, SEEDED_PASSWORD } from './_helpers';

// FR-106: any signed-in person sends a short text with screenshots.
// One after another: the clear test needs a list that nobody else is adding to. 2002 sends 3 reports a run,
// so the limit of 10 in 24 hours stops the fourth run on one sandbox.
test.describe.configure({ mode: 'serial' });

/** A picture drawn in the browser: text lines on white, or noise, the hardest case for JPEG. */
async function picture(page: Page, width: number, height: number, noise = false): Promise<Buffer> {
  const base64 = await page.evaluate(
    async ([w, h, noisy]) => {
      const canvas = document.createElement('canvas');
      canvas.width = w as number;
      canvas.height = h as number;
      const ctx = canvas.getContext('2d')!;
      if (noisy) {
        const data = ctx.createImageData(canvas.width, canvas.height);
        const words = new Uint32Array(data.data.buffer);
        for (let i = 0; i < words.length; i++) words[i] = 0xff000000 | (Math.random() * 0xffffff);
        ctx.putImageData(data, 0, 0);
      } else {
        ctx.fillStyle = '#fff';
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.fillStyle = '#111';
        ctx.font = '28px sans-serif';
        for (let y = 40; y < canvas.height; y += 44) ctx.fillText(`Row ${y} - The quick brown fox jumps over the lazy dog`, 20, y);
      }
      const url = canvas.toDataURL(noisy ? 'image/jpeg' : 'image/png', 0.7);
      return url.split(',')[1];
    },
    [width, height, noise] as const
  );
  return Buffer.from(base64, 'base64');
}

const previewSize = (page: Page, n: number) =>
  page.getByTestId('feedback-preview').nth(n).locator('img').evaluate(async (img: HTMLImageElement) => {
    await img.decode();
    return { width: img.naturalWidth, height: img.naturalHeight };
  });

test('an employee sends a report with screenshots, in Farsi', async ({ page }) => {
  test.setTimeout(120_000);
  const errors: string[] = [];
  page.on('console', (m) => m.type() === 'error' && errors.push(m.text()));
  await login(page, SEEDED_EMPLOYEE_CODE, SEEDED_PASSWORD);

  await page.getByTestId('feedback-open').click();
  const send = page.getByTestId('feedback-send');
  await expect(send).toBeDisabled();
  await page.getByTestId('feedback-body').fill('دکمه کار نمی‌کند <b>x</b>');

  const files = page.getByTestId('feedback-files');
  await files.setInputFiles({ name: 'photo.png', mimeType: 'image/png', buffer: Buffer.from('<svg xmlns="http://www.w3.org/2000/svg"/>') });
  await expect(page.getByTestId('feedback-send').locator('xpath=ancestor::form').getByRole('alert')).toBeVisible();
  await expect(page.getByTestId('feedback-preview')).toHaveCount(0);

  await files.setInputFiles([
    { name: 'tall.png', mimeType: 'image/png', buffer: await picture(page, 1080, 8000) },
    { name: '12mp.jpg', mimeType: 'image/jpeg', buffer: await picture(page, 4000, 3000, true) },
    { name: 'noise.jpg', mimeType: 'image/jpeg', buffer: await picture(page, 3000, 2000, true) },
  ]);
  await expect(page.getByTestId('feedback-preview')).toHaveCount(3, { timeout: 60_000 });
  const tall = await previewSize(page, 0);
  const photo = await previewSize(page, 1);
  for (const image of [tall, photo]) {
    expect(image.width * image.height).toBeLessThanOrEqual(4_000_000);
  }
  expect(tall.width).toBeGreaterThanOrEqual(400);
  await page.screenshot({ path: test.info().outputPath('desktop-fa.png') });

  const request = page.waitForRequest((r) => r.method() === 'POST' && !!r.headers()['next-action']);
  await send.click();
  const sent = ((await request).postData() ?? '').match(/\/9j\/[A-Za-z0-9+/=]+/g) ?? [];
  const sizes = sent.map((s) => Buffer.from(s, 'base64').length);
  expect(sizes).toHaveLength(3);
  // Over 1 MB: past Next's default limit for a server action and React's limit for text directly in a list.
  expect(sent.join('').length).toBeGreaterThan(1_048_576);
  expect(Math.max(...sizes)).toBeLessThanOrEqual(409_600);
  test.info().annotations.push({ type: 'stored', description: JSON.stringify({ tall, photo, sizes }) });
  await expect(page.getByTestId('feedback-body')).toHaveCount(0, { timeout: 30_000 });
  await expect(page.locator('[data-sonner-toast]')).toBeVisible();
  expect(errors).toEqual([]);
});

test.describe('phone', () => {
  test.use({ viewport: { width: 375, height: 667 }, hasTouch: true, isMobile: true });

  test('the top bar button opens the form, which fits the screen', async ({ page, context }) => {
    test.setTimeout(90_000);
    await login(page, SEEDED_EMPLOYEE_CODE, SEEDED_PASSWORD);
    for (const locale of ['fa', 'en']) {
      await context.addCookies([{ name: 'bj-locale', value: locale, url: page.url() }]);
      await page.goto('/home');
      const button = page.getByTestId('feedback-open-bar');
      const box = (await button.boundingBox())!;
      expect(box.width).toBeGreaterThanOrEqual(40);
      expect(box.height).toBeGreaterThanOrEqual(40);
      await button.click();
      await page.getByTestId('feedback-body').fill('x\n'.repeat(30));
      await page.getByRole('dialog').evaluate((el) => Promise.all(el.getAnimations().map((x) => x.finished)));
      await page.screenshot({ path: test.info().outputPath(`phone-${locale}.png`) });
      const dialog = (await page.getByRole('dialog').boundingBox())!;
      expect(dialog.y).toBeGreaterThanOrEqual(0);
      expect(dialog.y + dialog.height).toBeLessThanOrEqual(667);
      expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(375);
      await page.keyboard.press('Escape');
      await expect(page.getByTestId('feedback-body')).toHaveCount(0);
    }
  });
});

test('the admin reads, saves and clears feedback; nobody else can', async ({ page, browser }) => {
  test.setTimeout(120_000);
  const text = `Report ${Date.now()} <b>x</b>`;
  const sender = await (await browser.newContext()).newPage();
  await login(sender, '2002', SEEDED_PASSWORD);
  for (const body of [text, `${text} second`]) {
    await sender.getByTestId('feedback-open').click();
    await sender.getByTestId('feedback-body').fill(body);
    await sender.getByTestId('feedback-files').setInputFiles({ name: 'a.png', mimeType: 'image/png', buffer: await picture(sender, 600, 900) });
    await expect(sender.getByTestId('feedback-preview')).toHaveCount(1);
    await sender.getByTestId('feedback-send').click();
    await expect(sender.getByTestId('feedback-body')).toHaveCount(0);
  }

  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  await page.goto('/admin/feedback');
  const row = page.getByTestId('feedback-row').filter({ hasText: `${text}` }).last();
  await expect(row).toContainText('2002');
  const image = row.locator('img');
  await image.scrollIntoViewIfNeeded();
  await expect.poll(() => image.evaluate((i: HTMLImageElement) => i.naturalHeight)).toBe(900);
  const src = (await image.getAttribute('src'))!;
  await row.locator('summary').click();
  await expect(row).toContainText('/home');
  await page.screenshot({ path: test.info().outputPath('admin.png'), fullPage: true });

  // Neither the sender nor their manager can open the picture or the tab.
  const manager = await (await browser.newContext()).newPage();
  await login(manager, SEEDED_MANAGER_CODE, SEEDED_MANAGER_PASSWORD);
  for (const other of [sender, manager]) {
    expect((await other.request.get(src)).status()).toBe(404);
    await other.goto('/admin/feedback');
    await expect(other).toHaveURL(/\/home$/);
  }
  const opened = page.waitForEvent('popup');
  await image.click();
  const full = await opened;
  await expect.poll(() => full.evaluate(() => document.images[0]?.naturalHeight)).toBe(900);
  await full.close();
  const signedOut = await browser.newContext();
  expect((await signedOut.request.get(new URL(src, page.url()).href)).status()).toBe(401);

  const unsaved = async () => Number((await page.getByTestId('feedback-clear').textContent())!.match(/\d+/)![0]);
  const before = await unsaved();
  await row.getByTestId('feedback-save').click();
  await expect(row.getByTestId('feedback-save')).toHaveAttribute('aria-pressed', 'true');
  await expect(row.getByTestId('feedback-save')).toBeEnabled();
  expect(await unsaved()).toBe(before - 1);

  // A report that arrives while the tab is open appears with the refresh button.
  await sender.getByTestId('feedback-open').click();
  await sender.getByTestId('feedback-body').fill(`${text} third`);
  await sender.getByTestId('feedback-send').click();
  await expect(sender.getByTestId('feedback-body')).toHaveCount(0);
  await expect(page.getByText(`${text} third`)).toHaveCount(0);
  await page.getByTestId('page-refresh-button').locator('visible=true').click();
  await expect(page.getByText(`${text} third`)).toBeVisible();
  expect(await unsaved()).toBe(before);
  await page.getByTestId('feedback-clear').click();
  await page.screenshot({ path: test.info().outputPath('admin-clear.png') });
  await page.getByTestId('feedback-clear-confirm').click();
  await expect(page.getByTestId('feedback-clear')).toBeDisabled({ timeout: 15_000 });
  await expect(page.getByText(`${text} second`)).toHaveCount(0);
  await page.reload();
  await expect(page.getByTestId('feedback-row').filter({ hasText: text })).toHaveCount(1);
  expect((await page.request.get(src)).status()).toBe(200);

  await page.setViewportSize({ width: 375, height: 667 });
  await page.screenshot({ path: test.info().outputPath('admin-phone.png'), fullPage: true });
  expect(await page.evaluate(() => document.documentElement.scrollWidth)).toBeLessThanOrEqual(375);
});

test('phone: the section name stays whole beside the feedback button on ERP pages', async ({ page }) => {
  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  for (const locale of ['fa', 'en']) {
    await page.context().addCookies([{ name: 'bj-locale', value: locale, url: page.url() }]);
    for (const width of [360, 375, 412]) {
      await page.setViewportSize({ width, height: 740 });
      await page.goto('/erp');
      const name = page.getByTestId('mobile-section-link').locator('span');
      await expect(page.getByTestId('feedback-open-bar')).toBeVisible();
      // The longest time, whatever the clock says now.
      await page.getByTestId('mobile-top-bar').getByTestId('page-refresh-button').locator('span')
        .evaluate((e) => { e.textContent = e.textContent!.replace(/[\d۰-۹]+:/, (h) => (/\d/.test(h) ? '10:' : '۱۰:')); });
      expect(await name.evaluate((e) => e.scrollWidth - e.clientWidth), `${locale} ${width}`).toBeLessThanOrEqual(0);
      expect(await page.evaluate(() => document.documentElement.scrollWidth - innerWidth), `${locale} ${width}`).toBeLessThanOrEqual(0);
    }
  }
});

test('nothing can be sent during View as', async ({ page }) => {
  test.setTimeout(90_000);
  await login(page, ADMIN_CODE, ADMIN_PASSWORD);
  await expect(page.getByTestId('feedback-open')).toBeVisible();
  await page.goto('/admin/view-as');
  await page.getByTestId('view-as-person').fill('Ali Rezaei');
  await page.getByTestId('view-as-person-option').filter({ hasText: 'Ali Rezaei' }).first().click();
  await expect(page.getByTestId('view-as-bar')).toBeVisible({ timeout: 30_000 });
  await expect(page.getByTestId('nav-help')).toBeVisible();
  await expect(page.getByTestId('feedback-open')).toHaveCount(0);
  await expect(page.getByTestId('feedback-open-bar')).toHaveCount(0);
  await page.getByTestId('view-as-exit').click();
  await expect(page.getByTestId('view-as-bar')).toHaveCount(0);
});
