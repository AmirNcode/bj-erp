import { describe, expect, it } from 'vitest';
import {
  applyPick, deleteWarningLines, formulaDisplay, isComputed, linkIdsFromValue, linkRefLabel, linkSaveValue, lookupDisplay,
  lookupTargets, rollupDisplay, rollupTargets,
} from '@/lib/erp/links';
import { formatJalali, formatNumber, formatRial } from '@/lib/erp/format';
import type { ErpCurrency, ErpField, RowLinkGroup, RowLinks } from '@/lib/erp/types';

const f = (id: string, type: ErpField['type'], over: Partial<ErpField> = {}): ErpField => ({
  id, table_id: 't', type, name_fa: id, name_en: id, config: {}, position: 0, active: true, ...over,
});
const eur: ErpCurrency = {
  id: 'eur', iso_code: 'EUR', name_fa: 'یورو', name_en: 'Euro', symbol: '€', decimals: 2, general_rate: null,
  rate_updated_at: null, rate_updated_by_name: null, active: true, position: 1,
} as ErpCurrency;
const usd = { ...eur, id: 'usd', iso_code: 'USD', symbol: '$' } as ErpCurrency;
const ctx = { locale: 'en' as const, people: { p1: { id: 'p1', full_name: 'Ali', active: true } }, currencies: [eur, usd], places: null };

describe('linkRefLabel', () => {
  it('text primary', () => expect(linkRefLabel({ id: 'r', p: 'Acme' }, f('n', 'text'), ctx)).toBe('Acme'));
  it('auto-number primary', () =>
    expect(linkRefLabel({ id: 'r', p: null, auto_no: 12 }, f('n', 'auto_number'), ctx)).toBe('12'));
  it('empty', () => expect(linkRefLabel({ id: 'r', p: null }, f('n', 'text'), ctx)).toBe('—'));
});

describe('lookupDisplay', () => {
  it('single list', () => {
    const t = f('s', 'single_select', { config: { options: [{ id: 'o', name_fa: 'الف', name_en: 'A', color: 'gray', active: true }] } });
    expect(lookupDisplay([{ row: '1', v: 'o' }, { row: '2', v: 'o' }], t, ctx)).toBe('A, A');
  });
  it('person', () => expect(lookupDisplay([{ row: '1', v: 'p1' }], f('p', 'person'), ctx)).toBe('Ali'));
  it('money shows the symbol of c', () => {
    const t = f('m', 'money', { config: { currency_field_id: 'cur', decimals: 2 } });
    expect(lookupDisplay([{ row: '1', v: 5, c: 'eur' }], t, ctx)).toBe('€ 5.00');
  });
  it('skips empty results, fa separator', () => {
    const t = f('x', 'text');
    expect(lookupDisplay([{ row: '1', v: '' }, { row: '2', v: 'a' }, { row: '3', v: 'b' }], t, { ...ctx, locale: 'fa' })).toBe('a، b');
  });
});

describe('rollupDisplay', () => {
  it('undefined is empty', () => expect(rollupDisplay(f('r', 'rollup'), undefined, undefined, ctx)).toEqual({ main: '' }));
  it('number with decimals', () =>
    expect(rollupDisplay(f('r', 'rollup', { config: { decimals: 2 } }), 3.5, undefined, ctx)).toEqual({ main: '3.50' }));
  it('date', () => {
    const r = rollupDisplay(f('r', 'rollup'), '2026-03-21', undefined, ctx);
    expect(r.main).toBe('1405/01/01');
  });
  it('money with two currencies and missing', () => {
    const r = rollupDisplay(
      f('r', 'rollup'),
      { subtotals: [{ c: 'eur', amount: 10 }, { c: 'usd', amount: 3 }], rial: null, missing_rate: true },
      f('m', 'money', { config: { decimals: 2 } }), ctx,
    );
    expect(r).toEqual({ main: '€ 10.00 · $ 3.00', missing: true });
  });
  it('money with c null shows the unknown label and the rial total', () => {
    const r = rollupDisplay(
      f('r', 'rollup'),
      { subtotals: [{ c: null, amount: 7 }], rial: '1000000', missing_rate: false },
      f('m', 'money', { config: { decimals: 2 } }), { ...ctx, unknownCurrency: '?' },
    );
    expect(r).toEqual({ main: '7.00 ?', rial: '1,000,000', missing: false });
  });
});

describe('targets', () => {
  const fs = [
    f('a', 'text'), f('b', 'number'), f('c', 'money'), f('d', 'date'), f('e', 'auto_number'),
    f('g', 'link'), f('h', 'lookup'), f('i', 'rollup'), f('j', 'number', { active: false }), f('k', 'currency'),
  ];
  const ids = (x: ErpField[]) => x.map((y) => y.id);
  it('isComputed', () => {
    expect(isComputed('link') && isComputed('lookup') && isComputed('rollup')).toBe(true);
    expect(isComputed('text')).toBe(false);
  });
  it('lookupTargets are active (a) types', () => expect(ids(lookupTargets(fs))).toEqual(['a', 'b', 'c', 'd', 'e', 'k']));
  it('count none', () => expect(rollupTargets('count', fs)).toEqual([]));
  it('count_filled every (a) type', () => expect(ids(rollupTargets('count_filled', fs))).toEqual(['a', 'b', 'c', 'd', 'e', 'k']));
  it('sum', () => expect(ids(rollupTargets('sum', fs))).toEqual(['b', 'c']));
  it('avg', () => expect(ids(rollupTargets('avg', fs))).toEqual(['b']));
  it('min / max', () => {
    expect(ids(rollupTargets('min', fs))).toEqual(['b', 'd', 'e']);
    expect(ids(rollupTargets('max', fs))).toEqual(['b', 'd', 'e']);
  });
});

