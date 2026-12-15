// Name list cells (FR-105 §4): pure rules shared by the editor and the client-side parse. Twin of the SQL checks in `private.erp_cell`.
import { erpNameKey } from '@/lib/erp/fieldForm';
import type { ErpReason, NameItem, NameStatus } from '@/lib/erp/types';

export const MAX_NAMES = 20;
export const MAX_NAME_LENGTH = 200;

export type NamesParse = { ok: true; value: NameItem[] | null } | { ok: false; reason: ErpReason; index: number };

/**
 * Trims every name and drops blank boxes. Refusals carry the index (in `items`) of the box to blame:
 * `too_many_names` the first box past 20, `too_long` the long one, `name_twice` the second of two equal names
 * (equal = same `erpNameKey`). Nothing left = `null` (an empty cell).
 */
export function parseNames(items: NameItem[]): NamesParse {
  const kept: { item: NameItem; index: number }[] = [];
  items.forEach((it, index) => {
    const text = it.text.trim();
    if (text) kept.push({ item: { id: it.id, text }, index });
  });
  if (kept.length > MAX_NAMES) return { ok: false, reason: 'too_many_names', index: kept[MAX_NAMES].index };
  const seen = new Set<string>();
  for (const { item, index } of kept) {
    if (item.text.length > MAX_NAME_LENGTH) return { ok: false, reason: 'too_long', index };
    const key = erpNameKey(item.text);
    if (seen.has(key)) return { ok: false, reason: 'name_twice', index };
    seen.add(key);
  }
  return { ok: true, value: kept.length ? kept.map((k) => k.item) : null };
}

/** `created` = a live or deleted row exists from this name only when some entry is live; `deleted` = every entry's row is deleted. */
export function nameLock(status: NameStatus | undefined, id: string): 'open' | 'created' | 'deleted' {
  const entries = status?.[id];
  if (!entries || entries.length === 0) return 'open';
  return entries.some((e) => !e.deleted) ? 'created' : 'deleted';
}
