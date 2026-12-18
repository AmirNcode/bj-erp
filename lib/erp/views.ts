// Saved views (docs/ERP-UI.md §5.4): which settings a table page shows and where a change is saved. Pure.
import DateObject from 'react-date-object';
import gregorian from 'react-date-object/calendars/gregorian';
import persian from 'react-date-object/calendars/persian';
import persian_en from 'react-date-object/locales/persian_en';
import persian_fa from 'react-date-object/locales/persian_fa';
import { emptyPrefs } from './query';
import type { ErpField, ErpTable, ErpView, GridPrefs } from './types';

/**
 * - `default`: no view picked; the person's own settings (as before views).
 * - `owner`: the person's own view, or a shared view for a builder; changes save into the view.
 * - `staff`: a shared view for someone who cannot build; changes stay theirs (`tweaked`).
 */
export type ViewMode = 'default' | 'owner' | 'staff';
export type ViewState = { view: ErpView | null; mode: ViewMode; tweaked: boolean; prefs: GridPrefs };

const strip = (p: GridPrefs): GridPrefs => {
  const rest: GridPrefs = { ...emptyPrefs(), ...p };
  delete rest.view_id;
  delete rest.tweaked;
  return rest;
};

/** What the page shows now, from the person's saved prefs and the table's views. */
export function viewState(table: Pick<ErpTable, 'prefs' | 'views'>, canBuild: boolean): ViewState {
  const own = table.prefs ?? emptyPrefs();
  const view = own.view_id ? (table.views ?? []).find((v) => v.id === own.view_id) ?? null : null;
  if (!view) return { view: null, mode: 'default', tweaked: false, prefs: strip(own) };
  const widths = own.widths ?? {};
  if (!view.shared || canBuild) return { view, mode: 'owner', tweaked: false, prefs: { ...strip(view.config), widths } };
  if (own.tweaked) return { view, mode: 'staff', tweaked: true, prefs: strip(own) };
  return { view, mode: 'staff', tweaked: false, prefs: { ...strip(view.config), widths } };
}

/** A view's stored settings: everything but the person's column widths and the view pointer. */
export function viewConfig(p: GridPrefs): GridPrefs {
  return { ...strip(p), widths: {} };
}

/** The person's prefs blob for a state: default settings, or a pointer to the view (+ their tweak). */
export function personalPrefs(state: Pick<ViewState, 'view' | 'mode'>, prefs: GridPrefs, tweaked: boolean): GridPrefs {
  if (!state.view) return strip(prefs);
  return { ...strip(prefs), view_id: state.view.id, tweaked: state.mode === 'staff' && tweaked };
}

/** Group view: rows sorted by the group field first so each group is in one run across pages. */
export function rowsPrefs(p: GridPrefs): GridPrefs {
  if (p.kind !== 'group' || !p.group) return p;
  return { ...p, sort: [{ field: p.group, dir: 'asc' as const }, ...p.sort.filter((k) => k.field !== p.group)].slice(0, 3) };
}

/** Fields a view may group by (SQL erp_grid_config): lists, yes/no, province, city, one person. */
export const canGroupBy = (f: ErpField): boolean =>
  f.active && (f.type === 'single_select' || f.type === 'checkbox' || f.type === 'province' || f.type === 'city'
    || (f.type === 'person' && f.config?.multiple !== true));

/** Fields a calendar may place rows by (date fields; automatic dates are not filterable by range). */
export const canDateBy = (f: ErpField): boolean => f.active && f.type === 'date';

/** Shared views first, then own; each by position, then name. */
export function sortViews(views: ErpView[]): { shared: ErpView[]; mine: ErpView[] } {
  const by = (a: ErpView, b: ErpView) => a.position - b.position || a.name_en.localeCompare(b.name_en);
  return { shared: views.filter((v) => v.shared).sort(by), mine: views.filter((v) => !v.shared).sort(by) };
}

// ---------------------------------------------------------------- Jalali month (calendar view)

export type CalDay = { iso: string; day: number; inMonth: boolean };
export type CalMonth = { year: number; month: number; first: string; last: string; weeks: CalDay[][] };

const iso = (d: DateObject) => new DateObject(d).convert(gregorian).format('YYYY-MM-DD');

/** The Jalali month holding `isoDate`, as weeks from Saturday to Friday (days of the next / last month fill the edges). */
export function jalaliMonth(isoDate: string, shift = 0): CalMonth {
  const d = new DateObject({ date: isoDate, format: 'YYYY-MM-DD', calendar: gregorian }).convert(persian);
  d.setDay(1);
  if (shift) d.add(shift, 'month');
  const year = d.year; const month = d.month.number;
  const start = new DateObject(d);
  // weekDay.index: 0 = Saturday in the Persian calendar.
  start.subtract(start.weekDay.index, 'day');
  const days = d.month.length;
  const end = new DateObject(d).setDay(days);
  const count = Math.ceil((d.weekDay.index + days) / 7);
  const weeks: CalDay[][] = [];
  const cur = new DateObject(start);
  for (let w = 0; w < count; w++) {
    const week: CalDay[] = [];
    for (let i = 0; i < 7; i++) {
      week.push({ iso: iso(cur), day: cur.day, inMonth: cur.month.number === month && cur.year === year });
      cur.add(1, 'day');
    }
    weeks.push(week);
  }
  return { year, month, first: iso(d), last: iso(end), weeks };
}

const jal = (isoDate: string, locale: 'fa' | 'en') =>
  new DateObject({ date: isoDate, format: 'YYYY-MM-DD', calendar: gregorian }).convert(persian, locale === 'fa' ? persian_fa : persian_en);

/** "Azar 1405" / "آذر ۱۴۰۵". */
export const monthTitle = (isoDate: string, locale: 'fa' | 'en') => jal(isoDate, locale).format('MMMM YYYY');

/** A day outside the shown month: "Aban 30" / "۳۰ آبان". */
export const otherMonthDay = (isoDate: string, locale: 'fa' | 'en') => jal(isoDate, locale).format(locale === 'fa' ? 'D MMMM' : 'MMMM D');

/** Phone calendar list heading: "Tue 24 Azar" / "سه‌شنبه ۲۴ آذر". */
export function dayHeading(isoDate: string, locale: 'fa' | 'en'): string {
  if (locale === 'fa') return jal(isoDate, 'fa').format('dddd D MMMM');
  const wd = new Date(`${isoDate}T00:00:00Z`).toLocaleDateString('en-US', { weekday: 'short', timeZone: 'UTC' });
  return `${wd} ${jal(isoDate, 'en').format('D MMMM')}`;
}

/** Today in Tehran as YYYY-MM-DD. */
export const todayIso = () => new Date().toLocaleDateString('en-CA', { timeZone: 'Asia/Tehran' });