describe('link values', () => {
  it('linkIdsFromValue', () => {
    expect(linkIdsFromValue(undefined)).toEqual([]);
    expect(linkIdsFromValue({ rows: [{ id: 'a', p: null }, { id: 'b', p: null }], total: 2 })).toEqual(['a', 'b']);
  });
  it('applyPick single', () => {
    expect(applyPick(['a'], 'b', false)).toEqual(['b']);
    expect(applyPick(['a'], 'a', false)).toEqual([]);
    expect(applyPick([], 'a', false)).toEqual(['a']);
  });
  it('applyPick multi', () => {
    expect(applyPick(['a'], 'b', true)).toEqual(['a', 'b']);
    expect(applyPick(['a', 'b'], 'a', true)).toEqual(['b']);
  });
  it('linkSaveValue owner sends the list, reverse a delta', () => {
    const own = f('l', 'link', { config: { owner: true } });
    const rev = f('l', 'link', { config: { owner: false } });
    expect(linkSaveValue(own, ['a', 'b'], ['b', 'c'])).toEqual(['b', 'c']);
    expect(linkSaveValue(rev, ['a', 'b'], ['b', 'c'])).toEqual({ added: ['c'], removed: ['a'] });
  });
});

describe('deleteWarningLines', () => {
  const group = (field_id: string, total: number, n: number): RowLinkGroup => ({
    field_id, field_name_fa: field_id, field_name_en: field_id, table_id: 't', table_name_fa: 't', table_name_en: 't',
    primary: f('n', 'text'), total, rows: Array.from({ length: n }, (_, i) => ({ id: `${field_id}${i}`, p: `${field_id}${i}` })), via: [],
  });
  it('stops at 20 names, cut 10, more per group', () => {
    // 3 rows x groups: r1 [10 of 12], r2 [10 of 10, 5 of 5], r3 [3 of 3]  => total 30, shown 20 after r2 g1
    const links: RowLinks = {
      r1: [group('a', 12, 10)],
      r2: [group('b', 10, 10), group('c', 5, 5)],
      r3: [group('d', 3, 3)],
    };
    const out = deleteWarningLines(links, ['r1', 'r2', 'r3'], ctx);
    expect(out.lines.map((l) => [l.rowId, l.names.length, l.more])).toEqual([['r1', 10, 2], ['r2', 10, 0]]);
    expect(out.cut).toBe(30 - 20);
  });
  it('shows everything when it fits', () => {
    const out = deleteWarningLines({ r1: [group('a', 2, 2)] }, ['r1'], ctx);
    expect(out.cut).toBe(0);
    expect(out.lines[0].names).toEqual(['a0', 'a1']);
  });
});

describe('formulas', () => {
  const fm = (id: string, kind: string, extra = {}) => f(id, 'formula', { config: { kind, decimals: 2, ...extra } as ErpField['config'] });
  it('isComputed', () => expect(isComputed('formula')).toBe(true));
  it('money shows symbol, 2 decimals and the rial line', () => {
    const out = formulaDisplay(fm('m', 'money', { currency_field_id: 'cur' }), { v: 100.01, c: 'eur', rial: '60006000' }, ctx);
    expect(out.main).toBe('€ 100.01');
    expect(out.rial).toBe(formatRial('60006000', 'en'));
  });
  it('number', () => {
    expect(formulaDisplay(fm('n', 'number', { decimals: 0 }), -3, { ...ctx, locale: 'fa' }).main).toBe(formatNumber(-3, 0, 'fa'));
  });
  it('date', () => expect(formulaDisplay(fm('d', 'date'), '2026-12-08', ctx).main).toBe(formatJalali('2026-12-08', 'en')));
  it('empty', () => expect(formulaDisplay(fm('n', 'number'), undefined, ctx)).toEqual({ main: '' }));
  it('lookupTargets / rollupTargets', () => {
    const all = [fm('n', 'number'), fm('m', 'money', { currency_field_id: 'c' }), fm('d', 'date')];
    expect(lookupTargets(all).map((x) => x.id)).toEqual(['n', 'm', 'd']);
    expect(rollupTargets('sum', all).map((x) => x.id)).toEqual(['n', 'm']);
    expect(rollupTargets('min', all).map((x) => x.id)).toEqual(['n', 'd']);
    expect(rollupTargets('avg', all).map((x) => x.id)).toEqual(['n']);
    expect(rollupTargets('count_filled', all).length).toBe(3);
  });
  it('lookup of a money formula carries the currency', () => {
    expect(lookupDisplay([{ row: '1', v: 5, c: 'eur' }], fm('m', 'money', { currency_field_id: 'c' }), ctx)).toBe('€ 5.00');
  });
});
