// Pure grid-query helpers (spec §9). No Next.js imports.
import type { ErpField, FieldType, FilterOp, GridPrefs, RowQuery } from '@/lib/erp/types';

const TEXT: FilterOp[] = ['contains', 'not_contains', 'is', 'is_not', 'empty', 'not_empty'];
const PLACE: FilterOp[] = ['any_of', 'none_of', 'empty', 'not_empty'];
const NUM: FilterOp[] = ['eq', 'ne', 'lt', 'lte', 'gt', 'gte', 'empty', 'not_empty'];

/** Same table as `private.erp_filter_ops` in SQL: the UI offers only these per type. */
export const OPS_BY_TYPE: Record<FieldType, FilterOp[]> = {
  text: TEXT,
  long_text: TEXT,
  number: NUM,
  money: NUM,
  auto_number: ['eq', 'ne', 'lt', 'lte', 'gt', 'gte'],
  link: ['empty', 'not_empty', 'any_of'],
  lookup: [],
  rollup: [],
  formula: [],
  date: ['is', 'before', 'after', 'on_or_before', 'on_or_after', 'empty', 'not_empty'],
  single_select: ['any_of', 'none_of', 'empty', 'not_empty'],
  multi_select: ['any_of', 'all_of', 'none_of', 'empty', 'not_empty'],
  checkbox: ['checked', 'not_checked'],
  person: ['any_of', 'none_of', 'me', 'empty', 'not_empty'],
  currency: ['any_of', 'empty'],
  email: TEXT,
  url: TEXT,
  phone: TEXT,
  province: PLACE,
  city: PLACE,
  names: ['empty', 'not_empty'],
  percent: NUM,
  duration: NUM,
  rating: NUM,
  created_at: ['is', 'before', 'after', 'on_or_before', 'on_or_after'],
  updated_at: ['is', 'before', 'after', 'on_or_before', 'on_or_after'],
  created_by: ['any_of', 'none_of', 'me', 'empty', 'not_empty'],
  updated_by: ['any_of', 'none_of', 'me', 'empty', 'not_empty'],
};

/** Ops the UI offers for one field: `OPS_BY_TYPE`, plus `all_of` for a person field that holds several people. */
export function opsForField(f: ErpField): FilterOp[] {
  const ops = OPS_BY_TYPE[f.type];
  if (f.type !== 'person' || !f.config?.multiple) return ops;
  const i = ops.indexOf('any_of');
  return [...ops.slice(0, i + 1), 'all_of', ...ops.slice(i + 1)];
}

const NO_VALUE: FilterOp[] = ['empty', 'not_empty', 'checked', 'not_checked', 'me'];

export const opNeedsValue = (op: FilterOp): boolean => !NO_VALUE.includes(op);

export const emptyPrefs = (): GridPrefs => ({ sort: [], filter: { mode: 'and', conds: [] }, hidden: [], widths: {}, shown: [] });

/** `page` is 1-based. */
export function toQuery(prefs: GridPrefs, search: string, page: number, pageSize = 100): RowQuery {
  return {
    sort: prefs.sort,
    filter: prefs.filter,
    search,
    offset: Math.max(0, page - 1) * pageSize,
    limit: pageSize,
  };
}

/** Persian / Arabic-Indic digits to ASCII; thousands separators dropped, `٫` becomes `.`. */
export function normaliseDigits(s: string): string {
  return s
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[٬,]/g, '')
    .replace(/٫/g, '.');
}

/** Link, lookup, rollup and formula values are computed: the database refuses them in `sort`. */
export const sortable = (t: FieldType): boolean => t !== 'link' && t !== 'lookup' && t !== 'rollup' && t !== 'formula' && t !== 'names';

/** Lookup, rollup and formula never filter; a link filters only with `empty`, `not_empty`, `any_of`. */
export const filterable = (t: FieldType): boolean => t !== 'lookup' && t !== 'rollup' && t !== 'formula';
