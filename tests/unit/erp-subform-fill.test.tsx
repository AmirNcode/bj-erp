import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormFill } from '@/app/[locale]/(app)/erp/_components/forms/FormFill';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { ErpBootstrap, ErpField, ErpForm } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ submit: vi.fn() }));
vi.mock('@/lib/actions/erp', () => ({
  erpRates: vi.fn(async () => ({ ok: true, data: {} })),
  submitForm: mocks.submit, erpRow: vi.fn(), loadForm: vi.fn(), erpLinkOptions: vi.fn(), erpFormRows: vi.fn(), erpPeople: vi.fn(),
  erpSeen: vi.fn(async () => ({ ok: true })),
}));
vi.mock('@/components/LinkPending', () => ({ LinkPending: () => null }));
// The picker itself is covered elsewhere: one button picks the existing row "Existing".
vi.mock('@/app/[locale]/(app)/erp/_components/grid/editors/LinkPicker', () => ({
  LinkPicker: ({ selected, multiple, onDone }: {
    selected: { id: string }[]; multiple: boolean; onDone: (r: unknown) => void;
  }) => (
    <button type="button" onClick={() => onDone({
      ids: multiple ? [...selected.map((s) => s.id), 'ex'] : ['ex'], added: ['ex'], removed: [], labels: { ex: 'Existing' },
    })}>pick existing</button>
  ),
}));

const f = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});

function makeForm(o: { childRequired?: boolean; peopleRequired?: boolean; multiple?: boolean; childDefault?: boolean } = {}): ErpForm {
  const base = { intro_fa: null, intro_en: null, kind: 'create', position: 1, active: true, linked: {} };
  const child = {
    ...base, id: 'child', table_id: 'contacts', name_fa: 'New Contact', name_en: 'New Contact', version: 1,
    items: [
      { t: 'field', field_id: 'Full Name', required: !!o.childRequired },
      { t: 'field', field_id: 'Phone Number', required: false },
      ...(o.childDefault ? [{ t: 'field', field_id: 'Active', required: false }] : []),
    ],
    fields: [f({ id: 'Full Name' }), f({ id: 'Phone Number', type: 'phone' }),
      ...(o.childDefault ? [f({ id: 'Active', type: 'checkbox', config: { default: true } })] : [])],
    table: { id: 'contacts', name_fa: 'Contacts', name_en: 'Contacts', schema_version: 1, access: 'form', primary_field_id: 'Full Name' },
  };
  return {
    ...base, id: 'parent', table_id: 'customers', name_fa: 'New Customer', name_en: 'New Customer', version: 1,
    items: [
      { t: 'field', field_id: 'Company Name', required: true },
      { t: 'field', field_id: 'Key People', required: !!o.peopleRequired, new_form: 'child' },
    ],
    fields: [
      f({ id: 'Company Name' }),
      f({ id: 'Key People', type: 'link', config: { multiple: o.multiple !== false, owner: true, target_table_id: 'contacts' } }),
    ],
    table: { id: 'customers', name_fa: 'Customers', name_en: 'Customers', schema_version: 1, access: 'form', primary_field_id: 'Company Name' },
    subforms: { child },
  } as unknown as ErpForm;
}

const boot = { caps: { build: false }, me: 'u', modules: [], tables: [], currencies: [], forms: [], places: null } as unknown as ErpBootstrap;
const show = (form: ErpForm) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <ErpBootstrapProvider value={boot}><FormFill form={form} rowId={null} /></ErpBootstrapProvider>
  </NextIntlClientProvider>,
);

const REQUIRED = en.erp.errors.required;
const panels = () => screen.queryAllByRole('group', { name: 'New Contact' });
const inPanel = () => within(panels()[0]);
const addNew = () => screen.getByRole('button', { name: '+ New Contact' });
const fill = (scope: { getByRole: typeof screen.getByRole }, name: string, value: string) =>
  fireEvent.change(scope.getByRole('textbox', { name }), { target: { value } });
const done = () => fireEvent.click(inPanel().getByRole('button', { name: 'Done' }));
const submit = () => fireEvent.click(screen.getByRole('button', { name: 'Submit' }));
const chips = () => screen.queryAllByRole('button', { name: /^Edit / });
const sent = () => mocks.submit.mock.calls[0][0];

beforeEach(() => {
  vi.clearAllMocks();
  mocks.submit.mockResolvedValue({ ok: true, data: { id: 'r', cells: {}, computed: {}, auto_no: 1, new_rows: [] } });
});
afterEach(cleanup);

describe('one sub-form at a time', () => {
  it('New Contact does nothing while a sub-form is open, empty or half filled', () => {
    show(makeForm());
    fireEvent.click(addNew());
    fireEvent.click(addNew());
    fireEvent.click(addNew());
    expect(panels()).toHaveLength(1);
    expect(chips()).toHaveLength(0);
    fill(inPanel(), 'Full Name', 'Sara');
    expect(addNew().getAttribute('aria-disabled')).toBe('true');
    fireEvent.click(addNew());
    expect((inPanel().getByRole('textbox', { name: 'Full Name' }) as HTMLInputElement).value).toBe('Sara');
    expect(chips()).toHaveLength(0);
  });

  it('Done adds the chip, then another one can be added', () => {
    show(makeForm());
    fireEvent.click(addNew());
    fill(inPanel(), 'Full Name', 'Sara');
    done();
    expect(panels()).toHaveLength(0);
    expect(chips()).toHaveLength(1);
    fireEvent.click(addNew());
    expect(panels()).toHaveLength(1);
    expect((inPanel().getByRole('textbox', { name: 'Full Name' }) as HTMLInputElement).value).toBe('');
  });

  it('Done on an empty sub-form keeps it open and says why', () => {
    show(makeForm());
    fireEvent.click(addNew());
    done();
    expect(panels()).toHaveLength(1);
    expect(inPanel().getByRole('alert').textContent).toBe(en.erp.forms.newEmpty);
    fill(inPanel(), 'Full Name', 'S');
    expect(inPanel().queryByRole('alert')).toBeNull();
  });
});

