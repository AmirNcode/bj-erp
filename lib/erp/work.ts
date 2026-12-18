// Assigned work (FR-105 §6): the Home tile text and the client check of a table's settings. Mirrors SQL `app_erp_save_table_work`.
import { formatNumber } from '@/lib/erp/format';
import type { ErpField, ErpReason, FieldType, TableWork, WorkList } from '@/lib/erp/types';

type Tr = (key: string, values?: Record<string, string | number>) => string;

export const MAX_REMINDERS = 3;
export const MAX_REMINDER_DAYS = 60;
/** Types that can be the number shown in "Assigned to me". */
export const NUMBER_TYPES: FieldType[] = ['text', 'number', 'auto_number'];

/** "3 new items · 1 due soon · 1 overdue"; a zero part is left out; nothing to show = "No new items". */
export function workSummary(t: Tr, totals: WorkList['totals'], locale: 'fa' | 'en'): string {
  const n = (v: number) => formatNumber(v, 0, locale);
  const parts: string[] = [];
  if (totals.new > 0) parts.push(t('work.newCount', { count: totals.new, n: n(totals.new) }));
  if (totals.due_soon > 0) parts.push(t('work.dueSoonCount', { count: totals.due_soon, n: n(totals.due_soon) }));
  if (totals.overdue > 0) parts.push(t('work.overdueCount', { count: totals.overdue, n: n(totals.overdue) }));
  return parts.length ? parts.join(' · ') : t('work.nothingNew');
}

/** `bad_work` when the settings could not be saved: `finished` = an active single list and a non-empty set of its active options; ≤ 3 reminders, each an active date field once, 0–60 whole days. */
export function validateWork(w: TableWork, fields: ErpField[]): ErpReason | null {
  if (w.finished) {
    const f = fields.find((x) => x.id === w.finished!.field_id);
    if (!f || !f.active || f.type !== 'single_select') return 'bad_work';
    const live = new Set((f.config?.options ?? []).filter((o) => o.active).map((o) => o.id));
    const ids = w.finished.options;
    if (ids.length === 0 || new Set(ids).size !== ids.length || ids.some((id) => !live.has(id))) return 'bad_work';
  }
  if (w.number) {
    const f = fields.find((x) => x.id === w.number);
    if (!f || !f.active || !NUMBER_TYPES.includes(f.type)) return 'bad_work';
  }
  if (w.reminders.length > MAX_REMINDERS) return 'bad_work';
  const seen = new Set<string>();
  for (const r of w.reminders) {
    const f = fields.find((x) => x.id === r.field_id);
    if (!f || !f.active || f.type !== 'date' || seen.has(r.field_id)) return 'bad_work';
    if (!Number.isInteger(r.days) || r.days < 0 || r.days > MAX_REMINDER_DAYS) return 'bad_work';
    seen.add(r.field_id);
  }
  return null;
}
