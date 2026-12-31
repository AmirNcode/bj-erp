import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';
import { CurrenciesEditor } from '@/app/[locale]/(app)/erp/_components/CurrenciesEditor';
import type { ErpCurrency, FxReason, FxStatus } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({
  saveCurrency: vi.fn(), retireCurrency: vi.fn(), erpRates: vi.fn(), fxStatus: vi.fn(), fxRefresh: vi.fn(),
  refresh: vi.fn(), viewAs: { value: false }, boot: { value: null as unknown },
}));
vi.mock('@/lib/actions/erp', () => ({
  saveCurrency: mocks.saveCurrency, retireCurrency: mocks.retireCurrency,
  erpRates: mocks.erpRates, fxStatus: mocks.fxStatus, fxRefresh: mocks.fxRefresh,
}));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock('@/app/[locale]/(app)/_components/ViewAsContext', () => ({ useViewAs: () => mocks.viewAs.value }));
vi.mock('@/app/[locale]/(app)/_components/PageHeader', () => ({
  PageHeader: ({ title, action }: { title: string; action?: React.ReactNode }) => <header><h1>{title}</h1>{action}</header>,
}));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({ useErpBoot: () => mocks.boot.value }));

const cur = (id: string, over: Partial<ErpCurrency> = {}): ErpCurrency => ({
  id, iso_code: 'EUR', name_fa: `ارز ${id}`, name_en: `Cur ${id}`, symbol: null, decimals: 0, general_rate: '1000000',
  rate_updated_at: '2026-12-30T17:30:00Z', rate_updated_by_name: null, active: true, position: 0, used: false,
  rate_source: 'manual', rate_base_id: null, rate_percent: null, rate_waiting: false, ...over,
});
const market = cur('usd', { iso_code: 'USD', name_en: 'USD market', rate_source: 'market' });
const euro = cur('eur', { name_en: 'EUR free market', position: 1 });
const nimai = cur('nimai', {
  name_en: 'EUR nimai', rate_source: 'percent', rate_base_id: 'eur', rate_percent: '-30', general_rate: '700000', position: 2,
});
const NOW = new Date('2026-12-31T10:00:00Z');
const status = (over: Partial<FxStatus> = {}): FxStatus => ({
  market: true, job: true, busy: false, rial: '3023000', ok_at: '2026-12-31T08:00:00Z', tried_at: '2026-12-31T08:00:00Z',
  nobitex: '3023000', wallex: '3023000', reason: null, ...over,
});

function boot(currencies: ErpCurrency[], build = true) {
  mocks.boot.value = { caps: { build }, currencies };
  mocks.erpRates.mockResolvedValue({ ok: true, data: Object.fromEntries(currencies.map((c) => [c.id, c.general_rate])) });
}
const flush = () => act(async () => { await vi.advanceTimersByTimeAsync(0); });
const tick = (ms: number) => act(async () => { await vi.advanceTimersByTimeAsync(ms); });
async function show(locale: 'en' | 'fa' = 'en') {
  const r = render(
    <NextIntlClientProvider locale={locale} messages={locale === 'en' ? en : fa}>
      <CurrenciesEditor tabs={null} />
    </NextIntlClientProvider>,
  );
  await flush();
  return r;
}
/** Visible text without the bidi isolation marks and with plain spaces. */
const text = (el: Element) => (el.textContent ?? '').replace(/[\u2066\u2068\u2069]/g, '').replace(/\u00a0/g, ' ');
const row = (name: string) => screen.getAllByText(name, { selector: 'td' })[0].closest('tr') as HTMLElement;
const open = async (name: string) => { fireEvent.click(screen.getAllByRole('button', { name: `Edit ${name}` })[0]); await flush(); };
const press = async (name: string) => { fireEvent.click(screen.getByRole('button', { name })); await flush(); };
const dialog = () => screen.getByRole('dialog');
const updateNow = () => screen.getByRole('button', { name: /Update now/ }) as HTMLButtonElement;

beforeEach(() => {
  vi.useFakeTimers();
  vi.setSystemTime(NOW);
  for (const m of [mocks.saveCurrency, mocks.retireCurrency, mocks.erpRates, mocks.fxStatus, mocks.fxRefresh, mocks.refresh]) m.mockReset();
  mocks.viewAs.value = false;
  mocks.fxStatus.mockResolvedValue({ ok: true, data: status() });
  boot([market, euro, nimai]);
});
afterEach(() => { cleanup(); vi.useRealTimers(); });