describe('Add existing while a sub-form is open', () => {
  it('adds the row and keeps the sub-form with its entries', () => {
    show(makeForm());
    fireEvent.click(addNew());
    fill(inPanel(), 'Full Name', 'Sara');
    fireEvent.click(screen.getByRole('button', { name: 'Key People: Add' }));
    fireEvent.click(screen.getByRole('button', { name: 'pick existing' }));
    expect(screen.getByText('Existing')).toBeTruthy();
    expect((inPanel().getByRole('textbox', { name: 'Full Name' }) as HTMLInputElement).value).toBe('Sara');
  });

  it('a single link asks before the picked row replaces the new one', () => {
    show(makeForm({ multiple: false }));
    fireEvent.click(addNew());
    fill(inPanel(), 'Full Name', 'Sara');
    fireEvent.click(screen.getByRole('button', { name: 'Key People: Add' }));
    fireEvent.click(screen.getByRole('button', { name: 'pick existing' }));
    expect(screen.getByRole('dialog')).toBeTruthy();
    expect(screen.queryByText('Existing')).toBeNull();
  });
});

describe('Submit with a sub-form open', () => {
  it('an empty sub-form on a single link leaves the picked row in place', async () => {
    show(makeForm({ multiple: false, peopleRequired: true }));
    fill(screen, 'Company Name', 'ACME');
    fireEvent.click(screen.getByRole('button', { name: 'Key People: Add' }));
    fireEvent.click(screen.getByRole('button', { name: 'pick existing' }));
    fireEvent.click(addNew());
    submit();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalled());
    expect(sent().cells['Key People']).toEqual(['ex']);
    expect(sent().newRows).toEqual([]);
  });
  it('sends a half-filled sub-form whose required fields are filled', async () => {
    show(makeForm({ childRequired: true, peopleRequired: true }));
    fill(screen, 'Company Name', 'ACME');
    fireEvent.click(addNew());
    fill(inPanel(), 'Full Name', 'Sara');
    submit();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(1));
    expect(sent().newRows).toHaveLength(1);
    expect(sent().newRows[0].cells).toEqual({ 'Full Name': 'Sara' });
    expect(sent().cells['Key People']).toEqual([sent().newRows[0].id]);
  });

  it('shows Required in the main form and in the half-filled sub-form together', () => {
    show(makeForm({ childRequired: true }));
    fireEvent.click(addNew());
    fill(inPanel(), 'Phone Number', '09123456789');
    submit();
    expect(mocks.submit).not.toHaveBeenCalled();
    expect(inPanel().getAllByText(REQUIRED)).toHaveLength(1);
    expect(screen.getAllByText(REQUIRED)).toHaveLength(2);
  });

  it('ignores an empty sub-form', async () => {
    show(makeForm({ childRequired: true }));
    fill(screen, 'Company Name', 'ACME');
    fireEvent.click(addNew());
    submit();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(1));
    expect(sent().newRows).toEqual([]);
    expect(sent().cells).toEqual({ 'Company Name': 'ACME' });
  });

  it('an empty sub-form does not satisfy a required link', () => {
    show(makeForm({ peopleRequired: true }));
    fill(screen, 'Company Name', 'ACME');
    fireEvent.click(addNew());
    submit();
    expect(mocks.submit).not.toHaveBeenCalled();
    expect(screen.getAllByText(REQUIRED)).toHaveLength(1);
    expect(panels()).toHaveLength(1);
  });

  it('a sub-form holding only an invalid entry is not empty: it blocks Submit', () => {
    show(makeForm());
    fill(screen, 'Company Name', 'ACME');
    fireEvent.click(addNew());
    fill(inPanel(), 'Phone Number', 'abc');
    submit();
    expect(mocks.submit).not.toHaveBeenCalled();
    expect(inPanel().getByRole('alert')).toBeTruthy();
  });
});

describe('a sub-form that holds only its defaults', () => {
  it('starts with the default, is ignored on Submit', async () => {
    show(makeForm({ childDefault: true }));
    fill(screen, 'Company Name', 'ACME');
    fireEvent.click(addNew());
    expect((inPanel().getByRole('checkbox', { name: 'Active' }) as HTMLInputElement).checked).toBe(true);
    submit();
    await waitFor(() => expect(mocks.submit).toHaveBeenCalledTimes(1));
    expect(sent().newRows).toEqual([]);
  });

  it('Done refuses it as empty', () => {
    show(makeForm({ childDefault: true }));
    fireEvent.click(addNew());
    done();
    expect(panels()).toHaveLength(1);
    expect(inPanel().getByRole('alert').textContent).toBe(en.erp.forms.newEmpty);
  });
});
