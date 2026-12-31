import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormBuilder } from '@/app/[locale]/(app)/erp/_components/forms/FormBuilder';
import { AutomationConfirmProvider } from '@/app/[locale]/(app)/erp/_components/AutomationConfirm';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { ErpBootstrap, ErpField, ErpForm, FormItem } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ save: vi.fn(), load: vi.fn() }));
vi.mock('@/lib/actions/erp', () => ({
  erpRates: vi.fn(async () => ({ ok: true, data: {} })), erpAccess: vi.fn(async () => ({ ok: true, data: [] })), setFormAccess: vi.fn(),
  saveForm: mocks.save, loadForm: mocks.load, erpLinkOptions: vi.fn(), erpPeople: vi.fn(),
}));
vi.mock('@/components/LinkPending', () => ({ LinkPending: () => null }));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: vi.fn(), push: vi.fn() }) }));

const fld = (id: string, type: ErpField['type'], config: ErpField['config'] = {}, active = true): ErpField =>
  ({ id, table_id: 't', type, name_fa: id, name_en: id, config, position: 1, active });
const opts = ['Open', 'Won', 'Old'].map((id) => ({ id, name_fa: id, name_en: id, color: 'gray' as const, active: id !== 'Old' }));
const item = (field_id: string, show_when?: object): FormItem => ({ t: 'field', field_id, required: false, ...(show_when ? { show_when } : {}) } as FormItem);
const bondRule = { field_id: 'Bond', values: true };
const form = (items: FormItem[], version = 3, fields?: ErpField[]): ErpForm => ({
  id: 'f', table_id: 't', kind: 'update', name_fa: null, name_en: 'Bid', intro_fa: null, intro_en: null, position: 1, active: true, version, linked: {},
  fields: fields ?? [
    fld('Title', 'text'), fld('Bond', 'checkbox'), fld('Amount', 'number'), fld('Days', 'number'), fld('Status', 'single_select', { options: opts }),
    fld('Owner', 'person', { assign: true }), fld('City', 'city'), fld('Gone', 'checkbox', {}, false),
  ],
  items, access: { restricted: false, roles: [] },
  table: { id: 't', name_fa: null, name_en: 'Bids', schema_version: 1, access: 'edit', primary_field_id: 'Title' },
} as unknown as ErpForm);
const boot = {
  caps: { build: true }, me: 'u', currencies: [], forms: [], places: null, modules: [], tables: [],
} as unknown as ErpBootstrap;
const wrap = (f: ErpForm) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <ErpBootstrapProvider value={boot}><AutomationConfirmProvider><FormBuilder initial={f} /></AutomationConfirmProvider></ErpBootstrapProvider>
  </NextIntlClientProvider>,
);
const openRow = (name: string) => fireEvent.click(screen.getAllByRole('button').find((b) => b.hasAttribute('aria-expanded') && b.textContent!.startsWith(name))!);
const picker = () => screen.queryByRole<HTMLSelectElement>('combobox', { name: 'Show only when' });
const save = () => fireEvent.click(screen.getByRole('button', { name: 'Save' }));
const sentItems = (n = 0) => mocks.save.mock.calls[n][0].items as FormItem[];

beforeEach(() => {
  vi.resetAllMocks();
  mocks.save.mockImplementation(async (x) => ({ ok: true, data: { ...form(x.items, x.base_version + 1), access: undefined } }));
});
afterEach(cleanup);