describe('currency list', () => {
  it('tags a Market row and a percent row', async () => {
    await show();
    const rateCell = within(row('USD market')).getAllByRole('cell')[5];
    expect(within(rateCell).getByText('Market')).toBeTruthy();
    expect(text(row('EUR nimai'))).toContain('EUR free market −30 %');
    expect(text(row('EUR nimai'))).toContain('Automatic');
    expect(text(row('EUR free market'))).not.toContain('Automatic');
  });

  it('writes the percent with Persian digits in Farsi', async () => {
    await show('fa');
    expect(text(screen.getAllByRole('table')[0])).toContain('ارز eur −۳۰٪');
  });

  it('says a waiting row waits', async () => {
    boot([cur('usd', { iso_code: 'USD', name_en: 'USD market', rate_source: 'market', rate_waiting: true, rate_updated_by_name: 'Tester' })]);
    await show();
    expect(text(row('USD market'))).toContain(en.erp.settings.rateWaiting);
    expect(text(row('USD market'))).toContain('Tester');
  });

  it('refreshes only when the rates moved since the page was loaded', async () => {
    await show();
    expect(mocks.refresh).not.toHaveBeenCalled();
    cleanup();
    mocks.erpRates.mockResolvedValue({ ok: true, data: { usd: '1200000', eur: '1000000', nimai: '700000' } });
    await show();
    expect(mocks.refresh).toHaveBeenCalledTimes(1);
  });
});

describe('market line', () => {
  it('is absent without an active Market row, and never asks for non-builders', async () => {
    boot([euro]);
    await show();
    expect(mocks.fxStatus).not.toHaveBeenCalled();
    cleanup();
    boot([market], false);
    await show();
    expect(mocks.fxStatus).not.toHaveBeenCalled();
    expect(screen.queryByRole('button', { name: /Update now/ })).toBeNull();
  });

  it('shows the reading with its Jalali date and Tehran time', async () => {
    await show();
    expect(text(screen.getByText(/Market dollar/))).toBe('Market dollar: 3,023,000 Rial · 10 Dey 1405, 11:30');
    expect(screen.queryByRole('note')).toBeNull();
    expect(updateNow().disabled).toBe(false);
  });

  it('wraps on a phone, with a 44 px button', async () => {
    await show();
    expect(updateNow().className).toContain('max-md:h-11');
    expect(updateNow().parentElement?.className).toContain('flex-wrap');
  });

  it.each(['no_source', 'needs_both', 'disagree', 'jump', 'error'] as FxReason[])('says why %s failed', async (reason) => {
    mocks.fxStatus.mockResolvedValue({ ok: true, data: status({ reason }) });
    await show();
    const line = text(screen.getByText(/The last try/));
    expect(line).toContain(en.erp.settings[`fx_${reason}`]);
    expect(line).toContain('still in use');
  });

  it('turns amber past 36 hours', async () => {
    mocks.fxStatus.mockResolvedValue({ ok: true, data: status({ ok_at: '2026-12-29T21:59:00Z' }) });
    await show();
    expect(text(screen.getByRole('note'))).toContain(en.erp.settings.marketStale);
  });

  it('turns the button off without the job', async () => {
    mocks.fxStatus.mockResolvedValue({ ok: true, data: status({ job: false }) });
    await show();
    expect(screen.getByText(en.erp.settings.marketJobOff)).toBeTruthy();
    expect(updateNow().disabled).toBe(true);
  });

  it('turns the button off under View as', async () => {
    mocks.viewAs.value = true;
    await show();
    expect(updateNow().disabled).toBe(true);
  });

  it('asks every 5 seconds until the request is finished, surviving a failed call', async () => {
    mocks.fxRefresh.mockResolvedValue({ ok: true, data: status({ busy: true }) });
    await show();
    await press('Update now');
    expect(updateNow().disabled).toBe(true);
    mocks.fxStatus.mockReset();
    mocks.fxStatus
      .mockRejectedValueOnce(new Error('offline'))
      .mockResolvedValueOnce({ ok: false, code: 'unknown' })
      .mockResolvedValue({ ok: true, data: status({ rial: '3100000' }) });
    await tick(4999);
    expect(mocks.fxStatus).not.toHaveBeenCalled();
    await tick(1);
    await tick(5000);
    await tick(5000);
    expect(mocks.fxStatus).toHaveBeenCalledTimes(3);
    expect(mocks.refresh).toHaveBeenCalledTimes(1);
    expect(text(screen.getByText(/Market dollar/))).toContain('3,100,000 Rial');
    expect(updateNow().disabled).toBe(false);
    await tick(60_000);
    expect(mocks.fxStatus).toHaveBeenCalledTimes(3);
  });

  it('gives up after 3 minutes', async () => {
    mocks.fxRefresh.mockResolvedValue({ ok: true, data: status({ busy: true }) });
    await show();
    mocks.fxStatus.mockResolvedValue({ ok: true, data: status({ busy: true }) });
    await press('Update now');
    await tick(180_000);
    expect(screen.getByText(en.erp.settings.marketNoAnswer)).toBeTruthy();
    expect(updateNow().disabled).toBe(false);
    const calls = mocks.fxStatus.mock.calls.length;
    await tick(30_000);
    expect(mocks.fxStatus).toHaveBeenCalledTimes(calls);
  });

  it('stops asking on unmount', async () => {
    mocks.fxRefresh.mockResolvedValue({ ok: true, data: status({ busy: true }) });
    const r = await show();
    await press('Update now');
    mocks.fxStatus.mockClear();
    r.unmount();
    await tick(60_000);
    expect(mocks.fxStatus).not.toHaveBeenCalled();
    expect(vi.getTimerCount()).toBe(0);
  });

  it('says why a press was refused', async () => {
    mocks.fxRefresh.mockResolvedValue({ ok: false, code: 'invalid', reason: 'fx_busy' });
    await show();
    await press('Update now');
    expect(screen.getByText(en.erp.errors.fx_busy)).toBeTruthy();
    expect(updateNow().disabled).toBe(false);
  });
});

