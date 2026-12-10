import { describe, expect, it } from 'vitest';
import { erpErrorText, erpNameKey, typeTargets, validateFieldForm } from '@/lib/erp/fieldForm';
import type { ErpField, FieldInput, ListOption } from '@/lib/erp/types';

const field = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});
const fields: ErpField[] = [
  field({ id: 'a', name_fa: 'نام', name_en: 'Name' }),
  field({ id: 'cur', type: 'currency', name_fa: 'ارز', name_en: 'Currency' }),
  field({ id: 'old', name_fa: 'قدیمی', name_en: 'Old', active: false }),
  field({ id: 'oldcur', type: 'currency', name_fa: 'ارز قدیمی', active: false }),
];
const base: FieldInput = { table_id: 't', type: 'text', name_fa: 'شهر', name_en: 'City' };
const opt = (id: string, name_fa: string): ListOption => ({ id, name_fa, name_en: null, color: 'gray', active: true });

describe('erpNameKey', () => {
  it.each([
    ['  Valve  Box ', 'valve box'], ['شير', 'شیر'], ['كالا', 'کالا'], ['می‌خواهم', 'میخواهم'], ['EUR', 'eur'],
  ])('%s', (a, b) => expect(erpNameKey(a)).toBe(b));
});

describe('validateFieldForm', () => {
  it('accepts a complete form', () => expect(validateFieldForm(base, fields)).toEqual({}));
  it('requires an English name', () => expect(validateFieldForm({ ...base, name_en: ' ' }, fields).name_en).toBe('name_required'));
  it('does not require a Farsi name', () => expect(validateFieldForm({ ...base, name_fa: ' ', name_en: 'Fresh' }, fields)).toEqual({}));
  it('a missing Farsi name never clashes with another missing Farsi name', () =>
    expect(validateFieldForm({ ...base, name_fa: null, name_en: 'Fresh' }, [...fields, { ...fields[0], id: 'nofa', name_fa: null, name_en: 'Other' }])).toEqual({}));
  it('limits names to 80 characters', () => {
    expect(validateFieldForm({ ...base, name_fa: 'x'.repeat(81) }, fields).name_fa).toBe('too_long');
    expect(validateFieldForm({ ...base, name_en: 'x'.repeat(81) }, fields).name_en).toBe('too_long');
  });
  it('rejects a clash with an active field English name', () =>
    expect(validateFieldForm({ ...base, name_fa: 'name' }, fields).name_fa).toBe('name_taken'));
  it('rejects an English name equal to another Farsi name', () =>
    expect(validateFieldForm({ ...base, name_en: 'نام' }, fields).name_en).toBe('name_taken'));
  it('allows a clash with a retired field', () => expect(validateFieldForm({ ...base, name_fa: 'قدیمی' }, fields)).toEqual({}));
  it('ignores the field being edited', () =>
    expect(validateFieldForm({ ...base, id: 'a', name_fa: 'نام', name_en: 'Name' }, fields)).toEqual({}));
  it('money needs an active currency field', () => {
    expect(validateFieldForm({ ...base, type: 'money', config: { decimals: 2 } }, fields).config).toBe('bad_value');
    expect(validateFieldForm({ ...base, type: 'money', config: { currency_field_id: 'oldcur' } }, fields).config).toBe('bad_value');
    expect(validateFieldForm({ ...base, type: 'money', config: { currency_field_id: 'cur' } }, fields)).toEqual({});
  });
  it('rejects duplicate option names (folded) and empty ones', () => {
    const t = { ...base, type: 'single_select' as const };
    expect(validateFieldForm({ ...t, config: { options: [opt('1', 'كالا'), opt('2', 'کالا')] } }, fields).config).toBe('bad_option');
    expect(validateFieldForm({ ...t, config: { options: [opt('1', ' ')] } }, fields).config).toBe('bad_option');
    expect(validateFieldForm({ ...t, config: { options: [opt('1', 'a'), opt('2', 'b')] } }, fields)).toEqual({});
  });
  it('limits options to 500', () => {
    const options = Array.from({ length: 501 }, (_, i) => opt(String(i), `o${i}`));
    expect(validateFieldForm({ ...base, type: 'multi_select', config: { options } }, fields).config).toBe('too_many_options');
  });
});

