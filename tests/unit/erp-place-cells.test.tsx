import { act, cleanup, fireEvent, render, renderHook, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import type { ReactNode } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { PlacePicker } from '@/app/[locale]/(app)/erp/_components/grid/pickers';
import { TextLink } from '@/app/[locale]/(app)/erp/_components/grid/CellView';
import { useRowSave } from '@/app/[locale]/(app)/erp/_components/grid/useRowSave';
import type { ErpField, ErpRow, Places } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ saveRow: vi.fn(), erpRow: vi.fn() }));
vi.mock('@/lib/actions/erp', () => ({ saveRow: mocks.saveRow, erpRow: mocks.erpRow, erpPeople: vi.fn() }));
vi.mock('sonner', () => ({ toast: { error: vi.fn() } }));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({ useErpBoot: () => ({ places: null }) }));

const places: Places = {
  provinces: [{ code: 'P1', name_fa: 'استان یک', name_en: 'Province One' }],
  cities: [
    { id: 'c1', province_code: 'P1', name_fa: 'شهر الف', name_en: 'Alpha', active: true },
    { id: 'c2', province_code: 'P1', name_fa: 'شهر ب', name_en: 'Beta', active: false },
  ],
};
const f = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});
const province = f({ id: 'prov', type: 'province' });
const city = f({ id: 'city', type: 'city', config: { province_field_id: 'prov' } });

const wrap = ({ children }: { children: ReactNode }) => (
  <NextIntlClientProvider locale="en" messages={en}>{children}</NextIntlClientProvider>
);

afterEach(cleanup);

describe('PlacePicker', () => {
  const show = (value: string | null, prov: string | null) => render(
    <PlacePicker field={city} places={places} province={prov} value={value} onChange={() => {}} label="City" locale="en" />, { wrapper: wrap },
  );
  it('leaves a hidden city out of the list', () => {
    show(null, 'P1');
    fireEvent.click(screen.getByRole('combobox', { name: 'City' }));
    expect(screen.getByRole('option', { name: 'Alpha' })).toBeTruthy();
    expect(screen.queryByText(/Beta/)).toBeNull();
  });
  it('keeps a hidden current city, marked hidden', () => {
    show('c2', 'P1');
    fireEvent.click(screen.getByRole('combobox', { name: 'City: Beta' }));
    expect(screen.getByRole('option', { name: 'Beta (hidden)' })).toBeTruthy();
  });
  it('explains itself without a province and does not open', () => {
    show(null, null);
    const b = screen.getByRole('button', { name: 'City' });
    expect(b.getAttribute('aria-disabled')).toBe('true');
    expect(b.hasAttribute('disabled')).toBe(false);
    expect(screen.getByText(en.erp.errors.city_needs_province)).toBeTruthy();
    fireEvent.click(b);
    expect(screen.queryByRole('listbox')).toBeNull();
  });
  it('clears when the chosen city is picked again', () => {
    const onChange = vi.fn();
    render(<PlacePicker field={city} places={places} province="P1" value="c1" onChange={onChange} label="City" locale="en" />, { wrapper: wrap });
    fireEvent.click(screen.getByRole('combobox', { name: 'City: Alpha' }));
    fireEvent.click(screen.getByRole('option', { name: 'Alpha' }));
    expect(onChange).toHaveBeenCalledWith(null);
  });
});

describe('TextLink phone', () => {
  it('shows an older undashed number dashed and keeps it tappable', () => {
    render(<TextLink type="phone" value="09121234567" />, { wrapper: wrap });
    const a = screen.getByRole('link', { name: '0912-123-4567' });
    expect(a.getAttribute('href')).toBe('tel:09121234567');
  });
});

describe('useRowSave places', () => {
  const row = (version: number, cells: ErpRow['cells']): ErpRow => ({
    id: 'r', version, auto_no: null, cells, created_at: '', created_by: null, updated_at: '', updated_by: null,
  });
  const setup = () => {
    const seen: ErpRow[] = [];
    const hook = renderHook(
      () => useRowSave({ schemaVersion: 1, fields: [province, city], onRow: (r) => seen.push(r), onSchemaChanged: () => {}, people: {}, addPeople: () => {} }),
      { wrapper: wrap },
    );
    return { seen, hook };
  };
  beforeEach(() => { mocks.saveRow.mockReset(); mocks.erpRow.mockReset(); });

  it('clears the following city at once', async () => {
    mocks.saveRow.mockResolvedValue({ ok: true, data: row(2, { prov: 'P2' }) });
    const { seen, hook } = setup();
    await act(async () => { await hook.result.current.save(row(1, { prov: 'P1', city: 'c1' }), 'prov', 'P2'); });
    expect(seen[0].cells).toEqual({ prov: 'P2' });
  });

  it('restores the city when the save fails', async () => {
    mocks.saveRow.mockResolvedValue({ ok: false, code: 'invalid', reason: 'bad_city' });
    const { seen, hook } = setup();
    await act(async () => { await hook.result.current.save(row(1, { prov: 'P1', city: 'c1' }), 'prov', 'P2'); });
    expect(seen.at(-1)!.cells).toEqual({ prov: 'P1', city: 'c1' });
  });

  it('sends a city picked meanwhile with the version the province save returned', async () => {
    let release: (v: unknown) => void = () => {};
    mocks.saveRow
      .mockImplementationOnce(() => new Promise((res) => { release = res; }))
      .mockResolvedValueOnce({ ok: true, data: row(3, { prov: 'P2', city: 'c9' }) });
    const { hook } = setup();
    const stale = row(1, { prov: 'P1', city: 'c1' });
    let first!: Promise<unknown>;
    let second!: Promise<unknown>;
    await act(async () => {
      first = hook.result.current.save(stale, 'prov', 'P2');
      second = hook.result.current.save(stale, 'city', 'c9');
    });
    expect(mocks.saveRow).toHaveBeenCalledTimes(1);
    await act(async () => { release({ ok: true, data: row(2, { prov: 'P2' }) }); await first; await second; });
    expect(mocks.saveRow).toHaveBeenCalledTimes(2);
    expect(mocks.saveRow.mock.calls[1].slice(0, 2)).toEqual(['r', 2]);
    expect(mocks.saveRow.mock.calls[1][3]).toEqual({ city: 'c9' });
  });
});
