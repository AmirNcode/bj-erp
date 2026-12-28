import { expect, test, type Page } from '@playwright/test';
import { login, SEEDED_EMPLOYEE_CODE, SEEDED_PASSWORD } from './_helpers';

// FR-106: any signed-in person sends a short text with screenshots.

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
  ]);
  await expect(page.getByTestId('feedback-preview')).toHaveCount(2, { timeout: 60_000 });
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
  expect(sizes).toHaveLength(2);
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