describe('Show only when', () => {
  it('offers the yes/no and single-choice fields of the form, and nothing for fields that must always show', () => {
    wrap(form([item('Title'), item('Bond'), item('Status'), item('Gone'), item('Owner'), item('City')]));
    openRow('Title');
    expect([...picker()!.options].map((o) => o.text)).toEqual(['Always show', '“Bond” is ticked', '“Status” is one of']);
    for (const name of ['Owner', 'City']) { openRow(name); expect(picker()).toBeNull(); }
  });

  it('sets a rule, tags the row and the preview, and saves it with the version it was opened with', async () => {
    wrap(form([item('Bond'), item('Amount')]));
    openRow('Amount');
    fireEvent.change(picker()!, { target: { value: 'Bond' } });
    expect(screen.getAllByText('When Bond is ticked')).toHaveLength(2);
    expect(within(screen.getByRole('complementary')).getByRole('group', { name: 'Amount' })).toBeTruthy();
    save();
    await screen.findByText('Form saved');
    expect(sentItems()).toEqual([item('Bond'), item('Amount', bondRule)]);
    expect(mocks.save.mock.calls[0][0].base_version).toBe(3);
    fireEvent.click(screen.getByRole('button', { name: 'Keep editing' }));
    save();
    await waitFor(() => expect(mocks.save).toHaveBeenCalledTimes(2));
    expect(mocks.save.mock.calls[1][0].base_version).toBe(4);
  });

  it('a list needs an option; retired ones are not offered', async () => {
    wrap(form([item('Status'), item('Amount')]));
    openRow('Amount');
    fireEvent.change(picker()!, { target: { value: 'Status' } });
    expect(screen.queryByRole('checkbox', { name: /Old/ })).toBeNull();
    save();
    expect(screen.getByText('Choose at least one option.')).toBeTruthy();
    expect(mocks.save).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole('checkbox', { name: 'Won' }));
    expect(screen.getAllByText('When Status is Won')).toHaveLength(2);
    save();
    await waitFor(() => expect(mocks.save).toHaveBeenCalled());
    expect(sentItems()[1]).toEqual(item('Amount', { field_id: 'Status', values: ['Won'] }));
  });

  it('"Always show" removes one rule', async () => {
    wrap(form([item('Bond'), item('Amount', bondRule), item('Days', bondRule)]));
    openRow('Amount');
    fireEvent.change(picker()!, { target: { value: '' } });
    save();
    await waitFor(() => expect(mocks.save).toHaveBeenCalled());
    expect(sentItems()).toEqual([item('Bond'), item('Amount'), item('Days', bondRule)]);
  });

  it('removing the field others look at asks first and takes their rules along', async () => {
    wrap(form([item('Bond'), item('Amount', bondRule), item('Days', bondRule)]));
    fireEvent.click(screen.getByRole('button', { name: 'Remove: Bond' }));
    const dialog = within(screen.getByRole('dialog', { name: 'Remove “Bond” from the form?' }));
    expect(dialog.getByText(/Amount and Days/)).toBeTruthy();
    fireEvent.click(dialog.getByRole('button', { name: 'Cancel' }));
    expect(screen.getByRole('button', { name: 'Remove: Bond' })).toBeTruthy();
    fireEvent.click(screen.getByRole('button', { name: 'Remove: Bond' }));
    fireEvent.click(within(screen.getByRole('dialog')).getByRole('button', { name: 'Remove' }));
    save();
    await waitFor(() => expect(mocks.save).toHaveBeenCalled());
    expect(sentItems()).toEqual([item('Amount'), item('Days')]);
  });

  it('a field others look at cannot get a rule itself', () => {
    wrap(form([item('Bond'), item('Status'), item('Amount', bondRule)]));
    openRow('Bond');
    expect(picker()).toBeNull();
    expect(screen.getByText(/Other fields of this form depend on this one/)).toBeTruthy();
  });

  it('marks a broken rule and lets it be replaced', () => {
    wrap(form([item('Bond'), item('Amount', { field_id: 'Gone', values: true })]));
    expect(screen.getAllByText('Rule does not work: always shown').length).toBeGreaterThan(0);
    openRow('Amount');
    expect(screen.getByText(/The field or option this rule uses is gone/)).toBeTruthy();
    fireEvent.change(picker()!, { target: { value: 'Bond' } });
    expect(screen.queryByText('Rule does not work: always shown')).toBeNull();
  });
});

describe('saved somewhere else meanwhile', () => {
  it('says so, and Reload brings the newer rules and version into the open page', async () => {
    wrap(form([item('Bond'), item('Amount')]));
    mocks.save.mockResolvedValueOnce({ ok: false, code: 'conflict', reason: 'form' });
    save();
    expect(await screen.findByText(/This form was changed somewhere else/)).toBeTruthy();
    mocks.load.mockResolvedValue({ ok: true, data: form([item('Bond'), item('Amount', bondRule)], 9) });
    fireEvent.click(screen.getByRole('button', { name: 'Reload' }));
    await waitFor(() => expect(screen.queryByText(/changed somewhere else/)).toBeNull());
    expect(screen.getAllByText('When Bond is ticked')).toHaveLength(2);
    save();
    await screen.findByText('Form saved');
    expect(mocks.save.mock.calls[1][0]).toMatchObject({ base_version: 9, items: [item('Bond'), item('Amount', bondRule)] });
  });
});
