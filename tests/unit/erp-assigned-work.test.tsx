import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { AssignedWork } from '@/app/[locale]/(app)/erp/_components/AssignedWork';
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
  }),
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
const list = (rows: WorkRow[], totals = { new: 0, due_soon: 0, overdue: 0, all: rows.length }): WorkList => ({ rows, totals });
const mount = (w: WorkList) => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <AssignedWork initial={w} />
  </NextIntlClientProvider>,
);

describe('AssignedWork', () => {
  it('shows the number first, as it is written', () => {
    mount(list([row('a', { no: '12345', title: 'Alpha' }), row('b')]));
    const table = screen.getByRole('table');
    expect(within(table).getAllByRole('columnheader').map((h) => h.textContent)).toEqual(['Inquiry No.', 'Name', 'Table', 'Due']);
    const body = within(table).getAllByRole('row').slice(1);
    expect(within(body[0]).getAllByRole('cell')[0].textContent).toBe('12345');
    expect(within(body[1]).getAllByRole('cell')[0].textContent).toBe('');
  });
  it('keeps the served order, links each name to its row and says the state in words', () => {
    mount(list([
      row('a', { due: { field_id: 'f', date: '2026-12-20', state: 'overdue' }, title: 'Alpha' }),
      row('b', { new: true, table_id: 't2', title: 'Beta' }),
      row('c', { due: { field_id: 'f', date: '2026-12-25', state: 'due_soon' }, title: 'Gamma' }),
    ]));
    const table = screen.getByRole('table');
    expect(table.className).toContain('data-table');
    const body = within(table).getAllByRole('row').slice(1);
    expect(body.map((r) => within(r).getByRole('link').textContent)).toEqual(['Alpha', 'Beta', 'Gamma']);
    expect(within(body[0]).getByRole('link').getAttribute('href')).toBe('/en/erp/t/t1?row=a');
    expect(within(body[1]).getByRole('link').getAttribute('href')).toBe('/en/erp/t/t2?row=b');
    expect(within(body[0]).getByText('Overdue')).toBeTruthy();
    expect(within(body[1]).getByText('New')).toBeTruthy();
    expect(within(body[1]).getByText('Sales')).toBeTruthy();
    expect(within(body[2]).getByText('Due soon')).toBeTruthy();
  });

  it('renders nothing when the list is empty', () => {
    const { container } = mount(list([]));
    expect(container.innerHTML).toBe('');
  });

  it('Load more appends the next page and goes away when everything is shown', async () => {
    mocks.erpWork.mockResolvedValue({ ok: true, data: list([row('c', { title: 'Gamma' })], { new: 0, due_soon: 0, overdue: 0, all: 3 }) });
    mount(list([row('a', { title: 'Alpha' }), row('b', { title: 'Beta' })], { new: 0, due_soon: 0, overdue: 0, all: 3 }));
    fireEvent.click(screen.getByRole('button', { name: 'Load more' }));
    await waitFor(() => expect(screen.getByText('Gamma')).toBeTruthy());
    expect(mocks.erpWork).toHaveBeenCalledWith(2, 20);
    expect(screen.getAllByRole('link').map((a) => a.textContent)).toEqual(['Alpha', 'Beta', 'Gamma']);
    expect(screen.queryByRole('button', { name: 'Load more' })).toBeNull();
  });

  it('shows no Load more when all rows are already there', () => {
    mount(list([row('a')]));
    expect(screen.queryByRole('button', { name: 'Load more' })).toBeNull();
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
