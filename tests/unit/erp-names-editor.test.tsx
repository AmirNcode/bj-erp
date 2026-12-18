import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { useState } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import { NamesEditor } from '@/app/[locale]/(app)/erp/_components/grid/editors/NamesEditor';
import type { ErpBootstrap, NameItem, NameStatus } from '@/lib/erp/types';

// ErpBootstrapProvider saves remembered screen choices through a server action.
vi.mock('@/lib/actions/erp', () => ({ saveUiPrefs: vi.fn() }));

const n = (id: string, text: string): NameItem => ({ id, text });
afterEach(cleanup);

const boot = (tables: string[]) => ({ caps: { build: false }, me: 'u', modules: [], currencies: [], forms: [], places: null,
  tables: tables.map((id) => ({ id })) }) as unknown as ErpBootstrap;

function Host({ initial, status, spy, tables = ['tab'] }: { tables?: string[]; initial: NameItem[]; status?: NameStatus; spy?: (v: NameItem[]) => void }) {
  const [v, setV] = useState(initial);
  return (
    <NextIntlClientProvider locale="en" messages={en}>
      <ErpBootstrapProvider value={boot(tables)}>
      <NamesEditor value={v} status={status} onChange={(x) => { setV(x); spy?.(x); }} label="Sales names" locale="en" />
      </ErpBootstrapProvider>
    </NextIntlClientProvider>
  );
}
const boxes = () => screen.getAllByRole('textbox') as HTMLInputElement[];

describe('NamesEditor', () => {
  it('one box per name; editing reports the list', () => {
    const spy = vi.fn();
    render(<Host initial={[n('1', 'Pumps'), n('2', 'Valves')]} spy={spy} />);
    expect(boxes().map((b) => b.value)).toEqual(['Pumps', 'Valves']);
    fireEvent.change(boxes()[1], { target: { value: 'Flanges' } });
    expect(spy).toHaveBeenLastCalledWith([n('1', 'Pumps'), n('2', 'Flanges')]);
  });
  it('Enter adds the next box and moves focus to it', () => {
    render(<Host initial={[n('1', 'Pumps')]} />);
    fireEvent.keyDown(boxes()[0], { key: 'Enter' });
    expect(boxes()).toHaveLength(2);
    expect(document.activeElement).toBe(boxes()[1]);
  });
  it('Add appends a box; Remove drops one', () => {
    const spy = vi.fn();
    render(<Host initial={[n('1', 'Pumps')]} spy={spy} />);
    fireEvent.click(screen.getByRole('button', { name: 'Add name' }));
    expect(boxes()).toHaveLength(2);
    fireEvent.click(screen.getByRole('button', { name: 'Remove Pumps' }));
    expect(boxes()).toHaveLength(1);
    expect(spy.mock.lastCall![0]).toHaveLength(1);
    expect(spy.mock.lastCall![0][0].text).toBe('');
  });
  it('Add is disabled at 20, with the reason shown; Enter adds nothing', () => {
    const twenty = Array.from({ length: 20 }, (_, i) => n(`i${i}`, `Name ${i}`));
    render(<Host initial={twenty} />);
    const add = screen.getByRole('button', { name: 'Add name' }) as HTMLButtonElement;
    expect(add.disabled).toBe(true);
    expect(screen.getByText(en.erp.names.max)).toBeTruthy();
    fireEvent.keyDown(boxes()[19], { key: 'Enter' });
    expect(boxes()).toHaveLength(20);
  });
  it('a created name is read-only, locked, linked to its row and cannot be removed', () => {
    const status: NameStatus = { '1': [{ row: 'r9', table_id: 'tab', deleted: false }] };
    render(<Host initial={[n('1', 'Pumps'), n('2', 'Valves')]} status={status} />);
    expect(boxes()[0].readOnly).toBe(true);
    expect(boxes()[1].readOnly).toBe(false);
    const link = screen.getByRole('link', { name: 'Open Pumps' });
    expect(link.getAttribute('href')).toBe('/en/erp/t/tab?row=r9');
    expect(screen.queryByRole('button', { name: 'Remove Pumps' })).toBeNull();
    expect(screen.getByRole('button', { name: 'Remove Valves' })).toBeTruthy();
    expect(screen.getByText(en.erp.names.createdHint)).toBeTruthy();
  });
  it('a created name in a table the person cannot open stays locked, without a link', () => {
    const status: NameStatus = { '1': [{ row: 'r9', table_id: 'tab', deleted: false }] };
    render(<Host initial={[n('1', 'Pumps')]} status={status} tables={[]} />);
    expect(boxes()[0].readOnly).toBe(true);
    expect(screen.queryByRole('link')).toBeNull();
    expect(screen.queryByRole('button', { name: 'Remove Pumps' })).toBeNull();
  });
  it('Enter in an empty box adds nothing', () => {
    render(<Host initial={[n('1', ' ')]} />);
    fireEvent.keyDown(boxes()[0], { key: 'Enter' });
    expect(boxes()).toHaveLength(1);
  });
  it('a name whose row was deleted is marked, not editable, removable', () => {
    const status: NameStatus = { '1': [{ row: 'r9', table_id: 'tab', deleted: true }] };
    const spy = vi.fn();
    render(<Host initial={[n('1', 'Pumps')]} status={status} spy={spy} />);
    expect(boxes()[0].readOnly).toBe(true);
    expect(screen.getByText(en.erp.names.deleted)).toBeTruthy();
    expect(screen.queryByRole('link')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Remove Pumps' }));
    expect(spy).toHaveBeenLastCalledWith([]);
  });
});
