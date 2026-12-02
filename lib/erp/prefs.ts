// Pure grid-preference changes (spec §8, D16). No Next.js imports.
import { opNeedsValue } from '@/lib/erp/query';
import type { FilterCond, GridPrefs, RowFilter, SortKey } from '@/lib/erp/types';

export const MAX_SORTS = 3;
export const MAX_CONDS = 20;
export const MIN_WIDTH = 60;
export const MAX_WIDTH = 600;

export type PrefsChange =
  | { kind: 'sort_add'; key: SortKey }
  | { kind: 'sort_set'; index: number; key: SortKey }
  | { kind: 'sort_remove'; index: number }
  | { kind: 'sort_move'; from: number; to: number }
  | { kind: 'filter_mode'; mode: 'and' | 'or' }
  | { kind: 'filter_add'; cond: FilterCond }
  | { kind: 'filter_set'; index: number; cond: FilterCond }
  | { kind: 'filter_remove'; index: number }
  | { kind: 'filter_clear' }
  | { kind: 'hide_toggle'; field: string }
  | { kind: 'show_all' }
  | { kind: 'width'; field: string; px: number };

/** Sort and filter changes alter which rows come back; hide and width do not. */
export const changesRows = (c: PrefsChange): boolean => c.kind.startsWith('sort_') || c.kind.startsWith('filter_');

/**
 * Returns the new prefs, or the same object when the change is refused (a 4th sort, a 21st
 * condition, an index out of range). The caller keeps the primary field out of `hide_toggle`.
 */
export function applyPrefsChange(prefs: GridPrefs, change: PrefsChange): GridPrefs {
  const { sort, filter } = prefs;
  switch (change.kind) {
    case 'sort_add':
      return sort.length >= MAX_SORTS ? prefs : { ...prefs, sort: [...sort, change.key] };
    case 'sort_set':
      return change.index < 0 || change.index >= sort.length
        ? prefs
        : { ...prefs, sort: sort.map((k, i) => (i === change.index ? change.key : k)) };
    case 'sort_remove':
      return { ...prefs, sort: sort.filter((_, i) => i !== change.index) };
    case 'sort_move': {
      if (change.from < 0 || change.from >= sort.length || change.to < 0 || change.to >= sort.length) return prefs;
      const next = [...sort];
      const [k] = next.splice(change.from, 1);
      next.splice(change.to, 0, k);
      return { ...prefs, sort: next };
    }
    case 'filter_mode':
      return { ...prefs, filter: { ...filter, mode: change.mode } };
    case 'filter_add':
      return filter.conds.length >= MAX_CONDS
        ? prefs
        : { ...prefs, filter: { ...filter, conds: [...filter.conds, change.cond] } };
    case 'filter_set':
      return change.index < 0 || change.index >= filter.conds.length
        ? prefs
        : { ...prefs, filter: { ...filter, conds: filter.conds.map((c, i) => (i === change.index ? change.cond : c)) } };
    case 'filter_remove':
      return { ...prefs, filter: { ...filter, conds: filter.conds.filter((_, i) => i !== change.index) } };
    case 'filter_clear':
      return { ...prefs, filter: { ...filter, conds: [] } };
    case 'hide_toggle':
      return {
        ...prefs,
        hidden: prefs.hidden.includes(change.field)
          ? prefs.hidden.filter((f) => f !== change.field)
          : [...prefs.hidden, change.field],
      };
    case 'show_all':
      return { ...prefs, hidden: [] };
    case 'width': {
      const px = Math.min(MAX_WIDTH, Math.max(MIN_WIDTH, Math.round(change.px)));
      return { ...prefs, widths: { ...prefs.widths, [change.field]: px } };
    }
  }
}

const hasValue = (c: FilterCond): boolean =>
  !opNeedsValue(c.op) ||
  (Array.isArray(c.value) ? c.value.length > 0 : c.value !== undefined && c.value !== '');

/** The filter sent to the server: a condition still waiting for its value is not part of it. */
export function activeFilter(prefs: GridPrefs): RowFilter {
  return { ...prefs.filter, conds: prefs.filter.conds.filter(hasValue) };
}
