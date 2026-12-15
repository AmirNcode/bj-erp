import { describe, expect, it } from 'vitest';
import { cityFieldsOf, placeName, placeOptions } from '@/lib/erp/places';
import { displayCell } from '@/lib/erp/format';
import { parseCellInput } from '@/lib/erp/cellInput';
import { OPS_BY_TYPE } from '@/lib/erp/query';
import { TYPE_GROUPS, TYPE_ICONS, TYPE_KEYWORDS } from '@/lib/erp/fieldTypes';
import { typeTargets, validateFieldForm } from '@/lib/erp/fieldForm';
import { lookupTargets, rollupTargets } from '@/lib/erp/links';
import type { ErpField, Places } from '@/lib/erp/types';

const fld = (o: Partial<ErpField> & { id: string }): ErpField => ({
  table_id: 't', type: 'text', name_fa: o.id, name_en: o.id, config: {}, position: 1, active: true, ...o,
});
const places: Places = {
  provinces: [
    { code: 'THR', name_fa: 'تهران', name_en: 'Tehran' },
    { code: 'ESF', name_fa: 'اصفهان', name_en: 'Isfahan' },
  ],
  cities: [
    { id: 'c2', province_code: 'THR', name_fa: 'ری', name_en: null, active: true },
    { id: 'c1', province_code: 'THR', name_fa: 'اسلامشهر', name_en: 'Eslamshahr', active: false },
    { id: 'c3', province_code: 'ESF', name_fa: 'کاشان', name_en: 'Kashan', active: true },
  ],
};
const prov = fld({ id: 'p', type: 'province' });
const city = fld({ id: 'c', type: 'city', config: { province_field_id: 'p' } });
const ctx = { locale: 'fa' as const, people: {}, currencies: [], places };

describe('placeOptions', () => {
  it('lists provinces in list order, id = code', () => {
    expect(placeOptions(prov, places).map((o) => o.id)).toEqual(['THR', 'ESF']);
    expect(placeOptions(prov, places)[0]).toMatchObject({ color: 'gray', active: true, name_fa: 'تهران' });
  });
  it('lists the cities of one province by Farsi name, hidden ones inactive', () => {
    const o = placeOptions(city, places, 'THR');
    expect(o.map((x) => x.id)).toEqual(['c1', 'c2']);
    expect(o.map((x) => x.active)).toEqual([false, true]);
  });
  it('no province selected = none; undefined = all with the province in the name', () => {
    expect(placeOptions(city, places, null)).toEqual([]);
    const all = placeOptions(city, places);
    expect(all).toHaveLength(3);
    expect(all.find((x) => x.id === 'c3')?.name_en).toBe('Kashan — Isfahan');
    expect(all.find((x) => x.id === 'c3')?.name_fa).toBe('کاشان — اصفهان');
  });
  it('no places = nothing', () => {
    expect(placeOptions(prov, null)).toEqual([]);
  });
});

describe('placeName / displayCell', () => {
  it('names, English falls back to Farsi, unknown is empty', () => {
    expect(placeName('province', 'THR', places, 'en')).toBe('Tehran');
    expect(placeName('city', 'c2', places, 'en')).toBe('ری');
    expect(placeName('city', 'c2', places, 'fa')).toBe('ری');
    expect(placeName('city', 'zz', places, 'fa')).toBe('');
    expect(placeName('city', 'c2', null, 'fa')).toBe('');
  });
  it('displayCell shows the name', () => {
    expect(displayCell(prov, 'ESF', ctx)).toBe('اصفهان');
    expect(displayCell(city, 'c3', { ...ctx, locale: 'en' })).toBe('Kashan');
    expect(displayCell(city, 'c3', { ...ctx, places: null })).toBe('');
  });
  it('displayCell formats an older phone value', () => {
    expect(displayCell(fld({ id: 'ph', type: 'phone' }), '09123456789', ctx)).toBe('0912-345-6789');
  });
});

