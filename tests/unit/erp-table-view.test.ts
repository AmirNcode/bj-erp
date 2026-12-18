import { describe, expect, it } from 'vitest';
import { cardFields, sumFieldOf, totalParts } from '@/lib/erp/tableView';
import type { ErpCurrency, ErpField } from '@/lib/erp/types';

const f = (id: string, type: ErpField['type'], config: ErpField['config'] = {}) =>
  ({ id, type, config, name_en: id, name_fa: null, active: true, position: 0 }) as unknown as ErpField;
const cur = (id: string, iso: string, decimals = 0) =>
  ({ id, iso_code: iso, symbol: null, decimals, name_fa: iso, name_en: iso }) as unknown as ErpCurrency;

describe('sumFieldOf', () => {
  it('takes the first shown number or money field', () => {
    expect(sumFieldOf([f('a', 'text'), f('b', 'money'), f('c', 'number')])?.id).toBe('b');
    expect(sumFieldOf([f('a', 'text'), f('p', 'percent')])).toBeNull();
  });
});

describe('totalParts', () => {
  it('formats a number with its decimals', () => {
    expect(totalParts(f('n', 'number', { decimals: 1 }), { '': 5.5 }, [], 'en')).toEqual(['5.5']);
  });
  it('splits money per currency in list order, without conversion', () => {
    const cs = [cur('u', 'USD', 2), cur('r', 'IRR')];
    expect(totalParts(f('m', 'money'), { r: 1200, u: 3, '': 7 }, cs, 'en')).toEqual(['USD 3.00', 'IRR 1,200', '7']);
  });
  it('is empty before the sums load', () => {
    expect(totalParts(f('n', 'number'), undefined, [], 'en')).toEqual([]);
  });
});

describe('cardFields', () => {
  it('picks the coloured list as status and another list as kind', () => {
    const kind = f('k', 'single_select', { options: [{ id: '1', name_fa: 'a', name_en: null, color: 'gray' }] } as never);
    const status = f('s', 'single_select', { options: [{ id: '2', name_fa: 'b', name_en: null, color: 'green' }] } as never);
    const c = cardFields([f('p', 'text'), kind, status, f('d', 'date'), f('g', 'text'), f('who', 'person')], 'p');
    expect([c.kind?.id, c.status?.id, c.due?.id, c.sub?.id, c.person?.id]).toEqual(['k', 's', 'd', 'g', 'who']);
  });
});

describe('cardFields due date', () => {
  it('prefers a date named like a deadline', () => {
    const recv = f('recv', 'date'); const due = { ...f('od', 'date'), name_en: 'Offer due' } as ErpField;
    expect(cardFields([f('p', 'text'), recv, due], 'p').due?.id).toBe('od');
  });
});
