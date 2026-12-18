import { formatMoney, formatNumber } from './format';
import type { ErpCurrency, ErpField } from './types';

type Locale = 'fa' | 'en';

/** The field the grid footer sums: the first shown number or money field (none = no total). */
export function sumFieldOf(visible: ErpField[]): ErpField | null {
  return visible.find((f) => f.type === 'number' || f.type === 'money') ?? null;
}

/**
 * Footer total, one part per currency for money (no conversion; key "" = rows with no currency).
 * Money parts follow the currency list's order; an unknown currency id shows the plain amount.
 */
export function totalParts(field: ErpField, sums: Record<string, number> | undefined, currencies: ErpCurrency[], locale: Locale): string[] {
  if (!sums) return [];
  const decimals = field.config?.decimals ?? 0;
  if (field.type !== 'money') return [formatNumber(sums[''] ?? 0, decimals, locale)];
  const order = (k: string) => {
    const i = currencies.findIndex((c) => c.id === k);
    return i < 0 ? Number.MAX_SAFE_INTEGER : i;
  };
  return Object.keys(sums)
    .sort((a, b) => order(a) - order(b))
    .map((k) => formatMoney(sums[k], currencies.find((c) => c.id === k) ?? null, decimals, locale));
}

/** Which fields fill a phone card (docs/ERP-UI.md §5): kind and status lists, due date, a second line, a person. */
export type CardFields = { kind: ErpField | null; status: ErpField | null; due: ErpField | null; sub: ErpField | null; person: ErpField | null };

const DUE = /due|deadline|expir|سررسید|مهلت|موعد/i;

export function cardFields(visible: ErpField[], primaryId: string): CardFields {
  const others = visible.filter((f) => f.id !== primaryId);
  const lists = others.filter((f) => f.type === 'single_select');
  // The status is the coloured list; the kind is another list (or none).
  const coloured = (f: ErpField) => (f.config?.options ?? []).some((o) => o.color && o.color !== 'gray');
  const status = lists.find(coloured) ?? lists[0] ?? null;
  const kind = lists.find((f) => f !== status) ?? null;
  return {
    kind,
    status,
    // A date named like a deadline wins over the first date (often "Received").
    due: others.find((f) => f.type === 'date' && DUE.test(`${f.name_en} ${f.name_fa ?? ''}`)) ?? others.find((f) => f.type === 'date') ?? null,
    sub: others.find((f) => f.type === 'text' || f.type === 'long_text') ?? null,
    person: others.find((f) => f.type === 'person') ?? null,
  };
}
