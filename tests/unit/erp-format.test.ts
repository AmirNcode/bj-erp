import { describe, expect, it } from 'vitest';
import {
  displayCell, erpLabel, fieldName, formatErpMoment, formatJalali, formatMoney, formatNumber, formatRial, optionDotClass,
} from '@/lib/erp/format';
import type { ErpCurrency, ErpField, Person } from '@/lib/erp/types';

const usd: ErpCurrency = {
  id: 'c1', iso_code: 'USD', name_fa: 'دلار', name_en: 'Dollar', symbol: '$', decimals: 2, general_rate: '600000',
  rate_updated_at: null, rate_updated_by_name: null, active: true, position: 0, used: true,
  rate_source: 'manual', rate_base_id: null, rate_percent: null, rate_waiting: false,
};
const field = (over: Partial<ErpField>): ErpField => ({
  id: 'f', table_id: 't', type: 'text', name_fa: 'نام', name_en: 'Name', config: {}, position: 0, active: true, ...over,
});
const people: Record<string, Person> = { p1: { id: 'p1', full_name: 'Ali Rezaei', active: true } };
const ctx = (extra = {}) => ({ locale: 'en' as const, people, currencies: [usd], places: null, ...extra });

describe('fieldName', () => {
  it('falls back to Farsi', () => {
    expect(fieldName({ name_fa: 'الف', name_en: 'A' }, 'en')).toBe('A');
    expect(fieldName({ name_fa: 'الف', name_en: null }, 'en')).toBe('الف');
    expect(fieldName({ name_fa: 'الف', name_en: 'A' }, 'fa')).toBe('الف');
  });
});

describe('numbers', () => {
  it('formatNumber pins fraction digits', () => {
    expect(formatNumber(1234.5, 2, 'en')).toBe('1,234.50');
    expect(formatNumber(1234, 0, 'en')).toBe('1,234');
    expect(formatNumber(12, 1, 'fa')).toBe('۱۲٫۰');
  });
  it('formatMoney uses entry decimals and symbol', () => {
    expect(formatMoney(1234.5, usd, 0, 'en')).toBe('$ 1,234.50');
  });
  it('formatMoney with no entry uses field decimals and no symbol', () => {
    expect(formatMoney(1234.5, null, 1, 'en')).toBe('1,234.5');
  });
  it('formatMoney uses the ISO code when there is no symbol', () => {
    expect(formatMoney(5, { ...usd, symbol: null, decimals: 0 }, 2, 'en')).toBe('USD 5');
  });
  it('formatMoney in fa uses Persian digits', () => {
    expect(formatMoney(12, null, 0, 'fa')).toBe('۱۲');
  });
  it('formatRial groups an integer string', () => {
    expect(formatRial('1234567', 'en')).toBe('1,234,567');
    expect(formatRial('1234567890123456789', 'en')).toBe('1,234,567,890,123,456,789');
    expect(formatRial('1234567', 'fa')).toBe('۱٬۲۳۴٬۵۶۷');
  });
});

describe('formatJalali', () => {
  it('prints the Persian calendar', () => {
    expect(formatJalali('2025-12-01', 'fa')).toBe('۱۴۰۴/۰۹/۱۰');
    expect(formatJalali('2025-12-01', 'en')).toBe('1404/09/10');
  });
});

describe('optionDotClass', () => {
  it('maps colours', () => {
    expect(optionDotClass('gray')).toBe('bg-slate-500');
    expect(optionDotClass('purple')).toBe('bg-purple-600');
  });
});

