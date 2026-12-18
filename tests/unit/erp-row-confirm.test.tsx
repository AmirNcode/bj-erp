import { act, cleanup, fireEvent, render, renderHook, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import { ConflictNote } from '@/app/[locale]/(app)/erp/_components/grid/ConflictNote';
import { CellView } from '@/app/[locale]/(app)/erp/_components/grid/CellView';
import { useGridEditing } from '@/app/[locale]/(app)/erp/_components/grid/useGridEditing';
import { cellKey, useRowSave } from '@/app/[locale]/(app)/erp/_components/grid/useRowSave';
import { RowPanel } from '@/app/[locale]/(app)/erp/_components/row/RowPanel';
import { ViewAsProvider } from '@/app/[locale]/(app)/_components/ViewAsContext';
import type { ConfirmPlan, ErpBootstrap, ErpField, ErpRow, NameStatus } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({
  saveRow: vi.fn(), createRow: vi.fn(), erpRow: vi.fn(), erpSeen: vi.fn(), ask: vi.fn(), toastCreated: vi.fn(),
}));
vi.mock('@/lib/actions/erp', () => ({
  saveRow: mocks.saveRow, createRow: mocks.createRow, erpRow: mocks.erpRow, erpSeen: mocks.erpSeen,
  erpPeople: vi.fn(), deleteRows: vi.fn(), applyTodayRate: vi.fn(),
}));
vi.mock('sonner', () => ({ toast: { error: vi.fn(), success: vi.fn() } }));
vi.mock('@/app/[locale]/(app)/erp/_components/AutomationConfirm', () => ({
  useAutomationConfirm: () => mocks.ask,
  useCreatedToast: () => mocks.toastCreated,
}));
vi.mock('@/app/[locale]/(app)/erp/_components/row/RowFields', () => ({ RowFields: () => null, rowTitle: () => 'Row' }));
vi.mock('@/app/[locale]/(app)/erp/_components/row/RowHistory', () => ({ RowHistory: () => null }));
vi.mock('next/link', () => ({ default: ({ children, href, ...rest }: { children: ReactNode; href: string; [k: string]: unknown }) => <a href={href} aria-label={rest['aria-label'] as string | undefined}>{children}</a> }));
vi.mock('next/navigation', () => ({ useRouter: () => ({}), usePathname: () => '/', useSearchParams: () => new URLSearchParams() }));

const row = (version: number, cells: ErpRow['cells'], extra: Partial<ErpRow> = {}): ErpRow => ({
  id: 'r', version, auto_no: null, cells, created_at: '', created_by: null, updated_at: '', updated_by: null, ...extra,
});
const field = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});
const plan = (token: string): ConfirmPlan => ({ token, creates: [] });
const boot = { caps: { build: false }, me: 'me', modules: [], currencies: [], forms: [], places: null,
  tables: [{ id: 'sales', access: 'edit' }, { id: 't', access: 'edit' }] } as unknown as ErpBootstrap;

const wrap = ({ children }: { children: ReactNode }) => (
  <NextIntlClientProvider locale="en" messages={en}>
    <ErpBootstrapProvider value={boot}>{children}</ErpBootstrapProvider>
  </NextIntlClientProvider>
);

afterEach(cleanup);
beforeEach(() => { Object.values(mocks).forEach((m) => m.mockReset()); });

const status = field({ id: 'status', type: 'single_select' });

