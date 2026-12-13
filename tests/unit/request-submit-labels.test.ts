import { expect, it } from 'vitest';
import en from '../../messages/en.json';
import fa from '../../messages/fa.json';

for (const [form, tab, english, farsi] of [
  ['request', 'daily', 'Submit daily leave', 'ثبت مرخصی روزانه'],
  ['hourly', 'hourly', 'Submit hourly leave', 'ثبت مرخصی ساعتی'],
  ['dailyErrand', 'dailyErrand', 'Submit daily work errand', 'ثبت ماموریت روزانه'],
  ['errand', 'errand', 'Submit hourly work errand', 'ثبت ماموریت ساعتی'],
] as const) {
  it(`names the ${tab} form in both languages`, () => {
    expect(en[form].submit).toBe(english);
    expect(fa[form].submit).toBe(farsi);
    expect(english.toLowerCase()).toContain(en.request.tabs[tab].toLowerCase());
    expect(farsi).toContain(fa.request.tabs[tab]);
  });
}
