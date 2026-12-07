// Pure: one History entry as display parts (spec A7, A9). No Next.js imports.
import { displayCell, fieldName } from '@/lib/erp/format';
import type { ErpCurrency, ErpField, HistoryEntry, Person } from '@/lib/erp/types';

export type HistoryLine = { kind: 'create' | 'delete' | 'update'; field: string; from: string; to: string; retired: boolean };

/**
 * Names use today's field and option names. A field missing from `fields` (a non-builder never
 * receives its config) reads as retired with an empty name.
 */
export function historyLine(
  e: HistoryEntry,
  fields: ErpField[],
  ctx: { locale: 'fa' | 'en'; people: Record<string, Person>; currencies: ErpCurrency[] },
): HistoryLine {
  if (e.op === 'create' || e.op === 'delete') {
    return { kind: e.op, field: '', from: '—', to: '—', retired: false };
  }
  const f = fields.find((x) => x.id === e.field_id);
  if (!f) return { kind: 'update', field: '', from: '—', to: '—', retired: true };
  const show = (v: HistoryEntry['old']) =>
    v !== null && typeof v === 'object' && !Array.isArray(v) && 'added' in v ? '—' : displayCell(f, v ?? undefined, ctx) || '—';
  return { kind: 'update', field: fieldName(f, ctx.locale), from: show(e.old), to: show(e.new), retired: !f.active };
}