describe('useRowSave with automations', () => {
  const setup = (extra: { tableId?: string; refetch?: () => void } = {}) => {
    const seen: ErpRow[] = [];
    const hook = renderHook(
      () => useRowSave({ schemaVersion: 1, fields: [status], onRow: (r) => seen.push(r), onSchemaChanged: () => {}, ...extra }),
      { wrapper: wrap },
    );
    return { seen, hook };
  };

  it('a confirmed save repeats with the same clientOp and the plan token; the cell stays pending meanwhile', async () => {
    let answer: (ok: boolean) => void = () => {};
    mocks.ask.mockImplementation(() => new Promise<boolean>((res) => { answer = res; }));
    mocks.saveRow
      .mockResolvedValueOnce({ ok: false, code: 'confirm', plan: plan('tok') })
      .mockResolvedValueOnce({ ok: true, data: row(2, { status: 'bid' }) });
    const { seen, hook } = setup();
    let done!: Promise<unknown>;
    await act(async () => { done = hook.result.current.save(row(1, {}), 'status', ['bid']); });
    expect(mocks.ask).toHaveBeenCalledWith(plan('tok'));
    expect(hook.result.current.pending.has(cellKey('r', 'status'))).toBe(true);
    expect(seen[0].cells).toEqual({ status: ['bid'] }); // the new value is shown while the dialog is open
    await act(async () => { answer(true); await done; });
    expect(mocks.saveRow).toHaveBeenCalledTimes(2);
    const [a, b] = mocks.saveRow.mock.calls;
    expect(a[4].confirm).toBeNull();
    expect(b[4].confirm).toBe('tok');
    expect(b[4].clientOp).toBe(a[4].clientOp);
    expect(hook.result.current.pending.size).toBe(0);
  });

  it('Cancel puts the old value back with no error text, one call, outcome cancelled', async () => {
    mocks.ask.mockResolvedValue(false);
    mocks.saveRow.mockResolvedValue({ ok: false, code: 'confirm', plan: plan('tok') });
    const { seen, hook } = setup();
    let outcome: unknown;
    await act(async () => { outcome = await hook.result.current.save(row(1, { status: 'old' }), 'status', ['bid']); });
    expect(outcome).toBe('cancelled');
    expect(mocks.saveRow).toHaveBeenCalledTimes(1);
    expect(seen.at(-1)!.cells).toEqual({ status: 'old' });
    expect(hook.result.current.errors).toEqual({});
    expect(hook.result.current.texts).toEqual({});
    expect(hook.result.current.conflicts).toEqual({});
  });

  it('a repeated plan with the same token is a failed save, never a silent yes', async () => {
    mocks.ask.mockResolvedValue(true);
    mocks.saveRow.mockResolvedValue({ ok: false, code: 'confirm', plan: plan('tok') });
    const { seen, hook } = setup();
    let outcome: unknown;
    await act(async () => { outcome = await hook.result.current.save(row(1, { status: 'old' }), 'status', ['bid']); });
    expect(outcome).toBe('error');
    expect(mocks.ask).toHaveBeenCalledTimes(1);
    expect(hook.result.current.errors[cellKey('r', 'status')]).toBe('unknown');
    expect(hook.result.current.conflicts).toEqual({});
    expect(seen.at(-1)!.cells).toEqual({ status: 'old' });
  });

  it('the busy retry keeps the clientOp', async () => {
    mocks.saveRow
      .mockResolvedValueOnce({ ok: false, code: 'conflict', reason: 'busy' })
      .mockResolvedValueOnce({ ok: true, data: row(2, { status: 'bid' }) });
    const { hook } = setup();
    await act(async () => { await hook.result.current.save(row(1, {}), 'status', ['bid']); });
    expect(mocks.saveRow.mock.calls[1][4].clientOp).toBe(mocks.saveRow.mock.calls[0][4].clientOp);
  });

  it('a real conflict still shows the conflict note', async () => {
    const item = { field_id: 'status', value: 'no', actor_name: 'Sara', at: '2026-12-15T10:00:00Z' };
    mocks.saveRow.mockResolvedValue({ ok: false, code: 'conflict', reason: 'cell', conflicts: [item] });
    const { hook } = setup();
    let outcome: unknown;
    await act(async () => { outcome = await hook.result.current.save(row(1, { status: 'old' }), 'status', ['bid']); });
    expect(outcome).toBe('conflict');
    const c = hook.result.current.conflicts[cellKey('r', 'status')];
    expect(c.actor_name).toBe('Sara');
    render(
      <ConflictNote item={c} field={status} ctx={{ locale: 'en', people: {}, currencies: [] }} onKeepTheirs={() => {}} onUseMine={() => {}} />,
      { wrapper: wrap },
    );
    expect(screen.getByRole('alert').textContent).toContain('Sara');
  });

  it('shows the created toast and refetches when a row was created in this table', async () => {
    const created = [{ id: 'n', table_id: 't', p: 'A', auto_no: 1, title: 'A' }];
    mocks.saveRow.mockResolvedValue({ ok: true, data: { ...row(2, { status: 'bid' }), created } });
    const refetch = vi.fn();
    const { seen, hook } = setup({ tableId: 't', refetch });
    await act(async () => { await hook.result.current.save(row(1, {}), 'status', ['bid']); });
    expect(mocks.toastCreated).toHaveBeenCalledWith({ created, updated: undefined });
    expect(refetch).toHaveBeenCalledTimes(1);
    expect('created' in seen.at(-1)!).toBe(false);
  });

  it('does not refetch for rows created in another table', async () => {
    mocks.saveRow.mockResolvedValue({ ok: true, data: { ...row(2, {}), created: [{ id: 'n', table_id: 'sales', p: null, auto_no: 2, title: '' }] } });
    const refetch = vi.fn();
    const { hook } = setup({ tableId: 't', refetch });
    await act(async () => { await hook.result.current.save(row(1, {}), 'status', ['bid']); });
    expect(refetch).not.toHaveBeenCalled();
  });
});