describe('displayCell', () => {
  const opts = [
    { id: 'o1', name_fa: 'باز', name_en: 'Open', color: 'blue' as const, active: true },
    { id: 'o2', name_fa: 'قدیمی', name_en: null, color: 'gray' as const, active: false },
  ];
  it('empty for undefined', () => expect(displayCell(field({}), undefined, ctx())).toBe(''));
  it('text', () => expect(displayCell(field({}), 'hi', ctx())).toBe('hi'));
  it('number', () => expect(displayCell(field({ type: 'number', config: { decimals: 1 } }), 3, ctx())).toBe('3.0'));
  it('date', () => expect(displayCell(field({ type: 'date' }), '2025-12-01', ctx())).toBe('1404/09/10'));
  it('single list shows retired option', () => {
    expect(displayCell(field({ type: 'single_select', config: { options: opts } }), 'o2', ctx())).toBe('قدیمی');
    expect(displayCell(field({ type: 'single_select', config: { options: opts } }), 'o1', ctx())).toBe('Open');
  });
  it('multi list joins and skips unknown ids', () => {
    const f = field({ type: 'multi_select', config: { options: opts } });
    expect(displayCell(f, ['o1', 'o2', 'zz'], ctx())).toBe('Open, قدیمی');
    expect(displayCell(f, ['o1', 'o2'], ctx({ locale: 'fa' }))).toBe('باز، قدیمی');
  });
  it('checkbox', () => expect(displayCell(field({ type: 'checkbox' }), true, ctx())).toBe('✓'));
  it('person, missing id is empty', () => {
    expect(displayCell(field({ type: 'person' }), 'p1', ctx())).toBe('Ali Rezaei');
    expect(displayCell(field({ type: 'person' }), 'nope', ctx())).toBe('');
  });
  it('currency cell shows the entry name, unknown is empty', () => {
    expect(displayCell(field({ type: 'currency' }), { c: 'c1', r: null }, ctx())).toBe('Dollar');
    expect(displayCell(field({ type: 'currency' }), { c: 'zz', r: null }, ctx())).toBe('');
  });
  it('money reads its currency from ctx.cells', () => {
    const f = field({ type: 'money', config: { currency_field_id: 'cf', decimals: 0 } });
    expect(displayCell(f, 10, ctx({ cells: { cf: { c: 'c1', r: null } } }))).toBe('$ 10.00');
    expect(displayCell(f, 10, ctx())).toBe('10');
  });
  it('auto number', () => expect(displayCell(field({ type: 'auto_number' }), 1200, ctx())).toBe('1,200'));
});

describe('displayCell person array', () => {
  const two: Record<string, Person> = { ...people, p2: { id: 'p2', full_name: 'Sara', active: true } };
  it('joins known names per locale', () => {
    const v = ['p1', 'nope', 'p2'];
    expect(displayCell(field({ type: 'person' }), v, { locale: 'en', people: two, currencies: [], places: null })).toBe('Ali Rezaei, Sara');
    expect(displayCell(field({ type: 'person' }), v, { locale: 'fa', people: two, currencies: [], places: null })).toBe('Ali Rezaei، Sara');
  });
});

describe('erpLabel', () => {
  it('shows the English name in en', () => expect(erpLabel({ name_fa: 'نام', name_en: 'Name' }, 'en')).toBe('Name'));
  it('shows the Farsi name in fa', () => expect(erpLabel({ name_fa: 'نام', name_en: 'Name' }, 'fa')).toBe('نام'));
  it('falls back to English in fa without a Farsi name', () => {
    expect(erpLabel({ name_fa: null, name_en: 'Name' }, 'fa')).toBe('Name');
    expect(erpLabel({ name_fa: '', name_en: 'Name' }, 'fa')).toBe('Name');
  });
  it('en never reads the Farsi name', () => expect(erpLabel({ name_fa: null, name_en: 'Name' }, 'en')).toBe('Name'));
});

describe('formatErpMoment', () => {
  it('names the month, in Tehran time', () => {
    expect(formatErpMoment('2026-12-31T17:30:00Z', 'en')).toBe('10 Dey 1405, 21:00');
    expect(formatErpMoment('2026-12-31T17:30:00Z', 'fa')).toBe('۱۰ دی ۱۴۰۵، ۲۱:۰۰');
    expect(formatErpMoment('2026-12-31T20:31:00Z', 'en')).toBe('11 Dey 1405, 00:01');
    expect(formatErpMoment('x', 'en')).toBe('x');
  });
});
