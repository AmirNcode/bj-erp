import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FieldsPanel } from '@/app/[locale]/(app)/erp/_components/grid/FieldsMenu';
import { emptyPrefs } from '@/lib/erp/query';
import type { ErpField } from '@/lib/erp/types';

vi.mock('@/lib/actions/erp', () => ({ erpPeople: vi.fn() }));
afterEach(cleanup);
const f = (id: string, position: number, type = 'text') => ({ id, table_id: 't', type, name_fa: null, name_en: id, config: {}, position, active: true }) as ErpField;
const fields = [f('Name', 0), f('Status', 1), f('Deadline', 2), f('Customer', 3), f('Made by', 4, 'created_by')];

function show() {
  const onChange = vi.fn();
  const onDone = vi.fn();
  render(
    <NextIntlClientProvider locale="en" messages={en}>
      <FieldsPanel fields={fields} primaryId="Name" prefs={emptyPrefs()} locale="en" onChange={onChange} onDone={onDone} />
    </NextIntlClientProvider>,
  );
  return { onChange, onDone };
}
const names = () => screen.getAllByRole('checkbox').map((c) => c.closest('label')!.querySelector('span')!.textContent);
const apply = () => screen.getByRole('button', { name: 'Apply' }) as HTMLButtonElement;

describe('Manage fields panel', () => {
  it('Apply is off until something changes, off again when it is put back', () => {
    show();
    expect(apply().disabled).toBe(true);
    fireEvent.keyDown(screen.getByRole('button', { name: 'Move Status' }), { key: 'ArrowDown' });
    expect(names()).toEqual(['Name', 'Deadline', 'Status', 'Customer', 'Made by']);
    expect(apply().disabled).toBe(false);
    fireEvent.keyDown(screen.getByRole('button', { name: 'Move Status' }), { key: 'ArrowUp' });
    expect(apply().disabled).toBe(true);
  });
  it('the primary field stays first, shown and fixed', () => {
    show();
    expect((screen.getByRole('checkbox', { name: /^Name/ }) as HTMLInputElement).disabled).toBe(true);
    expect(screen.queryByRole('button', { name: 'Move Name' })).toBeNull();
  });
  it('nothing is sent until Apply; Apply sends order and show / hide together', () => {
    const { onChange, onDone } = show();
    fireEvent.keyDown(screen.getByRole('button', { name: 'Move Customer' }), { key: 'ArrowUp' });
    fireEvent.click(screen.getByRole('checkbox', { name: 'Status' }));
    fireEvent.click(screen.getByRole('checkbox', { name: 'Made by' }));
    expect(onChange).not.toHaveBeenCalled();
    fireEvent.click(apply());
    expect(onChange).toHaveBeenCalledWith({
      kind: 'fields_set', order: ['Status', 'Customer', 'Deadline', 'Made by'], hidden: ['Status'], shown: ['Made by'],
    });
    expect(onDone).toHaveBeenCalled();
  });
  it('Cancel drops the draft', () => {
    const { onChange, onDone } = show();
    fireEvent.click(screen.getByRole('checkbox', { name: 'Status' }));
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(onChange).not.toHaveBeenCalled();
    expect(onDone).toHaveBeenCalled();
  });
});
