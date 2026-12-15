import { describe, expect, it } from 'vitest';
import { historyLine } from '@/lib/erp/history';
import type { ErpField, HistoryEntry } from '@/lib/erp/types';

const field = (id: string, over: Partial<ErpField> = {}): ErpField => ({
  id, table_id: 't', type: 'text', name_fa: `نام ${id}`, name_en: `Name ${id}`, config: {}, position: 0, active: true, ...over,
});
const entry = (over: Partial<HistoryEntry>): HistoryEntry => ({
  seq: '1', at: '2026-12-01T10:00:00Z', actor_name: 'A', op: 'update', field_id: 'a', old: null, new: null, ...over,
});
const ctx = { locale: 'en' as const, people: {}, currencies: [], places: null };

describe('historyLine', () => {
  it('shows a plain change with the field name', () => {
    const l = historyLine(entry({ old: 'x', new: 'y' }), [field('a')], ctx);
    expect(l).toEqual({ kind: 'update', field: 'Name a', from: 'x', to: 'y', retired: false });
  });
  it('shows an empty old value as a dash', () => {
    const l = historyLine(entry({ old: null, new: 'y' }), [field('a')], ctx);
    expect(l.from).toBe('—');
    expect(l.to).toBe('y');
  });
  it('shows an emptied value as a dash', () => {
    expect(historyLine(entry({ old: 'x', new: null }), [field('a')], ctx).to).toBe('—');
  });
  it('flags a retired field', () => {
    expect(historyLine(entry({}), [field('a', { active: false })], ctx).retired).toBe(true);
  });
  it('flags a field missing from the list as retired with no name', () => {
    const l = historyLine(entry({ field_id: 'gone' }), [field('a')], ctx);
    expect(l).toMatchObject({ retired: true, field: '' });
  });
  it('uses the farsi name in fa', () => {
    expect(historyLine(entry({}), [field('a')], { ...ctx, locale: 'fa' }).field).toBe('نام a');
  });
  it("shows an option's current name", () => {
    const f = field('a', {
      type: 'single_select',
      config: { options: [{ id: 'o1', name_fa: 'الف', name_en: 'Renamed', color: 'blue', active: true }] },
    });
    const l = historyLine(entry({ old: 'o1', new: null }), [f], ctx);
    expect(l.from).toBe('Renamed');
  });
  it('names a person', () => {
    const f = field('a', { type: 'person' });
    const l = historyLine(entry({ new: 'p1' }), [f], { ...ctx, people: { p1: { id: 'p1', full_name: 'Sara', active: true } } });
    expect(l.to).toBe('Sara');
  });
  it('reads create and delete entries', () => {
    expect(historyLine(entry({ op: 'create', field_id: null }), [], ctx))
      .toEqual({ kind: 'create', field: '', from: '—', to: '—', retired: false });
    expect(historyLine(entry({ op: 'delete', field_id: null }), [], ctx).kind).toBe('delete');
  });
});

describe('historyLine link fields', () => {
  const primary = field('n');
  const link = field('l', { type: 'link', config: { target_table_id: 'T2', owner: true } });
  const linked = { T2: { id: 'T2', module_id: 'm', name_fa: 'مشتری', name_en: 'Customers', retired: false, primary_field_id: 'n', fields: [primary] } };
  const lctx = { ...ctx, linked };
  const refs = {
    a: { p: 'Acme', deleted: false }, b: { p: 'Beta', deleted: true }, c: { p: 'Core', deleted: false },
  };
  it('owner side diffs the arrays', () => {
    const l = historyLine(entry({ field_id: 'l', old: ['a', 'b'] as never, new: ['a', 'c'] as never, refs }), [link], lctx);
    expect(l.links).toEqual({
      added: [{ label: 'Core', deleted: false }], removed: [{ label: 'Beta', deleted: true }], reordered: false,
    });
    expect(l).toMatchObject({ kind: 'update', from: '', to: '', retired: false });
  });
  it('detects a reorder', () => {
    const l = historyLine(entry({ field_id: 'l', old: ['a', 'c'] as never, new: ['c', 'a'] as never, refs }), [link], lctx);
    expect(l.links).toEqual({ added: [], removed: [], reordered: true });
  });
  it('null old means everything is added', () => {
    const l = historyLine(entry({ field_id: 'l', old: null, new: ['a'] as never, refs }), [link], lctx);
    expect(l.links?.added).toEqual([{ label: 'Acme', deleted: false }]);
  });
  it('reverse side takes the delta as given', () => {
    const rev = field('l', { type: 'link', config: { target_table_id: 'T2', owner: false } });
    const l = historyLine(entry({ field_id: 'l', old: null, new: { added: ['a'], removed: ['b'] }, refs }), [rev], lctx);
    expect(l.links).toEqual({ added: [{ label: 'Acme', deleted: false }], removed: [{ label: 'Beta', deleted: true }], reordered: false });
  });
  it('an id without a refs entry reads as a dash', () => {
    const l = historyLine(entry({ field_id: 'l', old: [] as never, new: ['zz'] as never, refs }), [link], lctx);
    expect(l.links?.added).toEqual([{ label: '—', deleted: false }]);
  });
});

describe('historyLine person arrays', () => {
  const p = field('p', { type: 'person', config: { multiple: true } });
  const pctx = { locale: 'en' as const, people: { a: { id: 'a', full_name: 'Ali', active: true } }, currencies: [], places: null };
  it('lists added and removed people', () => {
    const l = historyLine(entry({ field_id: 'p', old: ['a'] as never, new: ['b'] as never }), [p], pctx);
    expect(l.links).toEqual({ added: [{ label: '—', deleted: false }], removed: [{ label: 'Ali', deleted: false }], reordered: false });
    expect(l.from).toBe('');
  });
  it('a string to a one-item array reads as no change', () => {
    const l = historyLine(entry({ field_id: 'p', old: 'a', new: ['a'] as never }), [p], pctx);
    expect(l.links).toEqual({ added: [], removed: [], reordered: false });
  });
  it('null counts as empty', () => {
    const l = historyLine(entry({ field_id: 'p', old: null, new: ['a'] as never }), [p], pctx);
    expect(l.links?.added).toEqual([{ label: 'Ali', deleted: false }]);
  });
});
