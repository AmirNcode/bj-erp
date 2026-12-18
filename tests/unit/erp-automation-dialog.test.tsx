import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { AutomationBuilder } from '@/app/[locale]/(app)/erp/_components/build/AutomationBuilder';
import { ModuleAutomations } from '@/app/[locale]/(app)/erp/_components/build/ModuleAutomations';
import { sourceKinds } from '@/app/[locale]/(app)/erp/_components/build/FillRows';
import { useBuilderUi } from '@/app/[locale]/(app)/erp/_components/build/useBuilderUi';
import { FieldDialog } from '@/app/[locale]/(app)/erp/_components/build/FieldDialog';
import { ViewAsProvider } from '@/app/[locale]/(app)/_components/ViewAsContext';
import type { TableCtx } from '@/app/[locale]/(app)/erp/_components/grid/types';
import type { Automation, ErpField, ErpTable } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({
  saveField: vi.fn(), setPrimary: vi.fn(),
  erpTable: vi.fn(), saveAutomation: vi.fn(), listAutomations: vi.fn(), retireAutomation: vi.fn(), automationRuns: vi.fn(),
}));
vi.mock('@/lib/actions/erp', () => ({
  saveField: mocks.saveField, setPrimary: mocks.setPrimary,
  erpTable: mocks.erpTable, saveAutomation: mocks.saveAutomation, listAutomations: mocks.listAutomations,
  retireAutomation: mocks.retireAutomation, automationRuns: mocks.automationRuns, saveTableWork: vi.fn(),
}));
vi.mock('next/navigation', () => ({
  useRouter: () => ({ push: vi.fn(), refresh: vi.fn(), replace: vi.fn() }),
  useSearchParams: () => new URLSearchParams(),
  usePathname: () => '/erp/t/x',
}));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({
  useErpBoot: () => ({
    tables: [
      { id: 'inq', name_fa: null, name_en: 'Inquiries', retired: false, module_id: 'm', position: 0 },
      { id: 'sales', name_fa: null, name_en: 'Sales', retired: false, module_id: 'm', position: 1 },
    ],
    modules: [{ id: 'm', name_fa: null, name_en: 'Sales' }],
  }),
  useUiPrefs: () => ({ prefs: {}, set: () => {} }),
}));
// The real editor needs the whole boot; here it is one box that reports what is typed.
vi.mock('@/app/[locale]/(app)/erp/_components/forms/FormFields', () => ({
  FieldInput: ({ label, value, people, onChange }: {
    label: string; value: unknown; people: Record<string, { full_name: string }>; onChange: (v: string, r: null) => void;
  }) => (
    <input aria-label={`fixed ${label}`} data-person={people[String(value)]?.full_name} onChange={(e) => onChange(e.target.value, null)} />
  ),
}));
afterEach(() => { cleanup(); Object.values(mocks).forEach((m) => m.mockReset()); });

let pos = 0;
const fld = (id: string, table_id: string, type: ErpField['type'], name: string, config: ErpField['config'] = {}): ErpField =>
  ({ id, table_id, type, name_fa: null, name_en: name, config, position: pos++, active: true });
const opt = (id: string, name: string) => ({ id, name_fa: name, name_en: name, color: 'gray' as const, active: true });

