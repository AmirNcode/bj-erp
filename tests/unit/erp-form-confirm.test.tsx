import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormFill } from '@/app/[locale]/(app)/erp/_components/forms/FormFill';
import { FormBuilder } from '@/app/[locale]/(app)/erp/_components/forms/FormBuilder';
import { AutomationConfirmProvider } from '@/app/[locale]/(app)/erp/_components/AutomationConfirm';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { ConfirmPlan, ErpBootstrap, ErpField, ErpForm } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({
  submit: vi.fn(), row: vi.fn(), seen: vi.fn(), access: vi.fn(), setAccess: vi.fn(), saveForm: vi.fn(),
}));
vi.mock('@/lib/actions/erp', () => ({
  erpRates: vi.fn(async () => ({ ok: true, data: {} })),
  submitForm: mocks.submit, erpRow: mocks.row, erpSeen: mocks.seen, loadForm: vi.fn(), erpLinkOptions: vi.fn(),
  erpFormRows: vi.fn(), erpPeople: vi.fn(), erpAccess: mocks.access, setFormAccess: mocks.setAccess, saveForm: mocks.saveForm,
}));
vi.mock('@/components/LinkPending', () => ({ LinkPending: () => null }));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));

const f = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});

function makeForm(over: Partial<ErpForm> = {}): ErpForm {
  return {
    id: 'form', table_id: 't', kind: 'create', name_fa: null, name_en: 'New Inquiry', intro_fa: null, intro_en: null,
    position: 1, active: true, version: 1, linked: {},
    items: [{ t: 'field', field_id: 'Title', required: true }, { t: 'field', field_id: 'Names', required: false }],
    fields: [f({ id: 'Title' }), f({ id: 'Names', type: 'names' })],
    table: { id: 't', name_fa: null, name_en: 'Inquiries', schema_version: 1, access: 'form', primary_field_id: 'Title' },
    ...over,
  } as unknown as ErpForm;
}

const boot = {
  caps: { build: true }, me: 'u', currencies: [], forms: [], places: null,
  modules: [], tables: [{ id: 'sales', name_fa: null, name_en: 'Sales', module_id: 'm' }],
} as unknown as ErpBootstrap;

const wrap = (ui: React.ReactNode) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <ErpBootstrapProvider value={boot}><AutomationConfirmProvider>{ui}</AutomationConfirmProvider></ErpBootstrapProvider>
  </NextIntlClientProvider>,
);

const plan: ConfirmPlan = {
  token: 'tok',
  creates: [{
    rule: { name_fa: null, name_en: 'Bid' }, why: 'reached',
    source: { table: { name_fa: null, name_en: 'Inquiries' }, auto_no: 7, title: 'X' },
    trigger: { field: { name_fa: null, name_en: 'Status' }, value: { name_fa: null, name_en: 'Bid' } },
    target: { name_fa: null, name_en: 'Sales' }, names: ['Alpha'], notes: [],
  }],
};
const saved = { id: 'r1', version: 1, auto_no: 7, cells: {}, computed: {}, created_at: '', created_by: null, updated_at: '', updated_by: null };

const typeTitle = (v = 'Pump') => fireEvent.change(screen.getByRole('textbox', { name: 'Title' }), { target: { value: v } });
const submit = () => fireEvent.click(screen.getByRole('button', { name: 'Submit' }));

beforeEach(() => {
  vi.clearAllMocks();
  mocks.seen.mockResolvedValue({ ok: true, data: null });
});
afterEach(cleanup);

describe('confirmation on submit', () => {
  it('asks, then repeats the same attempt with the token and lists what was created', async () => {
    mocks.submit
      .mockResolvedValueOnce({ ok: false, code: 'confirm', plan })
      .mockResolvedValueOnce({ ok: true, data: { ...saved, created: [{ id: 'c1', table_id: 'sales', p: 'Alpha', auto_no: 3, title: 'Alpha' }] } });
    wrap(<FormFill form={makeForm()} rowId={null} />);
    typeTitle();
    submit();
    fireEvent.click(await screen.findByRole('button', { name: /^Create 1 entry$/ }));
    await screen.findByRole('heading', { name: 'Row added' });
    const [a, b] = mocks.submit.mock.calls.map((c) => c[0]);
    expect(a.confirm).toBeNull();
    expect(b.confirm).toBe('tok');
    expect(b.clientOp).toBe(a.clientOp);
    expect(b.rowId).toBe(a.rowId);
    expect(screen.getByRole('link', { name: 'Alpha' }).getAttribute('href')).toContain('/erp/t/sales?row=c1');
  });

  it('Cancel keeps the form and its values, no error, and the next Submit repeats the same row id and op', async () => {
    mocks.submit.mockResolvedValue({ ok: false, code: 'confirm', plan });
    wrap(<FormFill form={makeForm()} rowId={null} />);
    typeTitle('Pump');
    submit();
    fireEvent.click(await screen.findByRole('button', { name: 'Cancel' }));
    await waitFor(() => expect(screen.queryByRole('button', { name: 'Cancel' })).toBeNull());
    expect(screen.queryByRole('alert')).toBeNull();
    expect((screen.getByRole('textbox', { name: 'Title' }) as HTMLInputElement).value).toBe('Pump');
    submit();
    fireEvent.click(await screen.findByRole('button', { name: 'Cancel' }));
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(2));
    const [a, b] = mocks.submit.mock.calls.map((c) => c[0]);
    expect(b.clientOp).toBe(a.clientOp);
    expect(b.rowId).toBe(a.rowId);
  });

  it('a repeated plan with the same token is a failed submit that keeps the attempt', async () => {
    mocks.submit.mockResolvedValue({ ok: false, code: 'confirm', plan });
    wrap(<FormFill form={makeForm()} rowId={null} />);
    typeTitle();
    submit();
    fireEvent.click(await screen.findByRole('button', { name: /^Create 1 entry$/ }));
    await screen.findByRole('alert');
    submit();
    fireEvent.click(await screen.findByRole('button', { name: 'Cancel' }));
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(3));
    const ops = new Set(mocks.submit.mock.calls.map((c) => c[0].clientOp));
    expect(ops.size).toBe(1);
  });

  it('shows an invalid error about a field that is not on the form as the alert', async () => {
    mocks.submit.mockResolvedValue({ ok: false, code: 'invalid', reason: 'bad_value', field_id: 'Hidden' });
    wrap(<FormFill form={makeForm()} rowId={null} />);
    typeTitle();
    submit();
    expect(await screen.findByRole('alert')).toBeTruthy();
  });
});

