import { describe, expect, it } from 'vitest';
import { activeFilter, applyPrefsChange } from '@/lib/erp/prefs';
import { emptyPrefs } from '@/lib/erp/query';
import type { GridPrefs } from '@/lib/erp/types';

const cond = (n: number) => ({ field: `f${n}`, op: 'empty' as const });

describe('applyPrefsChange', () => {
  it('refuses a 4th sort key', () => {
    let p = emptyPrefs();
    for (const f of ['a', 'b', 'c']) p = applyPrefsChange(p, { kind: 'sort_add', key: { field: f, dir: 'asc' } });
    expect(p.sort).toHaveLength(3);
    expect(applyPrefsChange(p, { kind: 'sort_add', key: { field: 'd', dir: 'asc' } })).toBe(p);
  });

  it('sets, moves and removes sort keys', () => {
    let p: GridPrefs = { ...emptyPrefs(), sort: [{ field: 'a', dir: 'asc' }, { field: 'b', dir: 'asc' }] };
    p = applyPrefsChange(p, { kind: 'sort_set', index: 0, key: { field: 'a', dir: 'desc' } });
    expect(p.sort[0]).toEqual({ field: 'a', dir: 'desc' });
    p = applyPrefsChange(p, { kind: 'sort_move', from: 1, to: 0 });
    expect(p.sort.map((s) => s.field)).toEqual(['b', 'a']);
    p = applyPrefsChange(p, { kind: 'sort_remove', index: 0 });
    expect(p.sort.map((s) => s.field)).toEqual(['a']);
  });

  it('refuses a 21st condition', () => {
    let p = emptyPrefs();
    for (let i = 0; i < 20; i++) p = applyPrefsChange(p, { kind: 'filter_add', cond: cond(i) });
    expect(p.filter.conds).toHaveLength(20);
    expect(applyPrefsChange(p, { kind: 'filter_add', cond: cond(21) })).toBe(p);
  });

  it('sets mode, edits and removes conditions, and clears them', () => {
    let p = applyPrefsChange(emptyPrefs(), { kind: 'filter_add', cond: cond(1) });
    p = applyPrefsChange(p, { kind: 'filter_add', cond: cond(2) });
    p = applyPrefsChange(p, { kind: 'filter_mode', mode: 'or' });
    expect(p.filter.mode).toBe('or');
    p = applyPrefsChange(p, { kind: 'filter_set', index: 1, cond: cond(9) });
    expect(p.filter.conds[1].field).toBe('f9');
    p = applyPrefsChange(p, { kind: 'filter_remove', index: 0 });
    expect(p.filter.conds.map((c) => c.field)).toEqual(['f9']);
    p = applyPrefsChange(p, { kind: 'filter_clear' });
    expect(p.filter.conds).toEqual([]);
  });

  it('clamps column width to 60-600', () => {
    expect(applyPrefsChange(emptyPrefs(), { kind: 'width', field: 'a', px: 20 }).widths.a).toBe(60);
    expect(applyPrefsChange(emptyPrefs(), { kind: 'width', field: 'a', px: 900 }).widths.a).toBe(600);
    expect(applyPrefsChange(emptyPrefs(), { kind: 'width', field: 'a', px: 200.4 }).widths.a).toBe(200);
  });

  it('toggling a hidden field twice restores the original; show_all empties the list', () => {
    const p0 = emptyPrefs();
    const p1 = applyPrefsChange(p0, { kind: 'hide_toggle', field: 'x' });
    expect(p1.hidden).toEqual(['x']);
    expect(applyPrefsChange(p1, { kind: 'hide_toggle', field: 'x' })).toEqual(p0);
    expect(applyPrefsChange(p1, { kind: 'show_all' }).hidden).toEqual([]);
  });

  it('does not mutate its input', () => {
    const p = emptyPrefs();
    applyPrefsChange(p, { kind: 'hide_toggle', field: 'x' });
    expect(p.hidden).toEqual([]);
  });
});

describe('activeFilter', () => {
  it('drops conditions that need a value and have none', () => {
    const p: GridPrefs = {
      ...emptyPrefs(),
      filter: { mode: 'and', conds: [
        { field: 'a', op: 'contains' },
        { field: 'a', op: 'contains', value: 'x' },
        { field: 'b', op: 'empty' },
        { field: 'c', op: 'any_of', value: [] },
        { field: 'd', op: 'eq', value: 0 },
      ] },
    };
    expect(activeFilter(p).conds.map((c) => `${c.field}:${c.op}`)).toEqual(['a:contains', 'b:empty', 'd:eq']);
  });
});
