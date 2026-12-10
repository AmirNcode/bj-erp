import { describe, expect, it } from 'vitest';
import { parseCellInput } from '@/lib/erp/cellInput';
import type { ErpField, FieldType } from '@/lib/erp/types';

const f = (type: FieldType, decimals?: number): ErpField => ({
  id: 'f', table_id: 't', type, name_fa: 'ف', name_en: 'F', config: { decimals }, position: 0, active: true,
});

describe('parseCellInput', () => {
  it('trims text and empties to null', () => {
    expect(parseCellInput(f('text'), '  a  ')).toEqual({ value: 'a' });
    expect(parseCellInput(f('text'), '  ')).toEqual({ value: null });
    expect(parseCellInput(f('text'), 'x'.repeat(10_001))).toEqual({ error: 'too_long' });
    expect(parseCellInput(f('long_text'), 'x'.repeat(10_001))).toEqual({ value: 'x'.repeat(10_001) });
    expect(parseCellInput(f('long_text'), 'x'.repeat(100_001))).toEqual({ error: 'too_long' });
  });
  it('reads Persian digits and separators in numbers', () => {
    expect(parseCellInput(f('number', 0), '۱٬۲۰۰')).toEqual({ value: 1200 });
    expect(parseCellInput(f('number', 2), '1.236')).toEqual({ value: 1.24 });
    expect(parseCellInput(f('number', 0), 'abc')).toEqual({ error: 'bad_value' });
    expect(parseCellInput(f('number', 0), '1000000000000000')).toEqual({ error: 'bad_value' });
    expect(parseCellInput(f('money'), '12.34567')).toEqual({ value: 12.3457 });
  });
  it('validates dates', () => {
    expect(parseCellInput(f('date'), '2026-12-01')).toEqual({ value: '2026-12-01' });
    expect(parseCellInput(f('date'), '2026-02-30')).toEqual({ error: 'bad_value' });
    expect(parseCellInput(f('date'), 'x')).toEqual({ error: 'bad_value' });
  });
  it('handles checkbox, lists, currency and auto-number', () => {
    expect(parseCellInput(f('checkbox'), false)).toEqual({ value: null });
    expect(parseCellInput(f('checkbox'), true)).toEqual({ value: true });
    expect(parseCellInput(f('multi_select'), ['a', 'a'])).toEqual({ value: ['a'] });
    expect(parseCellInput(f('multi_select'), [])).toEqual({ value: null });
    expect(parseCellInput(f('currency'), { c: 'x', r: null })).toEqual({ value: { c: 'x', r: null } });
    expect(parseCellInput(f('currency'), { c: 'x', r: 0 })).toEqual({ error: 'bad_value' });
    expect(parseCellInput(f('auto_number'), '1')).toEqual({ error: 'bad_value' });
    expect(parseCellInput(f('number'), true)).toEqual({ error: 'bad_value' });
  });
});

describe('parseCellInput person', () => {
  const person = (multiple?: boolean): ErpField => ({ ...f('person'), config: { multiple } });
  it('single keeps today rule and refuses 2+ ids', () => {
    expect(parseCellInput(person(false), 'a')).toEqual({ value: 'a' });
    expect(parseCellInput(person(false), ['a'])).toEqual({ value: 'a' });
    expect(parseCellInput(person(false), ['a', 'b'])).toEqual({ error: 'person_single' });
  });
  it('multiple wraps, de-duplicates and caps at 50', () => {
    expect(parseCellInput(person(true), 'a')).toEqual({ value: ['a'] });
    expect(parseCellInput(person(true), ['b', 'a', 'b'])).toEqual({ value: ['b', 'a'] });
    expect(parseCellInput(person(true), [])).toEqual({ value: null });
    expect(parseCellInput(person(true), null)).toEqual({ value: null });
    const many = Array.from({ length: 51 }, (_, i) => `p${i}`);
    expect(parseCellInput(person(true), many)).toEqual({ error: 'too_many_people' });
    expect(parseCellInput(person(true), many.slice(0, 50))).toEqual({ value: many.slice(0, 50) });
  });
});
