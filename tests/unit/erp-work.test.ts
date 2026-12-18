import { createTranslator } from 'next-intl';
import { describe, expect, it } from 'vitest';
import { validateWork, workSummary } from '@/lib/erp/work';
import type { ErpField, FieldType, TableWork } from '@/lib/erp/types';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';

const tr = (locale: 'en' | 'fa') =>
  createTranslator({ locale, messages: locale === 'en' ? en : fa, namespace: 'erp' }) as unknown as (k: string, v?: Record<string, string | number>) => string;
const totals = (n: number, d: number, o: number) => ({ new: n, due_soon: d, overdue: o, all: n + d + o });

describe('workSummary', () => {
  it('lists the non-zero parts (en)', () => {
    expect(workSummary(tr('en'), totals(3, 1, 1), 'en')).toBe('3 new items · 1 due soon · 1 overdue');
    expect(workSummary(tr('en'), totals(1, 0, 0), 'en')).toBe('1 new item');
    expect(workSummary(tr('en'), totals(0, 2, 0), 'en')).toBe('2 due soon');
    expect(workSummary(tr('en'), totals(0, 0, 4), 'en')).toBe('4 overdue');
  });
  it('all zero reads "No new items", even with unfinished work assigned', () => {
    expect(workSummary(tr('en'), { new: 0, due_soon: 0, overdue: 0, all: 7 }, 'en')).toBe('No new items');
  });
  it('farsi uses Persian digits', () => {
    const s = workSummary(tr('fa'), totals(3, 1, 1), 'fa');
    expect(s).toContain('۳');
    expect(s).toContain('۱');
    expect(workSummary(tr('fa'), totals(0, 0, 0), 'fa')).toBe(fa.erp.work.nothingNew);
  });
});

describe('validateWork', () => {
  const f = (id: string, type: FieldType, over: Partial<ErpField> = {}): ErpField => ({
    id, table_id: 't', type, name_fa: null, name_en: id, config: {}, position: 0, active: true, ...over,
  });
  const opts = [{ id: 'a', name_fa: 'a', name_en: 'a', color: 'gray' as const, active: true }, { id: 'b', name_fa: 'b', name_en: 'b', color: 'gray' as const, active: false }];
  const fields = [f('st', 'single_select', { config: { options: opts } }), f('d1', 'date'), f('d2', 'date'), f('d3', 'date'), f('d4', 'date'),
    f('gone', 'date', { active: false }), f('txt', 'text'), f('multi', 'multi_select', { config: { options: opts } })];
  const w = (over: Partial<TableWork> = {}): TableWork => ({ finished: null, reminders: [], ...over });

  it('accepts none, a finished list and up to 3 reminders', () => {
    expect(validateWork(w(), fields)).toBeNull();
    expect(validateWork(w({ finished: { field_id: 'st', options: ['a'] } }), fields)).toBeNull();
    expect(validateWork(w({ reminders: [{ field_id: 'd1', days: 0 }, { field_id: 'd2', days: 3 }, { field_id: 'd3', days: 60 }] }), fields)).toBeNull();
  });
  it('number: an active text, number or row number field', () => {
    expect(validateWork(w({ number: 'txt' }), fields)).toBeNull();
    expect(validateWork(w({ number: null }), fields)).toBeNull();
    for (const number of ['d1', 'st', 'nope']) expect(validateWork(w({ number }), fields)).toBe('bad_work');
  });
  it('finished: active single list, active options, not empty', () => {
    for (const finished of [
      { field_id: 'multi', options: ['a'] }, { field_id: 'txt', options: ['a'] }, { field_id: 'st', options: [] },
      { field_id: 'st', options: ['b'] }, { field_id: 'st', options: ['zz'] }, { field_id: 'st', options: ['a', 'a'] }, { field_id: 'nope', options: ['a'] },
    ]) expect(validateWork(w({ finished }), fields)).toBe('bad_work');
  });
  it('reminders: at most 3, active date fields, no repeats, 0 to 60 whole days', () => {
    const r = (reminders: TableWork['reminders']) => validateWork(w({ reminders }), fields);
    expect(r([1, 2, 3, 4].map((i) => ({ field_id: `d${i}`, days: 1 })))).toBe('bad_work');
    expect(r([{ field_id: 'gone', days: 1 }])).toBe('bad_work');
    expect(r([{ field_id: 'txt', days: 1 }])).toBe('bad_work');
    expect(r([{ field_id: 'd1', days: 1 }, { field_id: 'd1', days: 2 }])).toBe('bad_work');
    expect(r([{ field_id: 'd1', days: -1 }])).toBe('bad_work');
    expect(r([{ field_id: 'd1', days: 61 }])).toBe('bad_work');
    expect(r([{ field_id: 'd1', days: 1.5 }])).toBe('bad_work');
  });
});