describe('currency dialog', () => {
  const source = (name: string) => within(dialog()).queryByRole('radio', { name: new RegExp(`^${name}`) });

  it('offers Market only for USD and shows the reading', async () => {
    await show();
    await open('EUR free market');
    expect(source('Market')).toBeNull();
    fireEvent.change(within(dialog()).getByLabelText('ISO code'), { target: { value: 'USD' } });
    await flush();
    expect(source('Market')).not.toBeNull();
    expect(text(source('Market')!)).toContain('Market rate now: 3,023,000 Rial');
  });

  it('leaves percent rows, retired rows and itself out of the base picker, and previews the rate', async () => {
    boot([market, euro, nimai, cur('old', { name_en: 'Old', active: false, position: 3 })]);
    await show();
    await open('USD market');
    fireEvent.click(source('Percent of another currency')!);
    const base = within(dialog()).getByLabelText('Base currency') as HTMLSelectElement;
    expect([...base.options].map((o) => o.textContent)).toEqual([en.erp.settings.pickBase, 'EUR free market']);
    expect(within(dialog()).queryByLabelText(en.erp.settings.colRate)).toBeNull();
    fireEvent.change(base, { target: { value: 'eur' } });
    fireEvent.change(within(dialog()).getByLabelText('Percent'), { target: { value: '+25' } });
    expect(within(dialog()).getByText('Rate: 1,250,000 Rial')).toBeTruthy();
    mocks.saveCurrency.mockResolvedValue({ ok: true, data: market });
    await press('Save');
    expect(mocks.saveCurrency).toHaveBeenCalledWith(expect.objectContaining({ rate_source: 'percent', rate_base_id: 'eur', rate_percent: '25' }));
    expect(mocks.saveCurrency.mock.calls[0][0]).not.toHaveProperty('general_rate');
  });

  it.each([
    ['rate_base', 'USD market'], ['rate_followed', 'USD market'], ['rate_range', 'USD market'], ['rate_market_usd', 'USD market'],
    ['rate_followed', 'EUR free market'], ['rate_range', 'EUR nimai'],
  ] as const)('shows a refused save %s on %s as a sentence', async (reason, name) => {
    mocks.saveCurrency.mockResolvedValue({ ok: false, code: 'invalid', reason, names: ['A', 'B'] });
    await show();
    await open(name);
    await press('Save');
    expect(within(dialog()).getByRole('alert').textContent).toBe(en.erp.errors[reason].replace('{names}', 'A، B'));
  });

  it('names the followers when retiring is refused', async () => {
    mocks.retireCurrency.mockResolvedValue({ ok: false, code: 'invalid', reason: 'rate_followed', names: ['EUR nimai'] });
    await show();
    await open('EUR free market');
    await press(en.erp.settings.retireCurrency);
    await press(en.erp.settings.retireCurrency);
    expect(within(dialog()).getByRole('alert').textContent).toContain('(EUR nimai)');
  });
});
