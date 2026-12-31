import { act, cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormFill } from '@/app/[locale]/(app)/erp/_components/forms/FormFill';
import { AutomationConfirmProvider } from '@/app/[locale]/(app)/erp/_components/AutomationConfirm';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { CellValue, ErpBootstrap, ErpError, ErpField, ErpForm, FormItem } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ submit: vi.fn(), row: vi.fn(), load: vi.fn() }));
vi.mock('@/lib/actions/erp', () => ({
  erpRates: vi.fn(async () => ({ ok: true, data: {} })), erpSeen: vi.fn(async () => ({ ok: true, data: null })),
  submitForm: mocks.submit, erpRow: mocks.row, loadForm: mocks.load, erpLinkOptions: vi.fn(), erpFormRows: vi.fn(), erpPeople: vi.fn(),
}));
vi.mock('@/components/LinkPending', () => ({ LinkPending: () => null }));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));

const fld = (id: string, type: ErpField['type'], config: ErpField['config'] = {}): ErpField =>
  ({ id, table_id: 't', type, name_fa: id, name_en: id, config, position: 1, active: true });
const box = { show_when: { field_id: 'Bond', values: true as const } };
const item = (field_id: string, over: object = {}): FormItem => ({ t: 'field', field_id, required: false, ...over });
const opts = ['Open', 'Won'].map((id) => ({ id, name_fa: id, name_en: id, color: 'gray' as const, active: true }));

const makeForm = (over: Partial<ErpForm> = {}): ErpForm => ({
  id: 'form', table_id: 't', kind: 'update', name_fa: null, name_en: 'Bid', intro_fa: null, intro_en: null, position: 1, active: true,
  version: 1, linked: {}, created_at: '', created_by: null, updated_at: '', updated_by: null,
  fields: [
    fld('Title', 'text'), fld('Bond', 'checkbox'), fld('Amount', 'number'), fld('Days', 'number'), fld('Status', 'single_select', { options: opts }), fld('Note', 'text'),
  ],
  items: [
    item('Title'), item('Bond'), item('Amount', { ...box, label_en: 'Bond amount' }), item('Days', { ...box, required: true }),
    item('Status'), item('Note', { show_when: { field_id: 'Status', values: ['Won'] } }),
  ],
  table: { id: 't', name_fa: null, name_en: 'Bids', schema_version: 1, access: 'form', primary_field_id: 'Title' },
  ...over,
} as ErpForm);

const boot = {
  caps: { build: false }, me: 'u', currencies: [], forms: [], places: null, modules: [], tables: [],
} as unknown as ErpBootstrap;
const detail = (cells: Record<string, CellValue>, version = 1) => ({ ok: true, data: {
  row: { id: 'r1', version, auto_no: 7, cells, computed: {}, created_at: '', created_by: null, updated_at: '', updated_by: null },
  people: {}, table: { id: 't' },
} });
const stored = { Title: 'Pump', Bond: true, Amount: 100, Days: 30, Status: 'Won', Note: 'n' };

const open = async (form = makeForm(), cells: Record<string, CellValue> = stored) => {
  mocks.row.mockResolvedValue(detail(cells));
  render(
    <NextIntlClientProvider locale="en" messages={en}>
      <ErpBootstrapProvider value={boot}><AutomationConfirmProvider>
        <FormFill form={form} rowId={form.kind === 'update' ? 'r1' : null} />
      </AutomationConfirmProvider></ErpBootstrapProvider>
    </NextIntlClientProvider>,
  );
  await screen.findByRole('textbox', { name: 'Title' });
};
const bond = () => screen.getByRole<HTMLInputElement>('checkbox', { name: 'Bond' });
const amount = () => screen.queryByRole<HTMLInputElement>('textbox', { name: 'Bond amount' });
const type = (name: string, value: string) => fireEvent.change(screen.getByRole('textbox', { name }), { target: { value } });
const press = (name: string) => fireEvent.click(screen.getByRole('button', { name }));
const save = () => press('Save changes');
const sent = (n = 0) => mocks.submit.mock.calls[n][0].cells;
const refuse = (e: Partial<ErpError>) => mocks.submit.mockResolvedValueOnce({ ok: false, code: 'invalid', ...e });
const BANNER = /This record changed while you were filling the form/;
const QUESTION = 'Unticking “Bond” will clear Bond amount and Days. Continue?';

beforeEach(() => { vi.resetAllMocks(); mocks.submit.mockResolvedValue({ ok: false, code: 'unknown' }); });
afterEach(cleanup);

