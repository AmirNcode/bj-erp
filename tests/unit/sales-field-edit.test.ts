import { describe, expect, it } from 'vitest';
import { changedRows, draftFromDef, emptyDraft, isBlank } from '@/lib/sales/fieldEdit';
import { parseFieldOptions } from '@/lib/sales/fieldOptions';
import type { FieldDef } from '@/lib/sales/types';

const def = (id: string, over: Partial<FieldDef> = {}): FieldDef => ({
  id, entity: 'rfp', key: `x_${id}`, label_fa: `ف${id}`, label_en: `En ${id}`, type: 'text', options: [],
  position: 1, show_in_list: false, active: true, ...over,
});

describe('field edit', () => {
  it('reuses the comma splitter', () => {
    expect(parseFieldOptions('a, b،c,,A', 'comma')).toEqual(['a', 'b', 'c']);
  });

  it('untouched drafts change nothing', () => {
    const defs = [def('1'), def('2')];
    expect(changedRows(defs.map(draftFromDef), defs)).toEqual({ rows: [], index: [] });
  });

  it('sends only the flipped key', () => {
    const defs = [def('1')];
    const d = defs.map(draftFromDef);
    d[0].show_in_list = true;
    expect(changedRows(d, defs).rows).toEqual([{ id: '1', show_in_list: true }]);
  });

  it('an untouched Values cell never re-splits a stored comma', () => {
    const defs = [def('1', { type: 'select', options: ['1,000 bar', 'x'] })];
    expect(changedRows(defs.map(draftFromDef), defs).rows).toEqual([]);
  });

  it('ignores a blank new row, sends a new List row in full', () => {
    const defs: FieldDef[] = [];
    const blank = emptyDraft();
    const list = { ...emptyDraft(), label_fa: ' نوع ', type: 'select' as const, values: 'a, b' };
    expect(isBlank(blank)).toBe(true);
    expect(changedRows([blank, list], defs)).toEqual({
      rows: [{ id: null, label_fa: 'نوع', label_en: '', type: 'select', show_in_list: false, active: true, options: ['a', 'b'] }],
      index: [1],
    });
  });

  it('index maps back to draft positions', () => {
    const defs = [def('1'), def('2'), def('3')];
    const d = defs.map(draftFromDef);
    d[0].active = false;
    d[2].label_en = 'New';
    expect(changedRows(d, defs).index).toEqual([0, 2]);
  });
});
