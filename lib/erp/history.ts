// Pure: one History entry as display parts (spec A7, A9). No Next.js imports.
import { displayCell, erpLabel } from '@/lib/erp/format';
import { linkRefLabel } from '@/lib/erp/links';
import type { ErpCurrency, ErpField, HistoryEntry, LinkDelta, LinkedTable, Person, Places } from '@/lib/erp/types';

export type HistoryLine = { kind: 'create' | 'delete' | 'update'; field: string; from: string; to: string; retired: boolean;
  links?: LinkChange };
export type LinkChange = {
  added: { label: string; deleted: boolean }[]; removed: { label: string; deleted: boolean }[]; reordered: boolean };

/**
 * Names use today's field and option names. A field missing from `fields` (a non-builder never
 * receives its config) reads as retired with an empty name.
 */
export function historyLine(
  e: HistoryEntry,
  fields: ErpField[],
  ctx: {
    locale: 'fa' | 'en'; people: Record<string, Person>; currencies: ErpCurrency[]; places: Places | null; linked?: Record<string, LinkedTable>;
  },
): HistoryLine {
  if (e.op === 'create' || e.op === 'delete') {
    return { kind: e.op, field: '', from: '—', to: '—', retired: false };
  }
  const f = fields.find((x) => x.id === e.field_id);
  if (!f) return { kind: 'update', field: '', from: '—', to: '—', retired: true };
  if (f.type === 'link') return { kind: 'update', field: erpLabel(f, ctx.locale), from: '', to: '', retired: !f.active, links: linkChange(e, f, ctx) };
  if (f.type === 'person' && (Array.isArray(e.old) || Array.isArray(e.new))) {
    const ids = (v: HistoryEntry['old']): string[] => (Array.isArray(v) ? (v as string[]) : typeof v === 'string' ? [v] : []);
    const before = ids(e.old);
    const after = ids(e.new);
    const name = (id: string) => ({ label: ctx.people[id]?.full_name ?? '—', deleted: false });
    return { kind: 'update', field: erpLabel(f, ctx.locale), from: '', to: '', retired: !f.active,
      links: { added: after.filter((x) => !before.includes(x)).map(name),
        removed: before.filter((x) => !after.includes(x)).map(name), reordered: false } };
  }
  const show = (v: HistoryEntry['old']) =>
    v !== null && typeof v === 'object' && !Array.isArray(v) && 'added' in v ? '—' : displayCell(f, v ?? undefined, ctx) || '—';
  return { kind: 'update', field: erpLabel(f, ctx.locale), from: show(e.old), to: show(e.new), retired: !f.active };
}

const isDelta = (v: unknown): v is LinkDelta =>
  v !== null && typeof v === 'object' && !Array.isArray(v) && 'added' in v;

function linkChange(e: HistoryEntry, f: ErpField, ctx: NonNullable<Parameters<typeof historyLine>[2]>): LinkChange {
  const t = f.config.target_table_id ? ctx.linked?.[f.config.target_table_id] : undefined;
  const primary = t?.fields.find((x) => x.id === t.primary_field_id);
  const one = (id: string) => {
    const r = e.refs?.[id];
    return r
      ? { label: linkRefLabel({ id, p: r.p, auto_no: r.auto_no }, primary, ctx), deleted: r.deleted }
      : { label: '—', deleted: false };
  };
  if (isDelta(e.new)) return { added: e.new.added.map(one), removed: e.new.removed.map(one), reordered: false };
  const before = Array.isArray(e.old) ? (e.old as string[]) : [];
  const after = Array.isArray(e.new) ? (e.new as string[]) : [];
  const added = after.filter((x) => !before.includes(x));
  const removed = before.filter((x) => !after.includes(x));
  const same = before.length === after.length && added.length === 0 && removed.length === 0;
  return { added: added.map(one), removed: removed.map(one), reordered: same && before.some((x, i) => x !== after[i]) };
}
