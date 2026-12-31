import { describe, expect, it } from 'vitest';
import {
  changedCells, createCells, defaultValues, isEmptyValue, isInputItem, itemHelp, itemLabel, missingRequired, moveItem, rowValues, shownItems, visibleItems,
} from '@/lib/erp/forms';
import type { ErpField, ErpForm, ErpRow, FormItem } from '@/lib/erp/types';
import cases from '../fixtures/erp-form-visibility-cases.json';

const fld = (id: string, type: ErpField['type'], over: Partial<ErpField> = {}): ErpField => ({
  id, table_id: 't', type, name_fa: `نام ${id}`, name_en: `Name ${id}`, config: {}, position: 0, active: true, ...over,
});
const item = (field_id: string, over: Partial<Extract<FormItem, { t: 'field' }>> = {}): FormItem =>
  ({ t: 'field', field_id, required: false, ...over });
const form = (fields: ErpField[], items: FormItem[]): ErpForm => ({
  id: 'f', table_id: 't', kind: 'create', name_fa: 'ف', name_en: 'en', position: 0, active: true, intro_fa: null, intro_en: null,
  items, version: 1, created_at: '', created_by: null, updated_at: '', updated_by: null,
  table: { id: 't', name_fa: 'ج', name_en: 'en', schema_version: 1, access: 'form', primary_field_id: fields[0]?.id ?? '' },
  fields, linked: {},
});

describe('visibleItems', () => {
  it('drops retired and missing fields, keeps headings', () => {
    const h: FormItem = { t: 'heading', id: 'h', text_fa: 'س' };
    const f = form([fld('a', 'text'), fld('b', 'text', { active: false })], [item('a'), item('b'), item('zz'), h]);
    expect(visibleItems(f)).toEqual([item('a'), h]);
  });
});

describe('isEmptyValue / isInputItem', () => {
  it('knows the empty values', () => {
    for (const v of [undefined, null, '', false, []]) expect(isEmptyValue(v as never)).toBe(true);
    for (const v of ['a', 0, true, ['a']]) expect(isEmptyValue(v as never)).toBe(false);
  });
  it('refuses computed fields and assignment fields without the right', () => {
    expect(isInputItem(fld('a', 'lookup'), true)).toBe(false);
    expect(isInputItem(fld('a', 'rollup'), true)).toBe(false);
    expect(isInputItem(fld('a', 'formula'), true)).toBe(false);
    expect(isInputItem(fld('a', 'auto_number'), true)).toBe(false);
    const as = fld('p', 'person', { config: { assign: true } });
    expect(isInputItem(as, false)).toBe(false);
    expect(isInputItem(as, true)).toBe(true);
    expect(isInputItem(fld('t', 'text'), false)).toBe(true);
  });
});

describe('missingRequired', () => {
  const fields = [
    fld('t', 'text'), fld('c', 'checkbox'), fld('l', 'link', { config: { owner: true, multiple: true } }),
    fld('m', 'person', { config: { multiple: true } }), fld('as', 'person', { config: { assign: true } }),
    fld('lk', 'lookup'), fld('fx', 'formula'),
  ];
  const f = form(fields, fields.map((x) => item(x.id, { required: true })));
  it('lists empties in form order, skipping assignment and read-only fields', () => {
    expect(missingRequired(f, { t: '', c: false, l: [], m: [] })).toEqual(['t', 'c', 'l', 'm']);
    expect(missingRequired(f, { t: 'x', c: true, l: ['r'], m: ['p'] })).toEqual([]);
  });
  it('ignores items not required', () => {
    expect(missingRequired(form([fld('t', 'text')], [item('t')]), {})).toEqual([]);
  });
});

describe('changedCells', () => {
  const own = fld('o', 'link', { config: { owner: true, multiple: true } });
  const rev = fld('r', 'link', { config: { owner: false, multiple: true } });
  const as = fld('as', 'person', { config: { assign: true } });
  const fields = [fld('t', 'text'), fld('u', 'text'), own, rev, as];
  const f = form(fields, fields.map((x) => item(x.id)));
  it('drops unchanged, nulls cleared, keeps changes', () => {
    expect(changedCells(f, { t: 'a', u: 'b' }, { t: 'a', u: 'c' }, true)).toEqual({ u: 'c' });
    expect(changedCells(f, { t: 'a' }, { t: null }, true)).toEqual({ t: null });
    expect(changedCells(f, {}, { t: 'x' }, true)).toEqual({ t: 'x' });
  });
  it('owner link sends the full list, reverse a delta', () => {
    expect(changedCells(f, { o: ['a'] }, { o: ['a', 'b'] }, true)).toEqual({ o: ['a', 'b'] });
    expect(changedCells(f, { o: ['a'] }, { o: [] }, true)).toEqual({ o: [] });
    expect(changedCells(f, { r: ['a'] }, { r: ['b'] }, true)).toEqual({ r: { added: ['b'], removed: ['a'] } });
    expect(changedCells(f, { o: ['a', 'b'] }, { o: ['b', 'a'] }, true)).toEqual({ o: ['b', 'a'] });
    expect(changedCells(f, { r: ['a', 'b'] }, { r: ['b', 'a'] }, true)).toEqual({});
    expect(changedCells(f, { o: ['a'] }, { o: ['a'] }, true)).toEqual({});
  });
  it('drops an assignment field without the right', () => {
    expect(changedCells(f, {}, { as: 'p' }, false)).toEqual({});
    expect(changedCells(f, {}, { as: 'p' }, true)).toEqual({ as: 'p' });
  });
});

