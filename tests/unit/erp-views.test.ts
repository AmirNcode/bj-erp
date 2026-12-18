import { describe, expect, it } from 'vitest';
import { byOrder, visibleFields } from '@/lib/erp/prefs';
import { emptyPrefs } from '@/lib/erp/query';
import { dayHeading, jalaliMonth, monthTitle, otherMonthDay, personalPrefs, rowsPrefs, sortViews, viewConfig, viewState } from '@/lib/erp/views';
import type { ErpField, ErpView, GridPrefs } from '@/lib/erp/types';

const p = (x: Partial<GridPrefs> = {}): GridPrefs => ({ ...emptyPrefs(), ...x });
const view = (id: string, shared: boolean, config: Partial<GridPrefs> = {}): ErpView =>
  ({ id, table_id: 't', shared, name_en: id, name_fa: null, config: p(config), position: 0, updated_at: '' });

describe('viewState', () => {
  it('no view: the person\'s own settings', () => {
    const s = viewState({ prefs: p({ sort: [{ field: 'a', dir: 'asc' }] }), views: [] }, false);
    expect(s.mode).toBe('default');
    expect(s.prefs.sort).toEqual([{ field: 'a', dir: 'asc' }]);
  });
  it('a missing view falls back to default', () => {
    expect(viewState({ prefs: p({ view_id: 'gone' }), views: [] }, true).mode).toBe('default');
  });
  it('shared view for a builder is theirs to change; widths stay personal', () => {
    const s = viewState({ prefs: p({ view_id: 'v', widths: { a: 120 } }), views: [view('v', true, { hidden: ['x'] })] }, true);
    expect([s.mode, s.prefs.hidden, s.prefs.widths]).toEqual(['owner', ['x'], { a: 120 }]);
  });
  it('shared view for staff: the view until they change it, then their copy', () => {
    const v = view('v', true, { hidden: ['x'] });
    expect(viewState({ prefs: p({ view_id: 'v' }), views: [v] }, false)).toMatchObject({ mode: 'staff', tweaked: false, prefs: { hidden: ['x'] } });
    expect(viewState({ prefs: p({ view_id: 'v', tweaked: true, hidden: ['y'] }), views: [v] }, false))
      .toMatchObject({ mode: 'staff', tweaked: true, prefs: { hidden: ['y'] } });
  });
  it('own view is the owner\'s', () => {
    expect(viewState({ prefs: p({ view_id: 'm' }), views: [view('m', false)] }, false).mode).toBe('owner');
  });
});

describe('viewConfig / personalPrefs', () => {
  it('a view keeps no widths or pointer', () => {
    expect(viewConfig(p({ widths: { a: 1 }, view_id: 'v', tweaked: true, kind: 'group', group: 'g' })))
      .toEqual(p({ kind: 'group', group: 'g' }));
  });
  it('staff tweak keeps the pointer and the flag', () => {
    expect(personalPrefs({ view: view('v', true), mode: 'staff' }, p({ hidden: ['a'] }), true))
      .toEqual(p({ hidden: ['a'], view_id: 'v', tweaked: true }));
    expect(personalPrefs({ view: null, mode: 'default' }, p({ view_id: 'v' }), true)).toEqual(p());
  });
});

describe('rowsPrefs', () => {
  it('group view sorts by the group field first (max 3 sorts)', () => {
    const r = rowsPrefs(p({ kind: 'group', group: 'g', sort: [{ field: 'a', dir: 'desc' }, { field: 'g', dir: 'desc' }, { field: 'b', dir: 'asc' }] }));
    expect(r.sort).toEqual([{ field: 'g', dir: 'asc' }, { field: 'a', dir: 'desc' }, { field: 'b', dir: 'asc' }]);
  });
});

describe('order', () => {
  const f = (id: string, position: number) => ({ id, position, active: true, type: 'text', config: {} }) as unknown as ErpField;
  it('places ordered fields first, the rest by table order, primary always first', () => {
    const fields = [f('p', 0), f('a', 1), f('b', 2), f('c', 3)];
    expect(visibleFields(fields, p({ order: ['c', 'a'] }), 'p').map((x) => x.id)).toEqual(['p', 'c', 'a', 'b']);
    expect([f('b', 2), f('a', 1)].sort(byOrder(undefined)).map((x) => x.id)).toEqual(['a', 'b']);
  });
});

describe('sortViews', () => {
  it('splits shared and own', () => {
    const s = sortViews([view('m', false), view('s', true)]);
    expect([s.shared.map((v) => v.id), s.mine.map((v) => v.id)]).toEqual([['s'], ['m']]);
  });
});

describe('jalaliMonth', () => {
  it('Azar 1405 starts on a Saturday-led week and covers the month', () => {
    const m = jalaliMonth('2026-12-17'); // 26 Azar 1405
    expect([m.year, m.month]).toEqual([1405, 9]);
    expect(m.first).toBe('2026-11-22'); // 1 Azar 1405
    expect(m.last).toBe('2026-12-21'); // 30 Azar 1405
    const days = m.weeks.flat();
    expect(days.filter((d) => d.inMonth).length).toBe(30);
    expect(m.weeks.every((w) => w.length === 7)).toBe(true);
    // 1 Azar 1405 is a Sunday: the first cell is Saturday 30 Aban (as in the canvas frame).
    expect(days[0]).toEqual({ iso: '2026-11-21', day: 30, inMonth: false });
    expect(days[1]).toEqual({ iso: '2026-11-22', day: 1, inMonth: true });
    expect(m.weeks.length).toBe(5);
  });
  it('shifts by months', () => {
    expect(jalaliMonth('2026-12-17', 1)).toMatchObject({ year: 1405, month: 10 });
    expect(jalaliMonth('2026-12-17', -9)).toMatchObject({ year: 1404, month: 12 });
  });
});

describe('calendar labels', () => {
  it('names months and days in both languages', () => {
    expect(monthTitle('2026-12-17', 'en')).toBe('Azar 1405');
    expect(monthTitle('2026-12-17', 'fa')).toBe('آذر ۱۴۰۵');
    expect(otherMonthDay('2026-11-21', 'en')).toBe('Aban 30');
    expect(dayHeading('2026-12-15', 'en')).toBe('Tue 24 Azar');
    expect(dayHeading('2026-12-15', 'fa')).toBe('سه‌شنبه ۲۴ آذر');
  });
});
