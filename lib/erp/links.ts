// Pure helpers for link / lookup / rollup values (spec §6, §7). No Next.js imports.
import { displayCell, formatJalali, formatMoney, formatNumber, formatRial } from '@/lib/erp/format';
import type {
  ComputedValue, ErpCurrency, ErpField, FieldType, LinkDelta, LinkRef, LinkValue, LookupItem, MoneyRollup,
  Person, RollupFn, RowLinkGroup, RowLinks,
} from '@/lib/erp/types';

export type LinkCtx = {
  locale: 'fa' | 'en'; people: Record<string, Person>; currencies: ErpCurrency[]; unknownCurrency?: string;
};

export const isComputed = (t: FieldType): boolean => t === 'link' || t === 'lookup' || t === 'rollup';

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

export function lookupDisplay(items: LookupItem[], target: ErpField, ctx: LinkCtx): string {
  const curField = target.type === 'money' ? target.config.currency_field_id : undefined;
  return items
    .map((it) =>
      displayCell(target, it.v, { ...ctx, cells: curField ? { [curField]: { c: it.c ?? '', r: null } } : undefined }))
    .filter((s) => s !== '')
    .join(sep(ctx.locale));
}

export function rollupDisplay(
  f: ErpField, v: ComputedValue | undefined, target: ErpField | undefined, ctx: LinkCtx,
): { main: string; rial?: string; missing?: boolean } {
  if (v === undefined || v === null) return { main: '' };
  if (typeof v === 'number') return { main: formatNumber(v, f.config.decimals ?? 0, ctx.locale) };
  if (typeof v === 'string') return { main: formatJalali(v, ctx.locale) };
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
  'auto_number',
];
const ROLLUP_TYPES: Record<RollupFn, FieldType[]> = {
  count: [],
  count_filled: LOOKUP_TYPES,
  sum: ['number', 'money'],
  avg: ['number'],
  min: ['number', 'date', 'auto_number'],
  max: ['number', 'date', 'auto_number'],
};

export const lookupTargets = (fields: ErpField[]): ErpField[] =>
  fields.filter((f) => f.active && LOOKUP_TYPES.includes(f.type));

export const rollupTargets = (fn: RollupFn, fields: ErpField[]): ErpField[] =>
  fields.filter((f) => f.active && ROLLUP_TYPES[fn].includes(f.type));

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

