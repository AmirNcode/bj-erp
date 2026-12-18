import { cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { CalendarView } from '@/app/[locale]/(app)/erp/_components/views/CalendarView';
import { emptyPrefs } from '@/lib/erp/query';
import { todayIso } from '@/lib/erp/views';

const rows = vi.hoisted(() => vi.fn());
vi.mock('@/lib/actions/erp', () => ({ erpRows: rows }));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({ useErpBoot: () => ({}) }));
vi.mock('@/app/[locale]/(app)/erp/_components/grid/PhoneList', () => ({ PhoneList: () => null }));
afterEach(() => { cleanup(); rows.mockReset(); });

function mount() {
  const field = { table_id: 't', active: true, position: 0, name_fa: null, config: {} };
  render(<NextIntlClientProvider locale="en" messages={en}>
    <CalendarView tableId="t" fields={[
      { ...field, id: 'due', type: 'date', name_en: 'Due' },
      { ...field, id: 'title', type: 'text', name_en: 'Title' },
    ]} primaryId="title" prefs={emptyPrefs()} search="" locale="en" currencies={[]}
      onChange={vi.fn()} epoch={0} />
  </NextIntlClientProvider>);
}

it('loads later pages and opens records beyond the three visible chips', async () => {
  const day = todayIso();
  const items = Array.from({ length: 101 }, (_, i) => ({ id: String(i), cells: { title: 'Row ' + i, due: day } }));
  rows.mockImplementation(async (_, q) => ({ ok: true, data: q.limit === 1
    ? { total: 0, rows: [], people: {} }
    : { total: items.length, rows: items.slice(q.offset, q.offset + q.limit), people: {} } }));
  mount();
  const grid = within(screen.getByRole('table'));
  fireEvent.click(await grid.findByText('+98 more'));
  expect(grid.getByRole('button', { name: 'Row 100' })).toBeTruthy();
  expect(rows).toHaveBeenCalledWith('t', expect.objectContaining({ offset: 100, calendar: expect.anything() }));
});

it('distinguishes load errors from an empty month', async () => {
  rows.mockResolvedValue({ ok: false, code: 'forbidden' });
  mount();
  expect((await screen.findByRole('alert')).textContent).toBe(en.erp.grid.loadError);
  expect(screen.queryByText(en.erp.views.noRecordsMonth)).toBeNull();
});