describe('rowValues', () => {
  it('reads links from computed and cells otherwise', () => {
    const l = fld('l', 'link', { config: { owner: true } });
    const f = form([fld('t', 'text'), l], [item('t'), item('l')]);
    const row = { id: 'r', cells: { t: 'x' }, computed: { l: { rows: [{ id: 'a', p: null }, { id: 'b', p: null }], total: 2 } } } as unknown as ErpRow;
    expect(rowValues(f, row)).toEqual({ t: 'x', l: ['a', 'b'] });
  });
});

describe('itemLabel / itemHelp', () => {
  const field = fld('a', 'text', { name_en: 'Name a' });
  const it1 = item('a') as Extract<FormItem, { t: 'field' }>;
  it('falls back to the field name', () => {
    expect(itemLabel(it1, field, 'fa')).toBe('نام a');
    expect(itemLabel(it1, field, 'en')).toBe('Name a');
    expect(itemLabel({ ...it1, label_fa: 'برچسب' }, field, 'en')).toBe('Name a');
    expect(itemLabel({ ...it1, label_fa: 'برچسب', label_en: 'Lbl' }, field, 'en')).toBe('Lbl');
    expect(itemLabel(it1, fld('a', 'text', { name_fa: null }), 'fa')).toBe('Name a');
  });
  it('help falls back to fa, none is null', () => {
    expect(itemHelp(it1, 'en')).toBeNull();
    expect(itemHelp({ ...it1, help_fa: 'راهنما' }, 'en')).toBe('راهنما');
    expect(itemHelp({ ...it1, help_fa: 'راهنما', help_en: 'Help' }, 'en')).toBe('Help');
    expect(itemHelp({ ...it1, help_en: 'Help' }, 'fa')).toBeNull();
  });
});

describe('moveItem', () => {
  const a = ['a', 'b', 'c', 'd'].map((id) => item(id));
  const ids = (xs: FormItem[]) => xs.map((x) => (x.t === 'field' ? x.field_id : x.id)).join('');
  it('moves forward and backward', () => {
    expect(ids(moveItem(a, 0, 2))).toBe('bcad');
    expect(ids(moveItem(a, 3, 1))).toBe('adbc');
  });
  it('same index or out of range leaves a copy', () => {
    for (const r of [moveItem(a, 1, 1), moveItem(a, -1, 2), moveItem(a, 0, 9)]) {
      expect(ids(r)).toBe('abcd');
      expect(r).not.toBe(a);
    }
  });
});

describe('shownItems', () => {
  // The database runs the same cases (tests/sql/erp-form-show-when.sql).
  it.each(cases as unknown as { name: string; items: FormItem[]; fields: Partial<ErpField>[]; cells: Record<string, never>; shown: string[] }[])(
    '$name', ({ items, fields, cells, shown }) => {
      const f = form(fields.map((x) => fld(x.id!, x.type!, x)), items);
      expect(shownItems(f, cells).flatMap((it) => (it.t === 'field' ? [it.field_id] : []))).toEqual(shown);
    });
  it('a hidden required item is not missing', () => {
    const f = form([fld('box', 'checkbox'), fld('a', 'text')], [item('box'), item('a', { required: true, show_when: { field_id: 'box', values: true } })]);
    expect(missingRequired(f, {})).toEqual([]);
    expect(missingRequired(f, { box: true })).toEqual(['a']);
  });
});

describe('defaultValues / createCells', () => {
  const sel = fld('s', 'single_select', { config: { default: 'o1', options: [] } });
  const multi = fld('m', 'multi_select', { config: { default: ['o1', 'o2'], options: [] } });
  const chk = fld('c', 'checkbox', { config: { default: true } });
  const plain = fld('t', 'text');
  const person = fld('p', 'person', { config: { assign: true, default: 'x' } as never });
  const f = form([plain, sel, multi, chk, person], [item('t'), item('s'), item('m'), item('c'), item('p')]);
  it('collects defaults of input items; assignment fields only when allowed', () => {
    expect(defaultValues(f, false)).toEqual({ s: 'o1', m: ['o1', 'o2'], c: true });
    expect(defaultValues(f, true)).toMatchObject({ s: 'o1', p: 'x' });
  });
  it('skips retired fields', () => {
    const g = form([plain, { ...sel, active: false }], [item('t'), item('s')]);
    expect(defaultValues(g, false)).toEqual({});
  });
  it('untouched default is sent as its value', () => {
    expect(createCells(f, { s: 'o1', m: ['o1', 'o2'], c: true }, false)).toEqual({ s: 'o1', m: ['o1', 'o2'], c: true });
  });
  it('a cleared default is an explicit null', () => {
    expect(createCells(f, { s: null, m: [], c: false, t: 'hi' }, false)).toEqual({ t: 'hi', s: null, m: null, c: null });
    expect(createCells(f, { t: 'hi' }, false)).toEqual({ t: 'hi', s: null, m: null, c: null });
  });
  it('no defaults = changedCells', () => {
    const g = form([plain], [item('t')]);
    expect(createCells(g, { t: 'a' }, false)).toEqual({ t: 'a' });
    expect(createCells(g, {}, false)).toEqual({});
  });
});