const inqFields = [
  fld('name', 'inq', 'text', 'Title'),
  fld('status', 'inq', 'single_select', 'Status', { options: [opt('bid', 'Bid'), opt('nobid', 'No bid')] }),
  fld('no', 'inq', 'auto_number', 'Record no.'),
  fld('deadline', 'inq', 'date', 'Deadline'),
  fld('admin', 'inq', 'person', 'Sales admin'),
  fld('names', 'inq', 'names', 'Sales to create'),
  fld('sales', 'inq', 'link', 'Sales', { target_table_id: 'sales', reverse_field_id: 'sale_inq', multiple: true, owner: true }),
];
const salesFields = [
  fld('sname', 'sales', 'text', 'Name'),
  fld('sale_inq', 'sales', 'link', 'Inquiry', { target_table_id: 'inq', reverse_field_id: 'sales' }),
  fld('inq_no', 'sales', 'text', 'Inquiry no.'),
  fld('follow', 'sales', 'person', 'Follow-up', { multiple: false }),
  fld('charge', 'sales', 'person', 'In charge', { multiple: false }),
  fld('due', 'sales', 'date', 'Due'),
  fld('amount', 'sales', 'number', 'Amount'),
];
const table = (id: string, fields: ErpField[]) => ({ id, name_fa: null, name_en: id, fields, work: null }) as unknown as ErpTable;
const ctx = (canBuild = true): TableCtx => ({ table: table('inq', inqFields), locale: 'en', canBuild, reloadTable: async () => {} }) as unknown as TableCtx;

const wrap = (ui: React.ReactNode) => <NextIntlClientProvider locale="en" messages={en}>{ui}</NextIntlClientProvider>;
const mountDialog = (rule?: Automation) => {
  mocks.erpTable.mockResolvedValue({ ok: true, data: table('sales', salesFields) });
  mocks.automationRuns.mockResolvedValue({ ok: true, data: [] });
  return render(wrap(<AutomationBuilder table={table('inq', inqFields)} rule={rule} />));
};
const pick = (name: string | RegExp, value: string, root: HTMLElement | Document = document.body) =>
  fireEvent.change(within(root as HTMLElement).getByLabelText(name), { target: { value } });
const line = (field: string) => screen.getByRole('group', { name: `${field}: fill with` });

