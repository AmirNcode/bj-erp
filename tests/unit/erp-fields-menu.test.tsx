import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FieldsPanel } from '@/app/[locale]/(app)/erp/_components/grid/FieldsMenu';
import { emptyPrefs } from '@/lib/erp/query';
import type { ErpField } from '@/lib/erp/types';

vi.mock('@/lib/actions/erp', () => ({ erpPeople: vi.fn() }));
afterEach(cleanup);
const f = (id: string, position: number) => ({ id, table_id: 't', type: 'text', name_fa: null, name_en: id, config: {}, position, active: true }) as ErpField;
const fields = [f('Name', 0), f('Status', 1), f('Deadline', 2), f('Customer', 3)];

function show(onOrder?: (ids: string[]) => Promise<string | null>) {
  const onChange = vi.fn();
  render(
    <NextIntlClientProvider locale="en" messages={en}>
      <FieldsPanel fields={fields} primaryId="Name" prefs={emptyPrefs()} locale="en" onChange={onChange} onOrder={onOrder} />
    </NextIntlClientProvider>,
  );
  return onChange;
}
const names = () => screen.getAllByRole('checkbox').map((c) => c.closest('label')!.querySelector('span')!.textContent);
const apply = () => screen.getByRole('button', { name: 'Apply' }) as HTMLButtonElement;

describe('FieldsPanel', () => {
  it('Apply is off until the order changes, off again when it is put back', () => {
    show(vi.fn());
    expect(apply().disabled).toBe(true);
    fireEvent.keyDown(screen.getByRole('button', { name: 'Move Status' }), { key: 'ArrowDown' });
    expect(names()).toEqual(['Name', 'Deadline', 'Status', 'Customer']);
    expect(apply().disabled).toBe(false);
    fireEvent.keyDown(screen.getByRole('button', { name: 'Move Status' }), { key: 'ArrowUp' });
    expect(apply().disabled).toBe(true);
  });
  it('a moved field keeps the keyboard focus', () => {
    show(vi.fn());
    const b = screen.getByRole('button', { name: 'Move Customer' });
    b.focus();
    fireEvent.keyDown(b, { key: 'ArrowUp' });
    expect(document.activeElement).toBe(screen.getByRole('button', { name: 'Move Customer' }));
  });
  it('Apply sends the order without the primary field; an error is shown and the order kept', async () => {
    const onOrder = vi.fn().mockResolvedValue('Could not save.');
    show(onOrder);
    fireEvent.keyDown(screen.getByRole('button', { name: 'Move Customer' }), { key: 'ArrowUp' });
    fireEvent.click(apply());
    expect(onOrder).toHaveBeenCalledWith(['Status', 'Customer', 'Deadline']);
    await waitFor(() => expect(screen.getByRole('alert').textContent).toBe('Could not save.'));
    expect(names()).toEqual(['Name', 'Status', 'Customer', 'Deadline']);
  });
  it('someone who cannot build only shows and hides', () => {
    const onChange = show();
    expect(screen.queryByRole('button', { name: 'Apply' })).toBeNull();
    expect(screen.queryByRole('button', { name: /^Move/ })).toBeNull();
    fireEvent.click(screen.getByRole('checkbox', { name: 'Status' }));
    expect(onChange).toHaveBeenCalledWith({ kind: 'hide_toggle', field: 'Status', automatic: false });
  });
});