describe('name list on a form', () => {
  it('is sent as NameItem[] with blank boxes dropped, and an empty list sends nothing', async () => {
    mocks.submit.mockResolvedValue({ ok: true, data: saved });
    wrap(<FormFill form={makeForm()} rowId={null} />);
    typeTitle();
    fireEvent.click(screen.getByRole('button', { name: 'Add name' }));
    fireEvent.click(screen.getByRole('button', { name: 'Add name' }));
    fireEvent.change(screen.getByRole('textbox', { name: 'Name 1' }), { target: { value: ' Alpha ' } });
    submit();
    await screen.findByRole('heading', { name: 'Row added' });
    const cells = mocks.submit.mock.calls[0][0].cells;
    expect(cells.Names).toHaveLength(1);
    expect(cells.Names[0]).toMatchObject({ text: 'Alpha' });
    expect(typeof cells.Names[0].id).toBe('string');
  });

  it('boxes with no text count as empty for a required list', async () => {
    const form = makeForm({
      items: [{ t: 'field', field_id: 'Title', required: false }, { t: 'field', field_id: 'Names', required: true }],
    });
    wrap(<FormFill form={form} rowId={null} />);
    fireEvent.click(screen.getByRole('button', { name: 'Add name' }));
    submit();
    expect(await screen.findByText(en.erp.errors.required)).toBeTruthy();
    expect(mocks.submit).not.toHaveBeenCalled();
  });
});

describe('Who can use this form', () => {
  const rows = [
    { role_id: 'r1', name: 'BDM', erp: true, level: 'form' },
    { role_id: 'r2', name: 'Clerk', erp: true, level: 'view' },
    { role_id: 'r3', name: 'Old', erp: true, level: 'view' },
  ];
  const builder = (access: { restricted: boolean; roles: string[] }) =>
    wrap(<FormBuilder initial={makeForm({ access })} />);

  beforeEach(() => {
    mocks.access.mockResolvedValue({ ok: true, data: rows });
    mocks.saveForm.mockImplementation(async () => ({ ok: true, data: makeForm() }));
    mocks.setAccess.mockResolvedValue({ ok: true, data: null });
  });

  it('saves the form only, when access did not change', async () => {
    builder({ restricted: false, roles: [] });
    await screen.findByText(en.erp.forms.whoAll);
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(mocks.saveForm).toHaveBeenCalled());
    expect(mocks.setAccess).not.toHaveBeenCalled();
  });

  it('saves the chosen roles after the form, offering Form-level roles and marking a lost one', async () => {
    builder({ restricted: false, roles: ['r3'] });
    fireEvent.click(await screen.findByRole('radio', { name: en.erp.forms.whoRoles }));
    expect(await screen.findByRole('checkbox', { name: 'BDM' })).toBeTruthy();
    expect(screen.queryByRole('checkbox', { name: 'Clerk' })).toBeNull();
    expect(screen.getByRole('checkbox', { name: 'Old (no Forms access to this table)' })).toBeTruthy();
    fireEvent.click(screen.getByRole('checkbox', { name: 'BDM' }));
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(mocks.setAccess).toHaveBeenCalledWith('form', true, ['r3', 'r1']));
    expect(mocks.saveForm.mock.invocationCallOrder[0]).toBeLessThan(mocks.setAccess.mock.invocationCallOrder[0]);
  });

  it('a refused role limit shows its error and never says the form is saved', async () => {
    mocks.setAccess.mockResolvedValue({ ok: false, code: 'forbidden' });
    builder({ restricted: true, roles: ['r1'] });
    fireEvent.click(await screen.findByRole('radio', { name: en.erp.forms.whoAll }));
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    expect(await screen.findByText(en.erp.errors.forbidden)).toBeTruthy();
    expect(screen.queryByText(en.erp.forms.savedTitle)).toBeNull();
  });

  it('warns when limited and nothing is chosen', async () => {
    builder({ restricted: true, roles: [] });
    expect(await screen.findByText(en.erp.forms.whoNone)).toBeTruthy();
  });
});