describe('AutomationBuilder', () => {
  it('builds "No bid → Cancelled": update rule, no name list, no ask switch', async () => {
    mocks.saveAutomation.mockResolvedValue({ ok: true, data: {} });
    mountDialog();
    fireEvent.change(screen.getByLabelText(/English/), { target: { value: 'Leaving Bid' } });
    pick('Field', 'status');
    fireEvent.click(screen.getByRole('checkbox', { name: 'No bid' }));
    fireEvent.click(screen.getByRole('radio', { name: /^Change the linked rows in another table/ }));
    pick('Change in', 'sales');
    await screen.findByLabelText('Add field');
    expect(screen.queryByLabelText('Ask before creating')).toBeNull();
    expect(screen.queryByLabelText('One row for each name in')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    expect(await screen.findByText('Add at least one field for this automation to fill in.')).toBeTruthy();
    pick('Add field', 'due');
    expect(screen.queryByLabelText('Keep Due up to date')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(mocks.saveAutomation).toHaveBeenCalledTimes(1));
    expect(mocks.saveAutomation.mock.calls[0][0]).toMatchObject({ kind: 'update', ask: true,
      action: { target_table_id: 'sales', link_field_id: 'sale_inq', fills: [{ field_id: 'due', from: [{ t: 'field', field_id: 'deadline' }] }] } });
  });
  it('any field can start a rule; an update rule can include finished rows', async () => {
    mocks.saveAutomation.mockResolvedValue({ ok: true, data: {} });
    mountDialog();
    const options = [...(screen.getByLabelText('Field') as HTMLSelectElement).options].map((o) => o.text);
    expect(options).toEqual(['Choose a field', 'Title', 'Status', 'Deadline', 'Sales admin', 'Sales to create', 'Sales']);
    fireEvent.change(screen.getByLabelText(/English/), { target: { value: 'Deadline moves' } });
    pick('Field', 'status');
    expect(screen.getByRole('checkbox', { name: 'Bid' })).toBeTruthy();
    fireEvent.click(screen.getByRole('radio', { name: 'Changes' }));
    expect(screen.queryByRole('checkbox', { name: 'Bid' })).toBeNull();
    expect(screen.getByText(/Creates rows only once/)).toBeTruthy();
    pick('Field', 'deadline');
    expect(screen.getByRole('radio', { name: 'Is filled in' }).getAttribute('aria-checked')).toBe('true');
    fireEvent.click(screen.getByRole('radio', { name: 'Changes' }));
    fireEvent.click(screen.getByRole('radio', { name: /^Change the linked rows in another table/ }));
    fireEvent.click(screen.getByLabelText('Also change finished rows'));
    pick('Change in', 'sales');
    await screen.findByLabelText('Add field');
    pick('Add field', 'due');
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(mocks.saveAutomation).toHaveBeenCalledTimes(1));
    expect(mocks.saveAutomation.mock.calls[0][0]).toMatchObject({
      kind: 'update', trigger: { field_id: 'deadline', values: 'changed' }, action: { finished: true, target_table_id: 'sales' } });
  });
  it('Keep up to date is sent for a copied field and offered only there', async () => {
    mocks.saveAutomation.mockResolvedValue({ ok: true, data: {} });
    mountDialog();
    fireEvent.change(screen.getByLabelText(/English/), { target: { value: 'Keep' } });
    pick('Field', 'status');
    fireEvent.click(screen.getByRole('checkbox', { name: 'Bid' }));
    pick('Create in', 'sales');
    await screen.findByLabelText('Add field');
    pick('Add field', 'due');
    fireEvent.click(screen.getByLabelText('Keep Due up to date'));
    pick('Add field', 'amount');
    expect(screen.queryByLabelText('Keep Amount up to date')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Remove Amount' }));
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(mocks.saveAutomation).toHaveBeenCalledTimes(1));
    expect(mocks.saveAutomation.mock.calls[0][0].action.fills).toEqual([{ field_id: 'due', from: [{ t: 'field', field_id: 'deadline' }], keep: true }]);
  });
  it('builds "Bid → Sales" and sends exactly the expected input', async () => {
    mocks.saveAutomation.mockResolvedValue({ ok: true, data: {} });
    mountDialog();
    fireEvent.change(screen.getByLabelText(/^English name/), { target: { value: 'Bid creates the sales' } });
    pick('Field', 'status');
    fireEvent.click(screen.getByRole('checkbox', { name: 'Bid' }));
    pick('Create in', 'sales');
    await waitFor(() => expect((screen.getByLabelText('Link back to this table through') as HTMLSelectElement).value).toBe('sale_inq'));
    pick('One row for each name in', 'names');

    pick('Add field', 'inq_no'); pick('A field of this row', 'no', line('Inquiry no.'));
    pick('Add field', 'follow'); pick('A field of this row', 'admin', line('Follow-up'));
    pick('Add field', 'charge');
    pick('In charge: fill with', 'fixed', line('In charge'));
    fireEvent.change(within(line('In charge')).getByLabelText('fixed In charge'), { target: { value: 'user-1' } });
    pick('Add field', 'due'); pick('A field of this row', 'deadline', line('Due'));

    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(mocks.saveAutomation).toHaveBeenCalledTimes(1));
    expect(mocks.saveAutomation.mock.calls[0][0]).toEqual({
      table_id: 'inq', kind: 'create', name_fa: null, name_en: 'Bid creates the sales', ask: true,
      trigger: { field_id: 'status', values: ['bid'] },
      action: {
        target_table_id: 'sales', link_field_id: 'sale_inq', names_field_id: 'names',
        fills: [
          { field_id: 'inq_no', from: [{ t: 'field', field_id: 'no' }] },
          { field_id: 'follow', from: [{ t: 'field', field_id: 'admin' }] },
          { field_id: 'charge', from: [{ t: 'fixed', value: 'user-1' }] },
          { field_id: 'due', from: [{ t: 'field', field_id: 'deadline' }] },
        ],
      },
    });
  });

  it('offers only sources that fit the target field', () => {
    const f = (id: string) => salesFields.find((x) => x.id === id)!;
    expect(sourceKinds(f('follow'), inqFields, true)).toEqual(['field', 'fixed', 'actor']);
    expect(sourceKinds(f('due'), inqFields, true)).toEqual(['field', 'fixed', 'today']);
    expect(sourceKinds(f('inq_no'), inqFields, true)).toEqual(['field', 'fixed', 'name']);
    // a number target has no number field here to copy from: fixed only
    expect(sourceKinds(f('amount'), inqFields, true)).toEqual(['fixed']);
    expect(sourceKinds(f('sale_inq'), inqFields, true)).toEqual([]);
    // a fill rule never offers "the name being created"
    expect(sourceKinds(inqFields[0], inqFields, false)).not.toContain('name');
  });

  it('a person field only lists person fields and never a text field', async () => {
    mountDialog();
    pick('Create in', 'sales');
    await waitFor(() => expect((screen.getByLabelText('Link back to this table through') as HTMLSelectElement).value).toBe('sale_inq'));
    pick('Add field', 'follow');
    const src = within(line('Follow-up')).getByLabelText('A field of this row') as HTMLSelectElement;
    expect([...src.options].map((o) => o.textContent)).toEqual(['Choose a field', 'Sales admin']);
  });

  it('tells the owner to add a link field first when the two tables are not linked', async () => {
    mocks.erpTable.mockResolvedValue({ ok: true, data: table('sales', salesFields.filter((f) => f.id !== 'sale_inq')) });
    render(wrap(<AutomationBuilder table={table('inq', inqFields)} />));
    pick('Create in', 'sales');
    expect(await screen.findByText(/has no link to this table/)).toBeTruthy();
  });

  it('shows the other rule by name for a server rule_chain', async () => {
    mocks.saveAutomation.mockResolvedValue({ ok: false, code: 'invalid', reason: 'rule_chain', names: ['Decision'] });
    mountDialog();
    fireEvent.change(screen.getByLabelText(/^English name/), { target: { value: 'Chain' } });
    pick('Field', 'status');
    fireEvent.click(screen.getByRole('checkbox', { name: 'Bid' }));
    pick('Create in', 'sales');
    await waitFor(() => expect((screen.getByLabelText('Link back to this table through') as HTMLSelectElement).value).toBe('sale_inq'));
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    expect(await screen.findByText(/Decision/)).toBeTruthy();
  });

  it('editing a saved rule names the person of a fixed value', async () => {
    mountDialog({
      id: 'r1', table_id: 'inq', kind: 'create', name_fa: null, name_en: 'Bid creates the sales', ask: true, active: true, version: 1, position: 1,
      trigger: { field_id: 'status', values: ['bid'] }, warnings: [], people: { u1: { id: 'u1', full_name: 'Test Person', active: true } },
      action: { target_table_id: 'sales', link_field_id: 'sale_inq', names_field_id: null, fills: [{ field_id: 'charge', from: [{ t: 'fixed', value: 'u1' }] }] },
    });
    expect((await screen.findByLabelText('fixed In charge')).getAttribute('data-person')).toBe('Test Person');
  });

  it('blocks a save with no trigger value and sends nothing', async () => {
    mountDialog();
    fireEvent.change(screen.getByLabelText(/^English name/), { target: { value: 'No trigger' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    expect(await screen.findByText(/Pick an active field and when/)).toBeTruthy();
    expect(mocks.saveAutomation).not.toHaveBeenCalled();
  });
});

describe('ModuleAutomations', () => {
  const rule: Automation = {
    id: 'r1', table_id: 'inq', kind: 'create', name_fa: null, name_en: 'Bid creates the sales',
    trigger: { field_id: 'status', values: ['bid'] },
    action: { target_table_id: 'sales', link_field_id: 'sale_inq', names_field_id: 'names', fills: [] },
    ask: true, active: true, version: 1, position: 0, warnings: [{ k: 'inactive_person', names: ['Ali'] }],
  };
  it('blocks a form submit in View as even when triggered without the Save button', async () => {
    mocks.automationRuns.mockResolvedValue({ ok: true, data: [] });
    mocks.erpTable.mockResolvedValue({ ok: true, data: table('sales', salesFields) });
    mocks.saveAutomation.mockResolvedValue({ ok: false, code: 'forbidden' });
    render(wrap(<ViewAsProvider value={{ name: 'Viewer', personnelNo: null, expiresAt: '2030-01-01' }}>
      <AutomationBuilder table={table('inq', inqFields)} rule={rule} />
    </ViewAsProvider>));
    const link = await screen.findByLabelText('Link back to this table through');
    await waitFor(() => expect((link as HTMLSelectElement).value).toBe('sale_inq'));
    expect(screen.queryByRole('button', { name: 'Save' })).toBeNull();
    fireEvent.submit(link.closest('form')!);
    expect(mocks.saveAutomation).not.toHaveBeenCalled();
  });
  it('lists the rule in words, with its warning, and turns it off', async () => {
    mocks.listAutomations.mockImplementation(async (id: string) => ({ ok: true, data: id === 'inq' ? [rule] : [] }));
    mocks.erpTable.mockImplementation(async (id: string) => ({ ok: true, data: table(id, id === 'inq' ? inqFields : salesFields) }));
    mocks.retireAutomation.mockResolvedValue({ ok: true, data: null });
    render(wrap(<ModuleAutomations tableId="inq" />));
    expect((await screen.findAllByText('When Status is Bid')).length).toBeGreaterThan(0);
    expect(screen.getByText('Creates one row in Sales for each name in Sales to create')).toBeTruthy();
    expect(screen.getByText('No longer active, so left out: Ali')).toBeTruthy();
    expect(screen.getByRole('table').className).toContain('data-table');
    expect(screen.getByRole('link', { name: 'Edit Bid creates the sales' }).getAttribute('href')).toBe('/en/erp/t/inq/automations/r1');
    fireEvent.click(screen.getByRole('switch', { name: 'Turn off Bid creates the sales' }));
    await waitFor(() => expect(mocks.retireAutomation).toHaveBeenCalledWith('r1', false));
  });
  it('says what a rule does when there are none', async () => {
    mocks.listAutomations.mockResolvedValue({ ok: true, data: [] });
    mocks.erpTable.mockImplementation(async (id: string) => ({ ok: true, data: table(id, []) }));
    render(wrap(<ModuleAutomations tableId="inq" />));
    expect((await screen.findAllByText(/changes linked rows or fills in fields/)).length).toBe(2);
  });
});

it('does not offer to create the field again when only the primary switch failed', async () => {
  mocks.saveField.mockResolvedValueOnce({ ok: true, data: { id: 'fresh' } });
  mocks.setPrimary.mockResolvedValueOnce({ ok: false, code: 'invalid', reason: 'rule_chain', names: ['Copy'] });
  render(wrap(<FieldDialog open ctx={ctx()} onOpenChange={vi.fn()} />));
  fireEvent.change(screen.getByLabelText(/English name/), { target: { value: 'New title' } });
  fireEvent.click(screen.getByLabelText('Primary column'));
  fireEvent.click(screen.getByRole('button', { name: 'Save' }));
  expect((await screen.findByRole('alert')).textContent).toContain('Copy');
  expect(mocks.setPrimary).toHaveBeenCalledWith('inq', 'fresh');
  expect(screen.queryByRole('button', { name: 'Save' })).toBeNull();
  expect(mocks.saveField).toHaveBeenCalledTimes(1);
});

describe('View as', () => {
  function Probe({ c }: { c: TableCtx }) {
    const ui = useBuilderUi(c);
    return <div data-testid="p">{ui.tableMenu}{ui.dialogs}</div>;
  }
  it('offers no menu and no dialog when the caller cannot build', () => {
    render(wrap(<Probe c={ctx(false)} />));
    expect(screen.getByTestId('p').innerHTML).toBe('');
  });
});
