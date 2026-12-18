import { describe, expect, it } from 'vitest';
import { OPS_BY_TYPE, emptyPrefs, filterable, normaliseDigits, opNeedsValue, opsForField, sortable, toQuery } from '@/lib/erp/query';
import type { ErpField } from '@/lib/erp/types';

describe('OPS_BY_TYPE', () => {
  it('matches the SQL table', () => {
    const text = ['contains', 'not_contains', 'is', 'is_not', 'empty', 'not_empty'];
    const num = ['eq', 'ne', 'lt', 'lte', 'gt', 'gte', 'empty', 'not_empty'];
    expect(OPS_BY_TYPE).toEqual({
      text, long_text: text, number: num, money: num,
      auto_number: ['eq', 'ne', 'lt', 'lte', 'gt', 'gte'],
      link: ['empty', 'not_empty', 'any_of'], lookup: [], rollup: [], formula: [],
      date: ['is', 'before', 'after', 'on_or_before', 'on_or_after', 'empty', 'not_empty'],
      single_select: ['any_of', 'none_of', 'empty', 'not_empty'],
      multi_select: ['any_of', 'all_of', 'none_of', 'empty', 'not_empty'],
      checkbox: ['checked', 'not_checked'],
      person: ['any_of', 'none_of', 'me', 'empty', 'not_empty'],
      currency: ['any_of', 'empty'],
      province: ['any_of', 'none_of', 'empty', 'not_empty'], city: ['any_of', 'none_of', 'empty', 'not_empty'],
      names: ['empty', 'not_empty'],
      email: text, url: text, phone: text, percent: num, duration: num, rating: num,
      created_at: ['is', 'before', 'after', 'on_or_before', 'on_or_after'],
      updated_at: ['is', 'before', 'after', 'on_or_before', 'on_or_after'],
      created_by: ['any_of', 'none_of', 'me', 'empty', 'not_empty'],
      updated_by: ['any_of', 'none_of', 'me', 'empty', 'not_empty'],
    });
  });
});

describe('opNeedsValue', () => {
  it('is false for value-less ops', () => {
    for (const op of ['empty', 'not_empty', 'checked', 'not_checked', 'me'] as const) expect(opNeedsValue(op)).toBe(false);
    for (const op of ['is', 'eq', 'any_of', 'contains'] as const) expect(opNeedsValue(op)).toBe(true);
  });
});

describe('normaliseDigits', () => {
  it('converts Persian and Arabic digits and separators', () => {
    expect(normaliseDigits('۱۲٬۵۰۰')).toBe('12500');
    expect(normaliseDigits('۱۲٫۵')).toBe('12.5');
    expect(normaliseDigits('١٢,٣')).toBe('123');
    expect(normaliseDigits('abc')).toBe('abc');
  });
});

describe('toQuery', () => {
  it('page 1 starts at 0, page 2 at 100', () => {
    const p = emptyPrefs();
    expect(toQuery(p, '', 1)).toMatchObject({ offset: 0, limit: 100, search: '', sort: [], filter: { mode: 'and', conds: [] } });
    expect(toQuery(p, 'x', 2).offset).toBe(100);
    expect(toQuery(p, '', 3, 50)).toMatchObject({ offset: 100, limit: 50 });
  });
  it('carries sort and filter', () => {
    const p = { ...emptyPrefs(), sort: [{ field: 'a', dir: 'desc' as const }] };
    expect(toQuery(p, '', 1).sort).toEqual([{ field: 'a', dir: 'desc' }]);
  });
});

describe('sortable / filterable', () => {
  it('link, lookup and rollup are not sortable', () => {
    for (const t of ['link', 'lookup', 'rollup'] as const) expect(sortable(t)).toBe(false);
    expect(sortable('text')).toBe(true);
  });
  it('lookup and rollup are not filterable, link is', () => {
    expect(filterable('lookup')).toBe(false);
    expect(filterable('rollup')).toBe(false);
    expect(filterable('link')).toBe(true);
    expect(filterable('date')).toBe(true);
  });
  it('formula is neither sortable nor filterable and has no filter ops', () => {
    expect(sortable('formula')).toBe(false);
    expect(filterable('formula')).toBe(false);
    expect(OPS_BY_TYPE.formula).toEqual([]);
  });
});

describe('opsForField', () => {
  const f = (type: ErpField['type'], config: ErpField['config'] = {}): ErpField => ({
    id: 'f', table_id: 't', type, name_fa: 'ف', name_en: 'f', config, position: 0, active: true });
  it('adds all_of right after any_of only for a multiple person field', () => {
    expect(opsForField(f('person', { multiple: true }))).toEqual(['any_of', 'all_of', 'none_of', 'me', 'empty', 'not_empty']);
    expect(opsForField(f('person'))).toEqual(OPS_BY_TYPE.person);
    expect(opsForField(f('text'))).toEqual(OPS_BY_TYPE.text);
  });
});