describe('cell input and filters', () => {
  it('parses the id string, empty = null', () => {
    expect(parseCellInput(prov, 'THR')).toEqual({ value: 'THR' });
    expect(parseCellInput(city, ' c2 ')).toEqual({ value: 'c2' });
    expect(parseCellInput(city, '')).toEqual({ value: null });
    expect(parseCellInput(city, null)).toEqual({ value: null });
  });
  it('filter ops', () => {
    expect(OPS_BY_TYPE.province).toEqual(['any_of', 'none_of', 'empty', 'not_empty']);
    expect(OPS_BY_TYPE.city).toEqual(['any_of', 'none_of', 'empty', 'not_empty']);
  });
});

describe('field types', () => {
  it('sit in the choices group after checkbox, with icon and keywords', () => {
    const g = TYPE_GROUPS.find((x) => x.key === 'choices')!;
    expect(g.types.slice(-4)).toEqual(['checkbox', 'province', 'city', 'names']);
    expect(TYPE_ICONS.province).toBeTruthy();
    expect(TYPE_ICONS.city).toBeTruthy();
    expect(TYPE_KEYWORDS.province).toBe('Province استان');
    expect(TYPE_KEYWORDS.city).toBe('City شهر');
  });
  it('change type targets, lookup and rollup targets', () => {
    expect(typeTargets(prov, false)).toEqual(['text']);
    expect(typeTargets(city, false)).toEqual(['text']);
    const fs = [prov, city];
    expect(lookupTargets(fs).map((f) => f.id)).toEqual(['p', 'c']);
    expect(rollupTargets('count_filled', fs)).toHaveLength(2);
    expect(rollupTargets('sum', fs)).toHaveLength(0);
  });
  it('cityFieldsOf lists active City fields following a Province', () => {
    const other = fld({ id: 'c9', type: 'city', config: { province_field_id: 'p2' } });
    const off = fld({ id: 'c8', type: 'city', config: { province_field_id: 'p' }, active: false });
    expect(cityFieldsOf([prov, city, other, off], 'p').map((f) => f.id)).toEqual(['c']);
  });
});

describe('validateFieldForm: city and defaults', () => {
  const base = { table_id: 't', name_en: 'X' };
  it('a city needs an active Province field', () => {
    expect(validateFieldForm({ ...base, type: 'city', config: { province_field_id: 'p' } } as never, [prov]).config).toBeUndefined();
    expect(validateFieldForm({ ...base, type: 'city', config: {} } as never, [prov]).config).toBe('bad_value');
    expect(validateFieldForm({ ...base, type: 'city', config: { province_field_id: 'p' } } as never, [{ ...prov, active: false }]).config).toBe('bad_value');
    expect(validateFieldForm({ ...base, type: 'city', config: { province_field_id: 'x' } } as never, [prov]).config).toBe('bad_value');
  });
  const opts = [
    { id: 'o1', name_fa: 'الف', name_en: null, color: 'gray' as const, active: true },
    { id: 'o2', name_fa: 'ب', name_en: null, color: 'gray' as const, active: false },
  ];
  it('a default must name an active option; empty values mean none', () => {
    const v = (d: unknown) => validateFieldForm({ ...base, type: 'single_select', config: { options: opts, default: d } } as never, []).config;
    expect(v('o1')).toBeUndefined();
    expect(v('o2')).toBe('bad_option');
    expect(v('zz')).toBe('bad_option');
    expect(v('')).toBeUndefined();
    expect(v(undefined)).toBeUndefined();
    const m = (d: unknown) => validateFieldForm({ ...base, type: 'multi_select', config: { options: opts, default: d } } as never, []).config;
    expect(m(['o1'])).toBeUndefined();
    expect(m(['o1', 'o2'])).toBe('bad_option');
    expect(m([])).toBeUndefined();
    expect(validateFieldForm({ ...base, type: 'checkbox', config: { default: true } } as never, []).config).toBeUndefined();
    expect(validateFieldForm({ ...base, type: 'checkbox', config: { default: false } } as never, []).config).toBeUndefined();
  });
});