describe('add row through the confirmation', () => {
  it('repeats with the same row id and clientOp; Cancel adds nothing and shows no error', async () => {
    const ctx = {
      table: { id: 't', fields: [], primary_field_id: 'p', schema_version: 1 }, setRows: vi.fn(), canEdit: true, rows: [],
      refetch: vi.fn(), reloadTable: vi.fn(), people: {}, addPeople: vi.fn(), currencies: [], places: null, locale: 'en',
      selected: null, setSelected: vi.fn(),
    } as never;
    mocks.createRow.mockResolvedValue({ ok: false, code: 'confirm', plan: plan('tok') });
    mocks.ask.mockResolvedValueOnce(true).mockResolvedValueOnce(false);
    const { result } = renderHook(() => useGridEditing(ctx), { wrapper: wrap });
    render(<>{result.current.addRowButton}</>, { wrapper: wrap });
    mocks.createRow.mockResolvedValueOnce({ ok: false, code: 'confirm', plan: plan('tok') })
      .mockResolvedValueOnce({ ok: false, code: 'confirm', plan: plan('tok2') });
    await act(async () => { fireEvent.click(screen.getAllByRole('button')[0]); });
    await waitFor(() => expect(mocks.createRow).toHaveBeenCalledTimes(2));
    const [a, b] = mocks.createRow.mock.calls;
    expect(b[2]).toBe(a[2]); // same row id
    expect(b[3].clientOp).toBe(a[3].clientOp);
    expect(b[3].confirm).toBe('tok');
    expect(a[3].confirm).toBeNull();
  });
});

describe('locked names and Delete', () => {
  const names = field({ id: 'names', type: 'names' });
  const ctx = {
    table: { id: 't', fields: [names], primary_field_id: 'names', schema_version: 1 }, setRows: vi.fn(), canEdit: true, rows: [],
    refetch: vi.fn(), reloadTable: vi.fn(), people: {}, addPeople: vi.fn(), currencies: [], places: null, locale: 'en',
    selected: null, setSelected: vi.fn(),
  } as never;
  const press = (r: ErpRow, key: string) => {
    const { result } = renderHook(() => useGridEditing(ctx), { wrapper: wrap });
    const target = document.createElement('td');
    const e = { key, target, currentTarget: target, altKey: false, ctrlKey: false, metaKey: false, preventDefault: vi.fn() };
    let handled = false;
    act(() => { handled = result.current.onCellKey!(e as never, r, names); });
    return { handled, e };
  };

  it('does not clear a list that has a locked name', () => {
    const st: NameStatus = { a: [{ row: 'x', table_id: 'sales', deleted: false }] };
    const r = row(1, { names: [{ id: 'a', text: 'Pumps' }, { id: 'b', text: 'Valves' }] }, { computed: { names: st } });
    for (const key of ['Delete', 'Backspace']) {
      const { handled, e } = press(r, key);
      expect(handled).toBe(true);
      expect(e.preventDefault).toHaveBeenCalled();
    }
    expect(mocks.saveRow).not.toHaveBeenCalled();
  });

  it('does not clear a list whose name only has a deleted row', () => {
    const st: NameStatus = { a: [{ row: 'x', table_id: 'sales', deleted: true }] };
    press(row(1, { names: [{ id: 'a', text: 'Pumps' }] }, { computed: { names: st } }), 'Delete');
    expect(mocks.saveRow).not.toHaveBeenCalled();
  });

  it('clears a list with only open names', async () => {
    mocks.saveRow.mockResolvedValue({ ok: true, data: row(2, {}) });
    press(row(1, { names: [{ id: 'a', text: 'Pumps' }] }), 'Delete');
    await waitFor(() => expect(mocks.saveRow).toHaveBeenCalledTimes(1));
    expect(mocks.saveRow.mock.calls[0][3]).toEqual({ names: null });
  });
});

