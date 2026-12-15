// Pure helpers for link / lookup / rollup values (spec §6, §7). No Next.js imports.
import { asValueField } from '@/lib/erp/formula';
import { displayCell, formatDuration, formatErpTime, formatJalali, formatMoney, formatNumber, formatPercent, formatRial } from '@/lib/erp/format';
import type {
  ComputedValue, ErpCurrency, ErpField, FieldType, FormulaMoney, LinkDelta, LinkRef, LinkValue, LookupItem, MoneyRollup,
  Person, Places, RollupFn, RowLinkGroup, RowLinks,
} from '@/lib/erp/types';

export type LinkCtx = {
  locale: 'fa' | 'en'; people: Record<string, Person>; currencies: ErpCurrency[]; places: Places | null; unknownCurrency?: string;
};

export const isComputed = (t: FieldType): boolean => t === 'link' || t === 'lookup' || t === 'rollup' || t === 'formula';

export function linkRefLabel(ref: LinkRef, primary: ErpField | undefined, ctx: LinkCtx): string {
  let out = '';
  if (primary?.type === 'auto_number') {
    out = typeof ref.auto_no === 'number' ? formatNumber(ref.auto_no, 0, ctx.locale) : '';
  } else if (primary) {
    out = displayCell(primary, ref.p ?? undefined, ctx);
  }
  return out || '—';
}

const sep = (locale: 'fa' | 'en') => (locale === 'fa' ? '، ' : ', ');

export function lookupDisplay(items: LookupItem[], rawTarget: ErpField, ctx: LinkCtx): string {
  const target = asValueField(rawTarget);
  const curField = target.type === 'money' ? target.config.currency_field_id : undefined;
  return items
    .map((it) =>
      displayCell(target, it.v, { ...ctx, cells: curField ? { [curField]: { c: it.c ?? '', r: null } } : undefined }))
    .filter((s) => s !== '')
    .join(sep(ctx.locale));
}

/** A formula's value as its kind shows it; money carries its row's currency in the value. */
export function formulaDisplay(
  f: ErpField, v: ComputedValue | undefined, ctx: LinkCtx,
): { main: string; rial?: string } {
  if (v === undefined || v === null) return { main: '' };
  if (typeof v === 'number') return { main: formatNumber(v, f.config.decimals ?? 0, ctx.locale) };
  if (typeof v === 'string') return { main: formatJalali(v, ctx.locale) };
  if (Array.isArray(v) || !('v' in v) || typeof v.v !== 'number') return { main: '' };
  const m = v as FormulaMoney;
  const cur = f.config.currency_field_id;
  const main = displayCell(asValueField(f), m.v, { ...ctx, cells: cur ? { [cur]: { c: m.c ?? '', r: null } } : undefined });
  return m.rial !== undefined ? { main, rial: formatRial(m.rial, ctx.locale) } : { main };
}

export function rollupDisplay(
  f: ErpField, v: ComputedValue | undefined, rawTarget: ErpField | undefined, ctx: LinkCtx,
): { main: string; rial?: string; missing?: boolean } {
  const target = rawTarget && asValueField(rawTarget);
  if (v === undefined || v === null) return { main: '' };
  if (typeof v === 'number') {
    const counts = f.config.fn === 'count' || f.config.fn === 'count_filled';
    if (!counts && target?.type === 'percent') return { main: formatPercent(v, f.config.decimals ?? 0, ctx.locale) };
    if (!counts && target?.type === 'duration') return { main: formatDuration(Math.round(v), ctx.locale) };
    return { main: formatNumber(v, f.config.decimals ?? 0, ctx.locale) };
  }
  if (typeof v === 'string') {
    if (f.config.fn !== 'count_filled' && (target?.type === 'created_at' || target?.type === 'updated_at')) return { main: formatErpTime(v, ctx.locale) };
    return { main: formatJalali(v, ctx.locale) };
  }
  if (Array.isArray(v) || !('subtotals' in v)) return { main: '' };
  const m = v as MoneyRollup;
  const decimals = target?.config.decimals ?? 2;
  const main = m.subtotals
    .map((s) => {
      const cur = s.c ? ctx.currencies.find((c) => c.id === s.c) ?? null : null;
      const text = formatMoney(s.amount, cur, decimals, ctx.locale);
      return s.c === null && ctx.unknownCurrency ? `${text} ${ctx.unknownCurrency}` : text;
    })
    .join(' · ');
  const out: { main: string; rial?: string; missing?: boolean } = { main };
  if (m.rial !== null) out.rial = formatRial(m.rial, ctx.locale);
  out.missing = m.missing_rate;
  return out;
}

const LOOKUP_TYPES: FieldType[] = [
  'text', 'long_text', 'number', 'money', 'currency', 'date', 'single_select', 'multi_select', 'checkbox', 'person',
  'auto_number', 'email', 'url', 'phone', 'percent', 'duration', 'rating', 'province', 'city', 'created_at', 'created_by', 'updated_at', 'updated_by',
];
const ROLLUP_TYPES: Record<RollupFn, FieldType[]> = {
  count: [],
  count_filled: LOOKUP_TYPES,
  sum: ['number', 'money', 'percent', 'duration', 'rating'],
  avg: ['number', 'percent', 'duration', 'rating'],
  min: ['number', 'date', 'auto_number', 'percent', 'duration', 'rating', 'created_at', 'updated_at'],
  max: ['number', 'date', 'auto_number', 'percent', 'duration', 'rating', 'created_at', 'updated_at'],
};

export const lookupTargets = (fields: ErpField[]): ErpField[] =>
  fields.filter((f) => f.active && (f.type === 'formula' || LOOKUP_TYPES.includes(f.type)));

export const rollupTargets = (fn: RollupFn, fields: ErpField[]): ErpField[] =>
  fields.filter((f) => f.active && (f.type === 'formula' ? fn === 'count_filled' || ROLLUP_TYPES[fn].includes(asValueField(f).type) : ROLLUP_TYPES[fn].includes(f.type)));

export const linkIdsFromValue = (v: LinkValue | undefined): string[] => (v?.rows ?? []).map((r) => r.id);

export function applyPick(current: string[], id: string, multiple: boolean): string[] {
  if (!multiple) return current.length === 1 && current[0] === id ? [] : [id];
  return current.includes(id) ? current.filter((x) => x !== id) : [...current, id];
}

/** Owner side holds every id, so it sends the list; the reverse side sends what changed. */
export function linkSaveValue(field: ErpField, before: string[], after: string[]): string[] | LinkDelta {
  if (field.config.owner) return after;
  return { added: after.filter((x) => !before.includes(x)), removed: before.filter((x) => !after.includes(x)) };
}

export type DeleteLine = { rowId: string; group: RowLinkGroup; names: string[]; more: number };

export function deleteWarningLines(
  links: RowLinks, rowIds: string[], ctx: LinkCtx, max = 20,
): { lines: DeleteLine[]; cut: number } {
  const lines: DeleteLine[] = [];
  let all = 0;
  let shown = 0;
  let open = true;
  for (const rowId of rowIds) {
    for (const group of links[rowId] ?? []) {
      all += group.total;
      if (!open) continue;
      if (shown + group.rows.length > max) { open = false; continue; }
      const names = group.rows.map((r) => linkRefLabel(r, group.primary, ctx));
      shown += names.length;
      lines.push({ rowId, group, names, more: group.total - names.length });
    }
  }
  return { lines, cut: all - shown };
}

