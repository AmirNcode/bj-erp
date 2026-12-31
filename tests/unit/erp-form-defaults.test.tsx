import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormFill } from '@/app/[locale]/(app)/erp/_components/forms/FormFill';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { ErpBootstrap, ErpField, ErpForm } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ submit: vi.fn(), row: vi.fn() }));
vi.mock('@/lib/actions/erp', () => ({
  erpRates: vi.fn(async () => ({ ok: true, data: {} })),
  submitForm: mocks.submit, erpRow: mocks.row, loadForm: vi.fn(), erpLinkOptions: vi.fn(), erpFormRows: vi.fn(), erpPeople: vi.fn(),
  erpSeen: vi.fn(async () => ({ ok: true })),
}));
vi.mock('@/components/LinkPending', () => ({ LinkPending: () => null }));

const f = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});

const places = {
  provinces: [{ code: '01', name_fa: 'تهران', name_en: 'Tehran' }, { code: '02', name_fa: 'فارس', name_en: 'Fars' }],
  cities: [
    { id: 'c1', province_code: '01', name_fa: 'ری', name_en: 'Rey', active: true },
    { id: 'c2', province_code: '02', name_fa: 'شیراز', name_en: 'Shiraz', active: true },
  ],
};
const boot = { caps: { build: false }, me: 'u', modules: [], tables: [], currencies: [], forms: [], places } as unknown as ErpBootstrap;

function makeForm(fields: ErpField[], o: { kind?: 'create' | 'update'; on?: string[] } = {}): ErpForm {
  const on = o.on ?? fields.map((x) => x.id);
  return {
    intro_fa: null, intro_en: null, position: 1, active: true, linked: {}, id: 'form', table_id: 't', name_fa: 'Form', name_en: 'Form',
    version: 1, kind: o.kind ?? 'create',
    items: on.map((id) => ({ t: 'field', field_id: id, required: false })),
    fields,
    table: { id: 't', name_fa: 'T', name_en: 'T', schema_version: 1, access: 'form', primary_field_id: fields[0].id },
  } as unknown as ErpForm;
}

const show = (form: ErpForm, rowId: string | null = null) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <ErpBootstrapProvider value={boot}><FormFill form={form} rowId={rowId} /></ErpBootstrapProvider>
  </NextIntlClientProvider>,
);
const submit = () => fireEvent.click(screen.getByRole('button', { name: 'Submit' }));
const sent = () => mocks.submit.mock.calls[0][0];
const pick = (box: RegExp, option: string) => {
  fireEvent.click(screen.getByRole('combobox', { name: box }));
  fireEvent.click(screen.getByRole('option', { name: new RegExp(option) }));
};

beforeEach(() => {
  vi.clearAllMocks();
  mocks.submit.mockResolvedValue({ ok: true, data: { id: 'r', cells: {}, computed: {}, auto_no: 1, new_rows: [] } });
});
afterEach(cleanup);

describe('default values on a create form', () => {
  const fields = [f({ id: 'Name' }), f({ id: 'Active', type: 'checkbox', config: { default: true } })];

  it('starts ticked and submits the default as shown', async () => {
    show(makeForm(fields));
    expect((screen.getByRole('checkbox', { name: 'Active' }) as HTMLInputElement).checked).toBe(true);
    fireEvent.change(screen.getByRole('textbox', { name: 'Name' }), { target: { value: 'x' } });
    submit();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(1));
    expect(sent().cells).toEqual({ Name: 'x', Active: true });
  });

  it('sends a cleared default as null', async () => {
    show(makeForm(fields));
    fireEvent.click(screen.getByRole('checkbox', { name: 'Active' }));
    submit();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(1));
    expect(sent().cells).toEqual({ Active: null });
  });
});

describe('Province and City', () => {
  const province = f({ id: 'Province', type: 'province' });
  const city = f({ id: 'City', type: 'city', config: { province_field_id: 'Province' } });

  it('changing the province clears the city', () => {
    show(makeForm([province, city]));
    pick(/^Province/, 'Fars');
    pick(/^City/, 'Shiraz');
    expect(screen.getByRole('combobox', { name: 'City: Shiraz' })).toBeTruthy();
    pick(/^Province/, 'Tehran');
    expect(screen.getByRole('combobox', { name: 'City' })).toBeTruthy();
  });

  it('an update form with City alone lists the cities of the row province', async () => {
    const form = makeForm([f({ id: 'Name' }), province, city], { kind: 'update', on: ['Name', 'City'] });
    mocks.row.mockResolvedValue({
      ok: true,
      data: { row: { id: 'row', version: 1, cells: { Name: 'a', Province: '02' }, computed: {}, auto_no: 1 }, table: { id: 't' }, people: {} },
    });
    show(form, 'row');
    const box = await screen.findByRole('combobox', { name: /^City/ });
    expect(screen.getByText('Cities of Fars')).toBeTruthy();
    fireEvent.click(box);
    const list = within(screen.getByRole('listbox'));
    expect(list.getByRole('option', { name: /Shiraz/ })).toBeTruthy();
    expect(list.queryByRole('option', { name: /Rey/ })).toBeNull();
  });
});

describe('phone input', () => {
  it('shows dashes on blur, not while typing', () => {
    show(makeForm([f({ id: 'Phone', type: 'phone' })]));
    const box = screen.getByRole('textbox', { name: 'Phone' }) as HTMLInputElement;
    fireEvent.change(box, { target: { value: '09123456789' } });
    expect(box.value).toBe('09123456789');
    fireEvent.blur(box);
    expect(box.value).toBe('0912-345-6789');
  });
});
