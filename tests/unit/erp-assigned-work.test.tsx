import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { StaffHome } from '@/app/[locale]/(app)/erp/_components/home/StaffHome';
import { ErpWorkCard } from '@/app/[locale]/(app)/home/ErpWorkCard';
import type { WorkList, WorkRow } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({
  erpWork: vi.fn(),
  perms: {} as Record<string, string>,
  t: (key: string, v?: Record<string, string | number>) => key + (v ? JSON.stringify(v) : ''),
}));
vi.mock('@/lib/actions/erp', () => ({ erpWork: mocks.erpWork }));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({
  useErpBoot: () => ({
    tables: [
      { id: 't1', name_fa: null, name_en: 'Inquiries' },
      { id: 't2', name_fa: null, name_en: 'Sales' },
    ],
    modules: [], forms: [],
  }),
  useUiPrefs: () => ({ prefs: { home: 'list' }, set: () => {} }),
}));
vi.mock('@/lib/auth/context', () => ({ getCachedPermissions: async () => mocks.perms }));
vi.mock('next-intl/server', async () => {
  const intl = await import('next-intl');
  const msgs = (await import('@/messages/en.json')).default as Record<string, unknown>;
  return {
    getTranslations: async (ns: string) => {
      const t = intl.createTranslator({ locale: 'en', messages: msgs as never, namespace: ns as never });
      return t as unknown;
    },
  };
});
afterEach(() => { cleanup(); mocks.erpWork.mockReset(); mocks.perms = {}; });

const row = (id: string, o: Partial<WorkRow> = {}): WorkRow => ({ id, table_id: 't1', no: null, title: `Row ${id}`, new: false, due: null, ...o });
const list = (rows: WorkRow[], totals = { new: 0, due_soon: 0, overdue: 0, all: rows.length }, tabs = { assigned: rows.length, created: 0 }): WorkList => ({ rows, totals, tabs });
const mount = (w: WorkList) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <StaffHome initial={w} />
  </NextIntlClientProvider>,
);
const table = () => screen.getByRole('table');
const body = () => within(table()).getAllByRole('row').slice(1);

describe('StaffHome (list view)', () => {
  it('shows the number first, as it is written', () => {
    mount(list([row('a', { no: '12345', title: 'Alpha' }), row('b')]));
    expect(within(table()).getAllByRole('columnheader').map((h) => h.textContent)).toEqual(['No.', 'Name', 'Table', 'Due', 'Status']);
    expect(within(body()[0]).getAllByRole('cell')[0].textContent).toBe('12345');
    expect(within(body()[1]).getAllByRole('cell')[0].textContent).toBe('');
  });
  it('keeps the served order, links each name to its row and says the state in words', () => {
    mount(list([
      row('a', { due: { field_id: 'f', date: '2026-12-20', state: 'overdue' }, title: 'Alpha' }),
      row('b', { new: true, table_id: 't2', title: 'Beta' }),
      row('c', { due: { field_id: 'f', date: '2026-12-25', state: 'due_soon' }, title: 'Gamma' }),
    ]));
    expect(table().className).toContain('data-table');
    const rows = body();
    expect(rows.map((r) => within(r).getByRole('link').textContent)).toEqual(['Alpha', 'Beta', 'Gamma']);
    expect(within(rows[0]).getByRole('link').getAttribute('href')).toBe('/en/erp/t/t1?row=a');
    expect(within(rows[1]).getByRole('link').getAttribute('href')).toBe('/en/erp/t/t2?row=b');
    expect(within(rows[0]).getByText('Overdue')).toBeTruthy();
    expect(within(rows[1]).getByText('New')).toBeTruthy();
    expect(within(rows[1]).getByText('Sales')).toBeTruthy();
    expect(within(rows[2]).getByText('Due soon')).toBeTruthy();
  });

  it('says so when nothing is assigned', () => {
    mount(list([]));
    expect(screen.getAllByText('Nothing is assigned to you right now.').length).toBeGreaterThan(0);
  });

  it('Load more appends the next page and goes away when everything is shown', async () => {
    mocks.erpWork.mockResolvedValue({ ok: true, data: list([row('c', { title: 'Gamma' })], { new: 0, due_soon: 0, overdue: 0, all: 3 }) });
    mount(list([row('a', { title: 'Alpha' }), row('b', { title: 'Beta' })], { new: 0, due_soon: 0, overdue: 0, all: 3 }));
    fireEvent.click(screen.getAllByRole('button', { name: 'Load more' })[0]);
    await waitFor(() => expect(within(table()).getByText('Gamma')).toBeTruthy());
    expect(mocks.erpWork).toHaveBeenCalledWith(2, 20, null, false);
    expect(body().map((r) => within(r).getByRole('link').textContent)).toEqual(['Alpha', 'Beta', 'Gamma']);
    expect(screen.queryByRole('button', { name: 'Load more' })).toBeNull();
  });

  it('shows no Load more when all rows are already there', () => {
    mount(list([row('a')]));
    expect(screen.queryByRole('button', { name: 'Load more' })).toBeNull();
  });

  it('a quick filter asks the server for that state only; Created by me switches the list', async () => {
    mocks.erpWork.mockResolvedValue({ ok: true, data: list([]) });
    mount(list([row('a')], { new: 1, due_soon: 0, overdue: 2, all: 1 }, { assigned: 1, created: 4 }));
    fireEvent.click(screen.getAllByRole('button', { name: 'Overdue · 2' })[0]);
    await waitFor(() => expect(mocks.erpWork).toHaveBeenCalledWith(0, 20, 'overdue', false));
    fireEvent.click(screen.getAllByRole('button', { name: /Created by me/ })[0]);
    await waitFor(() => expect(mocks.erpWork).toHaveBeenCalledWith(0, 20, null, true));
  });
});

describe('ErpWorkCard', () => {
  const totals = { new: 3, due_soon: 1, overdue: 0, all: 4 };
  it('links to /erp with the summary', async () => {
    mocks.perms = { erp: 'read' };
    mocks.erpWork.mockResolvedValue({ ok: true, data: list([row('a')], totals) });
    const ui = await ErpWorkCard({ locale: 'en', userId: 'u1' });
    render(ui);
    const a = screen.getByRole('link');
    expect(a.getAttribute('href')).toBe('/en/erp');
    expect(a.textContent).toContain('3 new items · 1 due soon');
  });
  it('says "No new items" when nothing is assigned', async () => {
    mocks.perms = { erp: 'read' };
    mocks.erpWork.mockResolvedValue({ ok: true, data: list([], { new: 0, due_soon: 0, overdue: 0, all: 0 }) });
    render(await ErpWorkCard({ locale: 'en', userId: 'u1' }));
    expect(screen.getByRole('link').textContent).toContain('No new items');
  });
  it('renders nothing without ERP access or on a refused call', async () => {
    expect(await ErpWorkCard({ locale: 'en', userId: 'u1' })).toBeNull();
    mocks.perms = { erp: 'read' };
    mocks.erpWork.mockResolvedValue({ ok: false, code: 'forbidden' });
    expect(await ErpWorkCard({ locale: 'en', userId: 'u1' })).toBeNull();
  });
});
