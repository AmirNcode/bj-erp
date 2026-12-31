import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { TableView } from '@/app/[locale]/(app)/erp/_components/TableView';
import { emptyPrefs } from '@/lib/erp/query';
import type { ErpTable, ErpView } from '@/lib/erp/types';

const actions = vi.hoisted(() => ({ saveView: vi.fn(), deleteView: vi.fn(), saveGridPrefs: vi.fn(), erpTable: vi.fn() }));
vi.mock('@/lib/actions/erp', () => actions);
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({
  useErpBoot: () => ({ currencies: [], places: null }),
  useUiPrefs: () => ({ prefs: {}, set: vi.fn() }),
}));
vi.mock('@/app/[locale]/(app)/erp/_components/grid/useGridData', () => ({
  PAGE_SIZE: 100,
  useGridData: () => ({ rows: [], people: {}, total: 0, totals: {}, groups: [], error: null, initial: false, loading: false,
    refetch: vi.fn(), setRows: vi.fn(), addPeople: vi.fn() }),
}));
vi.mock('@/app/[locale]/(app)/erp/_components/useTableExtensions', () => ({ useTableExtensions: () => ({}) }));
vi.mock('@/app/[locale]/(app)/erp/_components/grid/GridToolbar', () => ({
  GridToolbar: ({ start }: { start: React.ReactNode }) => <div data-testid="toolbar">{start}</div>,
}));

beforeEach(() => {
  actions.saveGridPrefs.mockResolvedValue({ ok: true, data: null });
  actions.deleteView.mockResolvedValue({ ok: true, data: null });
});
afterEach(() => { cleanup(); Object.values(actions).forEach((f) => f.mockReset()); });

const view = (id: string, name_en: string, name_fa: string | null): ErpView =>
  ({ id, table_id: 't', shared: true, name_en, name_fa, config: { ...emptyPrefs(), kind: 'group' }, position: 0, updated_at: '' });

function mount(views: ErpView[], current: string | null = null) {
  const table = { id: 't', module_id: 'm', access: 'edit', build: true, fields: [], primary_field_id: 'f', linked: {},
    prefs: { ...emptyPrefs(), ...(current ? { view_id: current } : {}) }, views } as unknown as ErpTable;
  render(<NextIntlClientProvider locale="en" messages={en}><TableView initialTable={table} /></NextIntlClientProvider>);
  return within(screen.getByRole('complementary', { name: en.erp.views.views }));
}

async function openMenu(list: ReturnType<typeof mount>, label: string, item: string) {
  fireEvent.keyDown(list.getByRole('button', { name: en.erp.views.viewMenu.replace('{name}', label) }), { key: 'Enter' });
  fireEvent.click(await screen.findByRole('menuitem', { name: item }));
  return within(await screen.findByRole('dialog'));
}

it('searches by the made-up label and by either stored name', () => {
  const list = mount([view('a', '', null), view('b', 'Open deals', 'معامله‌ها')]);
  const find = list.getByRole('searchbox');
  const names = () => ['Grouped', 'Open deals'].filter((name) => list.queryByRole('button', { name }));
  fireEvent.change(find, { target: { value: 'group' } });
  expect(names()).toEqual(['Grouped']);
  fireEvent.change(find, { target: { value: 'معامله' } });
  expect(names()).toEqual(['Open deals']);
  fireEvent.change(find, { target: { value: 'open' } });
  expect(names()).toEqual(['Open deals']);
});

it('keeps the number from the full list while searching', () => {
  const list = mount([view('a', '', null), view('b', '', null)]);
  fireEvent.change(list.getByRole('searchbox'), { target: { value: '2' } });
  expect(list.getByRole('button', { name: 'Grouped 2' })).toBeTruthy();
});

it('shows the label in the title and phone bar, and in the delete dialog', async () => {
  const list = mount([view('a', '', null), view('b', '', null)], 'b');
  // Desktop title, phone bar and list row.
  expect(screen.getAllByText('Grouped 2')).toHaveLength(3);
  const dialog = await openMenu(list, 'Grouped 2', en.erp.views.delete);
  expect(dialog.getByText(en.erp.views.deleteTitle.replace('{name}', 'Grouped 2'))).toBeTruthy();
});

it('renames with both names cleared, showing the label and the hints', async () => {
  actions.saveView.mockResolvedValue({ ok: true, data: view('a', '', null) });
  const list = mount([view('a', 'Deals', 'معامله‌ها')]);
  const dialog = await openMenu(list, 'Deals', en.erp.views.rename);
  expect(dialog.getByText('Deals')).toBeTruthy();
  expect(dialog.getByText(en.erp.views.namesHint)).toBeTruthy();
  expect(dialog.getByText(en.erp.views.nameEnHint)).toBeTruthy();
  const [enBox, faBox] = dialog.getAllByRole('textbox') as HTMLInputElement[];
  expect(enBox.required).toBe(false);
  fireEvent.change(enBox, { target: { value: '' } });
  fireEvent.change(faBox, { target: { value: ' ' } });
  fireEvent.click(dialog.getByRole('button', { name: en.erp.views.save }));
  await waitFor(() => expect(actions.saveView).toHaveBeenCalledWith({ id: 'a', name_en: '', name_fa: null }));
  await waitFor(() => expect(list.getByRole('button', { name: 'Grouped' })).toBeTruthy());
});

it('opens the rename dialog of an unnamed view with its label and empty boxes', async () => {
  const list = mount([view('a', '', null), view('b', '', null)]);
  const dialog = await openMenu(list, 'Grouped 2', en.erp.views.rename);
  expect(dialog.getByText('Grouped 2')).toBeTruthy();
  expect((dialog.getAllByRole('textbox') as HTMLInputElement[]).map((i) => i.value)).toEqual(['', '']);
});

it('creates a view with both names left empty', async () => {
  actions.saveView.mockResolvedValue({ ok: true, data: view('n', '', null) });
  const list = mount([]);
  fireEvent.click(list.getByRole('button', { name: en.erp.views.createShared }));
  const dialog = within(await screen.findByRole('dialog'));
  fireEvent.click(dialog.getByRole('button', { name: en.erp.views.create }));
  await waitFor(() => expect(actions.saveView).toHaveBeenCalledWith(
    expect.objectContaining({ table_id: 't', shared: true, name_en: '', name_fa: null, config: expect.anything() })));
});
