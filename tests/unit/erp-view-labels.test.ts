import { describe, expect, it } from 'vitest';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';
import { emptyPrefs } from '@/lib/erp/query';
import { sortViews, viewLabels } from '@/lib/erp/views';
import type { ErpView, ViewKind } from '@/lib/erp/types';

const kinds = (m: typeof en) => ({ grid: m.erp.views.kindGrid, group: m.erp.views.kindGroup, calendar: m.erp.views.kindCalendar });
const view = (id: string, over: Partial<ErpView> & { kind?: ViewKind } = {}): ErpView => {
  const { kind, ...rest } = over;
  return { id, table_id: 't', shared: true, name_en: '', name_fa: null, config: { ...emptyPrefs(), ...(kind ? { kind } : {}) },
    position: 0, updated_at: '', ...rest };
};
const grouped = (id: string, over: Partial<ErpView> = {}) => view(id, { kind: 'group', ...over });
const labels = (views: ErpView[], locale: 'fa' | 'en' = 'en') => {
  const m = viewLabels(views, locale, kinds(locale === 'fa' ? (fa as unknown as typeof en) : en));
  return views.map((v) => m.get(v.id));
};

describe('viewLabels', () => {
  it('numbers unnamed views of one type from the second on', () => {
    expect(labels([grouped('a'), grouped('b'), grouped('c')])).toEqual(['Grouped', 'Grouped 2', 'Grouped 3']);
  });
  it('uses the catalog word and Persian digits on the Farsi page', () => {
    expect(labels([grouped('a'), grouped('b')], 'fa')).toEqual([fa.erp.views.kindGroup, `${fa.erp.views.kindGroup} ۲`]);
  });
  it('renumbers after a delete', () => {
    expect(labels([grouped('b'), grouped('c')])).toEqual(['Grouped', 'Grouped 2']);
  });
  it('counts each type on its own; no kind is a grid', () => {
    expect(labels([view('a'), grouped('b'), view('c', { kind: 'calendar' }), view('d', { kind: 'grid' })]))
      .toEqual(['Grid', 'Grouped', 'Calendar', 'Grid 2']);
  });
  it('skips a number, or the bare type, that a view already has as its name', () => {
    expect(labels([grouped('a', { name_en: 'Grouped 2' }), grouped('b'), grouped('c')])).toEqual(['Grouped 2', 'Grouped', 'Grouped 3']);
    expect(labels([view('a'), view('b', { name_en: 'Grid' })])).toEqual(['Grid 2', 'Grid']);
  });
  it('compares names as shown in the page language', () => {
    expect(labels([grouped('a', { name_fa: 'Grouped' }), grouped('b')])).toEqual(['Grouped', 'Grouped 2']);
    expect(labels([grouped('a', { name_en: 'X', name_fa: 'Grouped' }), grouped('b')])).toEqual(['X', 'Grouped']);
  });
  it('labels shared views the same with and without own views, and own views count on from them', () => {
    const shared = [grouped('a'), grouped('b')];
    const own = [grouped('c', { shared: false }), grouped('d', { shared: false, name_en: 'Grouped' })];
    expect(labels(shared)).toEqual(['Grouped', 'Grouped 2']);
    expect(labels([...shared, ...own])).toEqual(['Grouped', 'Grouped 2', 'Grouped 3', 'Grouped']);
  });
  it('own views avoid the shared names', () => {
    expect(labels([view('a', { name_en: 'Grid' }), view('b', { shared: false })])).toEqual(['Grid', 'Grid 2']);
  });
  it('falls back to the other language name; blank names count as none', () => {
    expect(labels([view('a', { name_fa: 'فقط فارسی' })])).toEqual(['فقط فارسی']);
    expect(labels([view('a', { name_en: 'Only English' })], 'fa')).toEqual(['Only English']);
    expect(labels([view('a', { name_en: '  ', name_fa: ' ' })])).toEqual(['Grid']);
  });
});

describe('sortViews order', () => {
  it('sorts equal positions by id whatever the names', () => {
    const s = sortViews([view('b', { name_en: 'A' }), view('a', { name_en: 'Z' }), view('c', { position: -1 })]);
    expect(s.shared.map((v) => v.id)).toEqual(['c', 'a', 'b']);
  });
});