describe('typeTargets', () => {
  const f = (type: ErpField['type']) => field({ id: 'x', type });
  it('has none for currency and auto-number', () => {
    expect(typeTargets(f('currency'), false)).toEqual([]);
    expect(typeTargets(f('auto_number'), false)).toEqual([]);
  });
  it('lists the Task 4 targets', () => {
    expect(typeTargets(f('text'), false)).toEqual(['long_text', 'number', 'date', 'single_select', 'email', 'url', 'phone']);
    expect(typeTargets(f('money'), false)).toEqual(['text', 'number']);
  });
  it('limits the primary field to text, number, date', () =>
    expect(typeTargets(f('text'), true)).toEqual(['number', 'date']));
});

describe('validateFieldForm link / lookup / rollup', () => {
  const v = (input: Partial<FieldInput>) => validateFieldForm({ ...base, ...input }, fields);
  it('link needs a target table', () => {
    expect(v({ type: 'link', config: {} }).config).toBe('link_target');
    expect(v({ type: 'link', config: { target_table_id: 'T2' } }).config).toBeUndefined();
  });
  it('an edited link sends no target and passes (switching "several rows" off)', () =>
    expect(v({ id: 'L1', type: 'link', config: { multiple: false } }).config).toBeUndefined());
  it('lookup needs link and target field', () => {
    expect(v({ type: 'lookup', config: { link_field_id: 'x' } }).config).toBe('bad_value');
    expect(v({ type: 'lookup', config: { target_field_id: 'x' } }).config).toBe('bad_value');
    expect(v({ type: 'lookup', config: { link_field_id: 'x', target_field_id: 'y' } }).config).toBeUndefined();
  });
  it('rollup rules', () => {
    expect(v({ type: 'rollup', config: { fn: 'count' } }).config).toBe('bad_value');
    expect(v({ type: 'rollup', config: { link_field_id: 'x' } }).config).toBe('bad_value');
    expect(v({ type: 'rollup', config: { link_field_id: 'x', fn: 'sum' } }).config).toBe('bad_value');
    expect(v({ type: 'rollup', config: { link_field_id: 'x', fn: 'count' } }).config).toBeUndefined();
    expect(v({ type: 'rollup', config: { link_field_id: 'x', fn: 'sum', target_field_id: 'y', decimals: 5 } }).config).toBe('bad_value');
    expect(v({ type: 'rollup', config: { link_field_id: 'x', fn: 'sum', target_field_id: 'y', decimals: 2 } }).config).toBeUndefined();
  });
});

describe('formula fields', () => {
  const t = (k: string, v?: Record<string, string | number>) => `${k} ${JSON.stringify(v ?? {})}`;
  const f: FieldInput = { table_id: 't', type: 'formula', name_fa: 'جمع', name_en: 'Sum' };
  it('needs an ast', () => {
    expect(validateFieldForm(f, fields).config).toBe('bad_formula');
    expect(validateFieldForm({ ...f, config: { decimals: 0 } }, fields).config).toBe('bad_formula');
  });
  it('accepts an ast', () =>
    expect(validateFieldForm({ ...f, config: { ast: { n: '1' } } }, fields).config).toBeUndefined());
  it('writes a sentence for a known server code', () => {
    const e = { code: 'invalid', reason: 'bad_formula', names: ['unknown_function', 'FOO'] };
    expect(erpErrorText(t, e, fields, 'en')).toBe('formulas.err_unknown_function {"name":"FOO"}');
    expect(erpErrorText(t, { ...e, names: ['bad_kind', '*', 'date', 'number'] }, fields, 'en'))
      .toContain('formulas.err_bad_kind_op');
  });
  it('falls back to errors.bad_formula for an unknown code', () =>
    expect(erpErrorText(t, { code: 'invalid', reason: 'bad_formula', names: ['weird'] }, fields, 'en'))
      .toContain('errors.bad_formula'));
});
