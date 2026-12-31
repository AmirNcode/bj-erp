import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, expect, it } from 'vitest';
import { parsePercent, percentPreview, toCurrencyInput, validateCurrencyForm, type CurrencyForm } from '@/lib/erp/currencyForm';

const ok: CurrencyForm = { iso_code: 'EUR', name_fa: 'یورو', name_en: '', symbol: '', decimals: '2', general_rate: '',
  rate_source: 'manual', rate_base_id: '', rate_percent: '' };

describe('validateCurrencyForm', () => {
  it('accepts a complete form', () => expect(validateCurrencyForm(ok)).toEqual({}));
  it('rejects a lower-case ISO code', () => expect(validateCurrencyForm({ ...ok, iso_code: 'eur' }).iso_code).toBe('bad_value'));
  it('rejects decimals above 4', () => expect(validateCurrencyForm({ ...ok, decimals: '5' }).decimals).toBe('bad_value'));
  it('rejects fractional decimals', () => expect(validateCurrencyForm({ ...ok, decimals: '1.5' }).decimals).toBe('bad_value'));
  it('accepts Persian digits in decimals', () => expect(validateCurrencyForm({ ...ok, decimals: '۲' })).toEqual({}));
  it('rejects a zero rate', () => expect(validateCurrencyForm({ ...ok, general_rate: '0' }).general_rate).toBe('bad_value'));
  it('rejects a non-number rate', () => expect(validateCurrencyForm({ ...ok, general_rate: 'abc' }).general_rate).toBe('bad_value'));
  it('accepts a grouped Persian rate', () => expect(validateCurrencyForm({ ...ok, general_rate: '۱٬۰۵۰٬۰۰۰' })).toEqual({}));
  it('requires a Farsi name', () => expect(validateCurrencyForm({ ...ok, name_fa: '  ' }).name_fa).toBe('name_required'));
  it('limits the Farsi name to 80 characters', () => expect(validateCurrencyForm({ ...ok, name_fa: 'x'.repeat(81) }).name_fa).toBe('too_long'));
});

describe('toCurrencyInput', () => {
  it('normalises digits and empties', () => {
    const r = toCurrencyInput({ ...ok, decimals: '۲', general_rate: '۱٬۰۵۰٬۰۰۰' }, 'abc');
    expect(r).toMatchObject({ id: 'abc', iso_code: 'EUR', decimals: 2, general_rate: '1050000', name_en: null, symbol: null });
  });
  it('sends no rate when empty and no id for a new entry', () => {
    const r = toCurrencyInput(ok);
    expect(r.general_rate).toBeNull();
    expect('id' in r).toBe(false);
  });
});

describe('parsePercent', () => {
  it.each([
    ['-30', '-30'], ['+۲۵٪', '25'], ['12,5 %', '12.5'], ['۱۲٫۵', '12.5'], ['−30 %', '-30'],
    ['0', '0'], ['1000', '1000'], ['-99.9999', '-99.9999'], ['007.50', '7.5'],
  ])('reads %s', (input, out) => expect(parsePercent(input)).toBe(out));
  it.each(['-100', '1000.1', '1.23456', '', 'abc', '%', '1-2', '--3'])('refuses "%s"', (s) => expect(parsePercent(s)).toBeNull());
});

describe('percentPreview', () => {
  it.each([
    ['1000000', '-30', '700000'], ['3', '25', '3.75'], ['80', '25', '100'], ['100', '0.5', '101'],
    ['1', '0.005', '1.0001'], ['1234567', '12.5', '1388888'], ['1000000.5000', '0', '1000001'],
    ['99.99999', '0', '100'], ['999999999999999', '-50', '500000000000000'],
  ])('%s at %s gives %s', (base, pct, out) => expect(percentPreview(base, pct)).toBe(out));
  it('gives what the database gives, on every case of tests/sql/erp-rates.sql', () => {
    const sql = readFileSync(join(process.cwd(), 'tests/sql/erp-rates.sql'), 'utf8');
    const list = /private\.erp_rate_from\(b,p\).*\n(.*)\) t\(b,p,w\);/.exec(sql)?.[1] ?? '';
    const cases = [...list.matchAll(/\((null|[\d.]+),(-?[\d.]+),(?:null|'([\d.]+)')\)/g)];
    expect(cases.length).toBeGreaterThanOrEqual(9);
    expect(cases).toHaveLength(list.split('),(').length);
    for (const [, b, p, w] of cases) expect([b, p, percentPreview(b === 'null' ? null : b, p)]).toEqual([b, p, w ?? null]);
  });
  it('gives nothing without a base rate or a usable percent', () => {
    expect(percentPreview(null, '5')).toBeNull();
    expect(percentPreview('100', '-100')).toBeNull();
  });
});

describe('rate source', () => {
  it('manual sends the rate and clears base and percent', () => {
    expect(toCurrencyInput({ ...ok, general_rate: '5', rate_base_id: 'b', rate_percent: '3' }))
      .toMatchObject({ rate_source: 'manual', general_rate: '5', rate_base_id: null, rate_percent: null });
  });
  it('market sends neither a rate nor a base', () => {
    const r = toCurrencyInput({ ...ok, iso_code: 'USD', rate_source: 'market', general_rate: '5', rate_base_id: 'b' });
    expect(r.rate_source).toBe('market');
    expect('general_rate' in r).toBe(false);
    expect('rate_base_id' in r).toBe(false);
  });
  it('percent sends base and percent only', () => {
    const r = toCurrencyInput({ ...ok, rate_source: 'percent', rate_base_id: 'b', rate_percent: '−۳۰٪', general_rate: '5' });
    expect(r).toMatchObject({ rate_source: 'percent', rate_base_id: 'b', rate_percent: '-30' });
    expect('general_rate' in r).toBe(false);
  });
  it('marks a percent row without a base or with a bad percent', () => {
    expect(validateCurrencyForm({ ...ok, rate_source: 'percent', rate_percent: '5' })).toEqual({ rate_base_id: 'rate_base' });
    expect(validateCurrencyForm({ ...ok, rate_source: 'percent', rate_base_id: 'b', rate_percent: '-100' }))
      .toEqual({ rate_percent: 'bad_value' });
  });
  it('ignores a leftover typed rate when the source is not manual', () => {
    expect(validateCurrencyForm({ ...ok, iso_code: 'USD', rate_source: 'market', general_rate: 'abc' })).toEqual({});
  });
});