describe('unticking the box', () => {
  it.each([
    ['No', () => press('No')],
    ['Escape', () => fireEvent.keyDown(screen.getByRole('dialog'), { key: 'Escape' })],
  ])('%s keeps the tick and the amount', async (_n, close) => {
    await open();
    fireEvent.click(bond());
    expect(screen.getByRole('dialog', { name: QUESTION })).toBeTruthy();
    close();
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
    expect(bond().checked).toBe(true);
    expect(amount()!.value).toContain('100');
    save();
    expect(screen.getByText('Nothing changed yet.')).toBeTruthy();
    expect(mocks.submit).not.toHaveBeenCalled();
  });

  it('Yes clears the fields, sends nulls and lists them as changed', async () => {
    await open();
    mocks.submit.mockResolvedValueOnce({ ok: true, data: detail({ Title: 'Pump' }, 2).data.row });
    fireEvent.click(bond());
    press('Yes');
    expect(bond().checked).toBe(false);
    expect(amount()).toBeNull();
    save();
    await screen.findByText('What changed');
    expect(sent()).toEqual({ Bond: null, Amount: null, Days: null });
    expect(screen.getByText('Bond amount')).toBeTruthy();
    expect(screen.getByText('100')).toBeTruthy();
  });

  it('ticking shows the fields; with nothing in them unticking does not ask', async () => {
    await open(makeForm(), { Title: 'Pump' });
    expect(amount()).toBeNull();
    fireEvent.click(bond());
    expect(amount()).toBeTruthy();
    fireEvent.click(bond());
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(amount()).toBeNull();
  });

  it('text that does not parse is asked about, then neither blocks the submit nor comes back', async () => {
    await open(makeForm(), { Title: 'Pump' });
    fireEvent.click(bond());
    type('Bond amount', 'abc');
    fireEvent.click(bond());
    press('Yes');
    type('Title', 'Valve');
    save();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalled());
    expect(sent()).toEqual({ Title: 'Valve' });
    fireEvent.click(bond());
    expect(amount()!.value).toBe('');
    expect(amount()!.getAttribute('aria-invalid')).toBeNull();
  });

  it('a list asks with its own wording', async () => {
    await open();
    fireEvent.click(screen.getByRole('combobox', { name: /^Status/ }));
    fireEvent.click(await screen.findByRole('option', { name: /Open/ }));
    expect(screen.getByRole('dialog', { name: 'Changing “Status” will clear Note. Continue?' })).toBeTruthy();
  });
});