describe('CellView names', () => {
  const names = field({ id: 'names', type: 'names' });
  it('links a created name to its row, strikes a deleted one, leaves open names plain', () => {
    const st: NameStatus = { a: [{ row: 'x', table_id: 'sales', deleted: false }], b: [{ row: 'y', table_id: 'sales', deleted: true }] };
    const r = row(1, { names: [{ id: 'a', text: 'Pumps' }, { id: 'b', text: 'Valves' }, { id: 'c', text: 'Pipes' }] }, { computed: { names: st } });
    render(<CellView row={r} field={names} locale="en" people={{}} currencies={[]} />, { wrapper: wrap });
    const link = screen.getByRole('link', { name: 'Open Pumps' });
    expect(link.getAttribute('href')).toBe('/en/erp/t/sales?row=x');
    expect(screen.getByText('Valves').className).toContain('line-through');
    expect(screen.getByText('Pipes').className).not.toContain('line-through');
  });
  it('does not link to a table the person cannot open', () => {
    const st: NameStatus = { a: [{ row: 'x', table_id: 'hidden', deleted: false }] };
    render(<CellView row={row(1, { names: [{ id: 'a', text: 'Pumps' }] }, { computed: { names: st } })} field={names} locale="en" people={{}} currencies={[]} />, { wrapper: wrap });
    expect(screen.queryByRole('link')).toBeNull();
  });
});

describe('RowPanel seen', () => {
  const detail = (r: ErpRow) => ({
    ok: true,
    data: { row: r, people: {}, can_edit: true, linked: {},
      table: { id: 't', name_fa: null, name_en: 'Tbl', fields: [], primary_field_id: 'p', schema_version: 1, retired: false } },
  });
  const ctx = {
    table: { id: 't', name_en: 'Tbl', name_fa: null, fields: [], primary_field_id: 'p', schema_version: 1, linked: {} },
    setRows: vi.fn(), canEdit: true, rows: [], refetch: vi.fn(), reloadTable: vi.fn(), people: {}, addPeople: vi.fn(),
    currencies: [], places: null, locale: 'en', selected: null, setSelected: vi.fn(),
  } as never;
  const panel = (viewAs: boolean) => render(
    <ViewAsProvider value={viewAs ? { name: 'X', personnelNo: null, expiresAt: '' } : null}>
      <RowPanel ctx={ctx} rowId="r" onClose={() => {}} />
    </ViewAsProvider>,
    { wrapper: wrap },
  );

  it('calls erpSeen once per opened row', async () => {
    mocks.erpRow.mockResolvedValue(detail(row(1, {})));
    mocks.erpSeen.mockResolvedValue({ ok: true, data: null });
    const { rerender } = panel(false);
    await waitFor(() => expect(mocks.erpSeen).toHaveBeenCalledWith('r'));
    rerender(
      <ViewAsProvider value={null}><RowPanel ctx={ctx} rowId="r" onClose={() => {}} /></ViewAsProvider>,
    );
    expect(mocks.erpSeen).toHaveBeenCalledTimes(1);
  });

  it('is not called under View as', async () => {
    mocks.erpRow.mockResolvedValue(detail(row(1, {})));
    panel(true);
    await waitFor(() => expect(mocks.erpRow).toHaveBeenCalled());
    await act(async () => { await Promise.resolve(); });
    expect(mocks.erpSeen).not.toHaveBeenCalled();
  });
});
