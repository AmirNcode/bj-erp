import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { useState } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormFill } from '@/app/[locale]/(app)/erp/_components/forms/FormFill';
import { FieldInput } from '@/app/[locale]/(app)/erp/_components/forms/FormFields';
import { NewRecordPanel } from '@/app/[locale]/(app)/erp/_components/row/NewRecordPanel';
import { AutomationConfirmProvider } from '@/app/[locale]/(app)/erp/_components/AutomationConfirm';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { CellValue, ErpBootstrap, ErpCurrency, ErpField, ErpForm, ErpTable, RateMap } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ submit: vi.fn(), row: vi.fn(), rates: vi.fn() }));
vi.mock('@/lib/actions/erp', () => ({
  erpRates: mocks.rates, erpSeen: vi.fn(async () => ({ ok: true, data: null })), submitForm: mocks.submit, erpRow: mocks.row,
  loadForm: vi.fn(), erpLinkOptions: vi.fn(), erpFormRows: vi.fn(), erpPeople: vi.fn(),
}));
vi.mock('@/components/LinkPending', () => ({ LinkPending: () => null }));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));

const cur = (id: string, general_rate: string | null): ErpCurrency => ({
  id, iso_code: id, name_fa: id, name_en: id, symbol: null, decimals: 2, general_rate, rate_updated_at: null, rate_updated_by_name: null,
  position: 1, active: true, used: false, rate_source: 'manual', rate_base_id: null, rate_percent: null, rate_waiting: false,
} as unknown as ErpCurrency);
const boot = {
  caps: { build: false }, me: 'u', currencies: [cur('USD', '1000000'), cur('EUR', null)], forms: [], places: null, modules: [], tables: [],
} as unknown as ErpBootstrap;
const money: ErpField = { id: 'Money', table_id: 't', type: 'currency', name_fa: 'Money', name_en: 'Money', config: {}, position: 1, active: true };
const title: ErpField = { ...money, id: 'Title', type: 'text', name_fa: 'Title', name_en: 'Title' };
const form = (kind: 'create' | 'update') => ({
  id: 'form', table_id: 't', kind, name_fa: null, name_en: 'Bid', intro_fa: null, intro_en: null, position: 1, active: true, version: 1, linked: {},
  fields: [title, money], items: ['Title', 'Money'].map((field_id) => ({ t: 'field', field_id, required: false })),
  table: { id: 't', name_fa: null, name_en: 'Bids', schema_version: 1, access: 'form', primary_field_id: 'Title' },
} as unknown as ErpForm);

const wrap = (ui: React.ReactNode) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <ErpBootstrapProvider value={boot}><AutomationConfirmProvider>{ui}</AutomationConfirmProvider></ErpBootstrapProvider>
  </NextIntlClientProvider>,
);
const pick = async (picker: string, name: string) => {
  fireEvent.click(screen.getByRole('combobox', { name: new RegExp(`^${picker}`) }));
  fireEvent.click(await screen.findByRole('option', { name: new RegExp(name) }));
};
const rateBox = () => screen.queryByRole<HTMLInputElement>('textbox', { name: /Deal rate/ });

beforeEach(() => {
  vi.resetAllMocks();
  mocks.rates.mockResolvedValue({ ok: true, data: { USD: '3023000', EUR: null } });
  mocks.submit.mockResolvedValue({ ok: false, code: 'unknown' });
});
afterEach(cleanup);

describe('a form', () => {
  it('has no rate box, shows the rate of today and sends none', async () => {
    wrap(<FormFill form={form('create')} rowId={null} />);
    await waitFor(() => expect(mocks.rates).toHaveBeenCalledTimes(1));
    await pick('Money', 'USD');
    expect(rateBox()).toBeNull();
    expect(screen.getByText("Today's rate: 3,023,000 Rial")).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Submit' }));
    await waitFor(() => expect(mocks.submit).toHaveBeenCalled());
    expect(mocks.submit.mock.calls[0][0].cells).toEqual({ Money: { c: 'USD', r: null } });
  });

  it('a currency without a rate says it can be entered later', async () => {
    wrap(<FormFill form={form('create')} rowId={null} />);
    await pick('Money', 'EUR');
    expect(screen.getByText(/^No rate yet/)).toBeTruthy();
  });

  it('keeps the deal rate of the record while its currency stays', async () => {
    mocks.row.mockResolvedValue({ ok: true, data: { table: { id: 't' }, people: {}, row: { id: 'r', version: 1, auto_no: 1, cells: { Title: 'x', Money: { c: 'USD', r: 42 } }, computed: {} } } });
    wrap(<FormFill form={form('update')} rowId="r" />);
    expect(await screen.findByText('Rate on this record: 42 Rial')).toBeTruthy();
    await pick('Money', 'EUR');
    expect(screen.queryByText(/Rate on this record/)).toBeNull();
    await pick('Money', 'USD');
    expect(screen.getByText('Rate on this record: 42 Rial')).toBeTruthy();
    await pick('Money', 'EUR');
    fireEvent.click(screen.getByRole('button', { name: 'Save changes' }));
    await waitFor(() => expect(mocks.submit).toHaveBeenCalled());
    expect(mocks.submit.mock.calls[0][0].cells).toEqual({ Money: { c: 'EUR', r: null } });
  });
});

describe('"Use today\'s rate" outside forms', () => {
  function Input() {
    const [v, setV] = useState<CellValue | null>({ c: 'USD', r: 5 });
    return <FieldInput field={money} value={v} row={null} values={{}} id="m" label="Money" invalid={false} locale="en" people={{}}
      onPeople={() => {}} cityProvince={null} onChange={setV} />;
  }
  const use = () => fireEvent.click(screen.getByRole('button', { name: "Use today's rate" }));

  it('New record keeps the box and copies the refreshed rate', async () => {
    const table = { ...form('create').table, fields: [title, money], linked: {} } as unknown as ErpTable;
    wrap(<NewRecordPanel open onOpenChange={() => {}} table={table} locale="en" people={{}} onPeople={() => {}} onCreate={vi.fn()} />);
    await waitFor(() => expect(mocks.rates).toHaveBeenCalledTimes(1));
    await pick('Currency', 'USD');
    mocks.rates.mockResolvedValue({ ok: true, data: { USD: '3100000' } });
    use();
    await waitFor(() => expect(rateBox()!.value.replace(/\D/g, '')).toBe('3100000'));
  });

  it('a failed refresh keeps the typed rate and says so', async () => {
    mocks.rates.mockResolvedValue({ ok: false, code: 'unknown' });
    wrap(<Input />);
    use();
    expect(await screen.findByText("Today's rate could not be loaded. Try again.")).toBeTruthy();
    expect(rateBox()!.value).toBe('5');
  });

  it('an answer that arrives after an edit is thrown away', async () => {
    let answer: (r: { ok: true; data: RateMap }) => void = () => {};
    mocks.rates.mockReturnValue(new Promise((r) => { answer = r; }));
    wrap(<Input />);
    use();
    fireEvent.change(rateBox()!, { target: { value: '7' } });
    await act(async () => answer({ ok: true, data: { USD: '3023000' } }));
    expect(rateBox()!.value).toBe('7');
  });
});
