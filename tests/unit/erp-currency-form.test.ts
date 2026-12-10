import { describe, expect, it } from 'vitest';
import { toCurrencyInput, validateCurrencyForm, type CurrencyForm } from '@/lib/erp/currencyForm';

const ok: CurrencyForm = { iso_code: 'EUR', name_fa: 'یورو', name_en: '', symbol: '', decimals: '2', general_rate: '' };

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