describe('answers about what the page hides', () => {
  const start = async () => { await open(makeForm(), { Title: 'Pump', Status: 'Won' }); type('Title', 'Mine'); };
  it.each<[string, Partial<ErpError>]>([
    ['a visibility conflict', { code: 'conflict', reason: 'visibility' }],
    ['required', { reason: 'required', names: ['Days'] }],
    ['bad_value', { reason: 'bad_value', field_id: 'Amount' }],
    ['a cell conflict', { code: 'conflict', reason: 'cell', conflicts: [{ field_id: 'Amount' }] as never }],
    ['a field made an assignment', { code: 'forbidden', field_id: 'Title' }],
  ])('%s shows only the banner', async (_n, e) => {
    await start();
    refuse(e);
    save();
    expect(await screen.findByText(BANNER)).toBeTruthy();
    expect(screen.getAllByRole('alert')).toHaveLength(1);
  });

  it('Reload keeps own edits, drops nulls that came from hiding, and Submit asks about the new value', async () => {
    await open();
    type('Title', 'Mine');
    fireEvent.click(bond());
    press('Yes');
    refuse({ code: 'conflict', reason: 'visibility' });
    save();
    await screen.findByText(BANNER);
    mocks.load.mockResolvedValue({ ok: true, data: makeForm({ version: 2 }) });
    mocks.row.mockResolvedValue(detail({ ...stored, Title: 'Theirs', Amount: 500 }, 2));
    press('Reload');
    await waitFor(() => expect(screen.queryByText(BANNER)).toBeNull());
    expect(screen.getByRole<HTMLInputElement>('textbox', { name: 'Title' }).value).toBe('Mine');
    expect(bond().checked).toBe(false);
    save();
    const q = 'Saving will clear Bond amount and Days, because the form now hides it. Continue?';
    expect(screen.getByRole('dialog', { name: q })).toBeTruthy();
    press('No');
    expect(mocks.submit).toHaveBeenCalledTimes(1);
    save();
    press('Yes');
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(2));
    expect(sent(1)).toEqual({ Title: 'Mine', Bond: null, Amount: null, Days: null });
    expect(mocks.submit.mock.calls[1][0].baseVersion).toBe(2);
  });

  it('Reload names own entries of a field the record now hides', async () => {
    await open();
    type('Bond amount', '101');
    type('Title', 'Mine');
    refuse({ code: 'conflict', reason: 'visibility' });
    save();
    await screen.findByText(BANNER);
    mocks.load.mockResolvedValue({ ok: true, data: makeForm({ version: 2 }) });
    mocks.row.mockResolvedValue(detail({ Title: 'Pump' }, 2));
    press('Reload');
    expect(await screen.findByText(/Your entries for Bond amount were not kept/)).toBeTruthy();
    save();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(2));
    expect(sent(1)).toEqual({ Title: 'Mine' });
  });

  it('"Use mine" after a Yes for 100 asks again when the record holds 500', async () => {
    await open();
    type('Title', 'Mine');
    fireEvent.click(bond());
    press('Yes');
    refuse({ code: 'conflict', reason: 'cell', conflicts: [{ field_id: 'Title', value: 'Theirs', at: '2026-01-01T00:00:00Z', by: null, name: 'A' }] as never });
    save();
    mocks.row.mockResolvedValue(detail({ ...stored, Title: 'Theirs', Amount: 500 }, 2));
    fireEvent.click(await screen.findByRole('button', { name: 'Use mine' }));
    expect(await screen.findByRole('dialog', { name: /Saving will clear Bond amount and Days/ })).toBeTruthy();
    press('No');
    expect(mocks.submit).toHaveBeenCalledTimes(1);
    save();
    press('Yes');
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(2));
    expect(sent(1)).toMatchObject({ Title: 'Mine', Amount: null });
  });

  it('"Use mine" on one of two conflicts waits for the answer about the other', async () => {
    await open();
    type('Title', 'Mine');
    type('Bond amount', '101');
    const clash = (field_id: string, value: CellValue) => ({ field_id, value, at: '2026-01-01T00:00:00Z', by: null, name: 'A' });
    refuse({ code: 'conflict', reason: 'cell', conflicts: [clash('Title', 'Theirs'), clash('Amount', 500)] as never });
    save();
    mocks.row.mockResolvedValue(detail({ ...stored, Title: 'Theirs', Amount: 500 }, 2));
    fireEvent.click((await screen.findAllByRole('button', { name: 'Use mine' }))[0]);
    await waitFor(() => expect(screen.getAllByRole('button', { name: 'Use mine' })).toHaveLength(1));
    save();
    expect(document.activeElement).toBe(screen.getByRole('button', { name: 'Keep theirs' }));
    expect(mocks.submit).toHaveBeenCalledTimes(1);
    type('Bond amount', 'abc');
    expect(amount()!.getAttribute('aria-invalid')).toBe('true');
    press('Keep theirs');
    await waitFor(() => expect(amount()!.value).toContain('500'));
    expect(amount()!.getAttribute('aria-invalid')).toBeNull();
    save();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(2));
    expect(sent(1)).toEqual({ Title: 'Mine' });
  });
});

describe('a new row inside a sub-form', () => {
  const child = makeForm({ id: 'child', kind: 'create', name_en: 'New bond', table_id: 'c' });
  const parent = () => makeForm({
    kind: 'create', subforms: { child },
    fields: [fld('Title', 'text'), fld('Links', 'link', { target_table_id: 'c', multiple: true })],
    items: [item('Title'), item('Links', { new_form: 'child' })],
  });
  const panel = () => within(screen.getByRole('group', { name: 'New bond' }));
  const start = async () => {
    await open(parent());
    press('+ New bond');
    fireEvent.click(panel().getByRole('checkbox', { name: 'Bond' }));
    fireEvent.change(panel().getByRole('textbox', { name: 'Bond amount' }), { target: { value: '5' } });
  };

  it('asks the same question about its own fields', async () => {
    await start();
    fireEvent.click(panel().getByRole('checkbox', { name: 'Bond' }));
    expect(screen.getByRole('dialog', { name: 'Unticking “Bond” will clear Bond amount. Continue?' })).toBeTruthy();
    press('No');
    expect(panel().getByRole<HTMLInputElement>('checkbox', { name: 'Bond' }).checked).toBe(true);
    fireEvent.click(panel().getByRole('checkbox', { name: 'Bond' }));
    press('Yes');
    expect(panel().queryByRole('textbox', { name: 'Bond amount' })).toBeNull();
  });

  it('an answer about a field it hides shows the banner', async () => {
    await start();
    fireEvent.click(panel().getByRole('checkbox', { name: 'Bond' }));
    press('Yes');
    fireEvent.change(panel().getByRole('textbox', { name: 'Title' }), { target: { value: 'x' } });
    const id = () => mocks.submit.mock.calls[0][0].newRows[0].id;
    mocks.submit.mockImplementationOnce(async (x) => ({ ok: false, code: 'invalid', reason: 'required', names: ['Days'], new_row: x.newRows[0].id }));
    await act(async () => press('Submit'));
    expect(await screen.findByText(BANNER)).toBeTruthy();
    expect(id()).toBeTruthy();
    expect(screen.getAllByRole('alert')).toHaveLength(1);
  });
});
