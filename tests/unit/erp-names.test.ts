import { describe, expect, it } from 'vitest';
import { parseCellInput } from '@/lib/erp/cellInput';
import { displayCell } from '@/lib/erp/format';
import { nameLock, parseNames } from '@/lib/erp/names';
import { OPS_BY_TYPE, sortable } from '@/lib/erp/query';
import { TYPE_KEYWORDS, TYPE_GROUPS, TYPE_ICONS } from '@/lib/erp/fieldTypes';
import { typeTargets } from '@/lib/erp/fieldForm';
import { changedCells, createCells, isEmptyValue, rowValues } from '@/lib/erp/forms';
import type { ErpField, ErpForm, ErpRow, NameItem } from '@/lib/erp/types';

const n = (id: string, text: string): NameItem => ({ id, text });
const field = (over: Partial<ErpField> = {}): ErpField => ({
  id: 'f', table_id: 't', type: 'names', name_fa: null, name_en: 'Names', config: {}, position: 0, active: true, ...over,
});

describe('parseNames', () => {
  it('trims and drops blank boxes; empty is null', () => {
    expect(parseNames([n('1', '  Pumps '), n('2', '   '), n('3', 'Valves')])).toEqual({ ok: true, value: [n('1', 'Pumps'), n('3', 'Valves')] });
    expect(parseNames([n('1', ' ')])).toEqual({ ok: true, value: null });
    expect(parseNames([])).toEqual({ ok: true, value: null });
  });
  it('refuses more than 20 names, blaming the 21st box', () => {
    const many = Array.from({ length: 21 }, (_, i) => n(String(i), `name ${i}`));
    expect(parseNames(many)).toEqual({ ok: false, reason: 'too_many_names', index: 20 });
    expect(parseNames(many.slice(0, 20)).ok).toBe(true);
  });
  it('blank boxes do not count toward 20', () => {
    const items = [...Array.from({ length: 20 }, (_, i) => n(String(i), `n${i}`)), n('x', '')];
    expect(parseNames(items).ok).toBe(true);
  });
  it('refuses a name over 200 characters', () => {
    expect(parseNames([n('1', 'a'.repeat(200))]).ok).toBe(true);
    expect(parseNames([n('1', 'ok'), n('2', 'a'.repeat(201))])).toEqual({ ok: false, reason: 'too_long', index: 1 });
  });
  it('refuses two equal names by name key (case, spaces, Arabic letters, ZWNJ)', () => {
    expect(parseNames([n('1', 'Pump  A'), n('2', 'pump a')])).toEqual({ ok: false, reason: 'name_twice', index: 1 });
    expect(parseNames([n('1', 'علي'), n('2', 'علی')])).toEqual({ ok: false, reason: 'name_twice', index: 1 });
    expect(parseNames([n('1', 'می‌خواهم'), n('2', 'میخواهم')])).toEqual({ ok: false, reason: 'name_twice', index: 1 });
  });
});

describe('nameLock', () => {
  const status = { a: [{ row: 'r1', table_id: 't', deleted: false }], b: [{ row: 'r2', table_id: 't', deleted: true }],
    c: [{ row: 'r3', table_id: 't', deleted: true }, { row: 'r4', table_id: 't', deleted: false }] };
  it('open / created / deleted', () => {
    expect(nameLock(undefined, 'a')).toBe('open');
    expect(nameLock(status, 'zzz')).toBe('open');
    expect(nameLock(status, 'a')).toBe('created');
    expect(nameLock(status, 'b')).toBe('deleted');
    expect(nameLock(status, 'c')).toBe('created');
  });
});

describe('names field type', () => {
  it('parseCellInput validates a list', () => {
    const f = field();
    expect(parseCellInput(f, [n('1', ' A ')])).toEqual({ value: [n('1', 'A')] });
    expect(parseCellInput(f, null)).toEqual({ value: null });
    expect(parseCellInput(f, [n('1', ' ')])).toEqual({ value: null });
    expect(parseCellInput(f, [n('1', 'A'), n('2', 'a')])).toEqual({ error: 'name_twice' });
    expect(parseCellInput(f, 'text')).toEqual({ error: 'bad_value' });
  });
  it('displayCell joins the texts per language', () => {
    const ctx = { people: {}, currencies: [], places: null };
    expect(displayCell(field(), [n('1', 'A'), n('2', 'B')], { ...ctx, locale: 'en' })).toBe('A, B');
    expect(displayCell(field(), [n('1', 'الف'), n('2', 'ب')], { ...ctx, locale: 'fa' })).toBe('الف، ب');
  });
  it('picker, filter, sort and conversion tables', () => {
    expect(TYPE_GROUPS.find((g) => g.key === 'choices')?.types).toContain('names');
    expect(TYPE_ICONS.names).toBeTruthy();
    expect(TYPE_KEYWORDS.names).toBe('Name list فهرست نام‌ها');
    expect(OPS_BY_TYPE.names).toEqual(['empty', 'not_empty']);
    expect(sortable('names')).toBe(false);
    expect(typeTargets(field(), false)).toEqual([]);
    expect(typeTargets(field({ type: 'text' }), false)).not.toContain('names');
  });
  it('form helpers carry the list', () => {
    expect(isEmptyValue([])).toBe(true);
    const f = field({ id: 'nf' });
    const form = { items: [{ t: 'field', field_id: 'nf', required: false }], fields: [f] } as unknown as ErpForm;
    const row = { cells: { nf: [n('1', 'A')] } } as unknown as ErpRow;
    expect(rowValues(form, row)).toEqual({ nf: [n('1', 'A')] });
    expect(changedCells(form, { nf: [n('1', 'A')] }, { nf: [n('1', 'A'), n('2', 'B')] }, true)).toEqual({ nf: [n('1', 'A'), n('2', 'B')] });
    expect(changedCells(form, { nf: [n('1', 'A')] }, { nf: [] }, true)).toEqual({ nf: null });
    expect(createCells(form, { nf: [n('1', 'A')] }, true)).toEqual({ nf: [n('1', 'A')] });
  });
});
