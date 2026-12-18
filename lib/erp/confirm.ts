// The automation confirmation (FR-105 §5.4): repeat a save with the plan's token, and the words of the dialog. No Next.js imports.
import { erpLabel, fieldName, formatNumber } from '@/lib/erp/format';
import type { AutoNote, ConfirmEntry, ConfirmPlan, ErpResult, SkippedRows } from '@/lib/erp/types';

type Tr = (key: string, values?: Record<string, string | number>) => string;
type Locale = 'fa' | 'en';

export type Cancelled = { ok: false; code: 'cancelled' };

/**
 * Runs a save; when the database answers `confirm`, asks the person and repeats it with the plan's token.
 * A new plan in the answer is asked again (a refused token must show what changed). A thrown request error
 * is passed on as it is, never turned into a cancel. The same token coming back is returned as the error, not asked again.
 */
export async function runWithConfirm<T>(
  run: (confirm: string | null) => Promise<ErpResult<T>>,
  ask: (plan: ConfirmPlan) => Promise<boolean>,
): Promise<ErpResult<T> | Cancelled> {
  let token: string | null = null;
  for (;;) {
    const r = await run(token);
    if (r.ok || r.code !== 'confirm' || !r.plan || r.plan.token === token) return r;
    if (!(await ask(r.plan))) return { ok: false, code: 'cancelled' };
    token = r.plan.token;
  }
}

/** `finished`: linked rows an update leaves alone (shown apart, in amber). */
export type ConfirmGroup = { line: string; names: string[]; notes: string[]; finished: string[] };
export type ConfirmText = { title: string; groups: ConfirmGroup[]; footer: string; button: string };

const sameName = (a: { name_fa: string | null; name_en: string }, b: { name_fa: string | null; name_en: string }) =>
  a.name_en === b.name_en && a.name_fa === b.name_fa;

const triggerKey = (e: ConfirmEntry): string =>
  e.trigger.value === null ? `${e.trigger.field.name_en}|on ${e.trigger.on}` : typeof e.trigger.value === 'boolean'
    ? `${e.trigger.field.name_en}|${e.trigger.value}`
    : `${e.trigger.field.name_en}|${e.trigger.value.name_en ?? e.trigger.value.name_fa}`;

const sourceKey = (e: ConfirmEntry): string => `${e.source.table.name_en}|${e.source.auto_no ?? ''}|${e.source.title}`;

/**
 * The words of the confirmation. One group per source row (and trigger); `why: 'names'` (new names added while the row
 * already sits at the trigger value) has its own line. The title names the table when every entry creates in the same one.
 */
export function confirmCopy(t: Tr, plan: ConfirmPlan, locale: Locale): ConfirmText {
  const num = (n: number) => formatNumber(n, 0, locale);
  // Record numbers are identifiers: no thousands separator ("#8990"), Persian digits in Farsi.
  const recordNo = (n: number) => (locale === 'fa' ? String(n).replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)]) : String(n));
  const total = plan.creates.reduce((n, e) => n + e.names.length, 0);
  const target = plan.creates[0]?.target;
  const oneTarget = !!target && plan.creates.every((e) => sameName(e.target, target));
  const updates = plan.creates.filter((e) => e.op === 'update').length;
  const onlyUpdates = updates > 0 && updates === plan.creates.length;
  const mixedOps = updates > 0 && !onlyUpdates;
  const title = mixedOps ? t('auto.confirmTitleBoth') : onlyUpdates ? (oneTarget
    ? t('auto.updateTitle', { count: total, n: num(total), table: erpLabel(target, locale) })
    : t('auto.updateTitleMany', { count: total, n: num(total) })) : oneTarget
    ? t('auto.confirmTitle', { count: total, n: num(total), table: erpLabel(target, locale) })
    : t('auto.confirmTitleMany', { count: total, n: num(total) });

  const groups = new Map<string, { entries: ConfirmEntry[] }>();
  for (const e of plan.creates) {
    const key = e.why === 'names' ? `${sourceKey(e)}|names` : `${sourceKey(e)}|${e.op ?? 'create'}|${triggerKey(e)}`;
    const g = groups.get(key);
    if (g) g.entries.push(e);
    else groups.set(key, { entries: [e] });
  }

  const noteText = (n: AutoNote, op: ConfirmEntry['op']): string =>
    n.k === 'finished' ? t('auto.noteFinished', { value: n.value || t('row.untitled') }) : t(n.k === 'no_option' ? (op === 'update' ? 'auto.noteNoOptionUpdate' : 'auto.noteNoOption') : 'auto.noteInactive', { field: erpLabel(n.field, locale), value: n.value });

  const out: ConfirmGroup[] = [...groups.values()].map(({ entries }) => {
    const first = entries[0];
    const src = first.source;
    const tableName = erpLabel(src.table, locale);
    const source = src.auto_no !== null
      ? t('auto.sourceNo', { table: tableName, no: recordNo(src.auto_no) })
      : t('auto.sourceName', { table: tableName, name: src.title || t('row.untitled') });
    const mixed = entries.some((e) => !sameName(e.target, first.target));
    const names = entries.flatMap((e) =>
      e.names.map((n) => (mixed ? t('auto.confirmIn', { name: n, table: erpLabel(e.target, locale) }) : n)));
    const notes = [...new Set(entries.flatMap((e) => e.notes.filter((n) => n.k !== 'finished').map((n) => noteText(n, e.op))))];
    const finished = [...new Set(entries.flatMap((e) => e.notes.filter((n) => n.k === 'finished').map((n) => noteText(n, e.op))))];
    let line: string;
    if (first.why === 'names') line = t('auto.confirmNames', { source });
    else {
      const v = first.trigger.value;
      const field = erpLabel(first.trigger.field, locale);
      const update = first.op === 'update';
      if (v === null) {
        line = t(`auto.${update ? 'update' : 'confirm'}${{ filled: 'Filled', changed: 'Changed', cleared: 'Cleared' }[first.trigger.on ?? 'changed']}`, { source, field });
      } else {
        const value = typeof v === 'boolean' ? t(v ? 'common.yes' : 'common.no') : fieldName(v, locale);
        line = t(update ? 'auto.updateReached' : 'auto.confirmReached', { source, field, value });
      }
    }
    return { line, names, notes, finished };
  });

  const sources = plan.creates.map((e) => e.source.table);
  const oneSource = sources.length > 0 && sources.every((s) => sameName(s, sources[0]));
  return {
    title,
    groups: out,
    footer: oneSource ? t('auto.noUndo', { table: erpLabel(sources[0], locale) }) : t('auto.noUndoMany'),
    button: mixedOps ? t('auto.confirmButtonBoth') : t(onlyUpdates ? 'auto.updateButton' : 'auto.confirmButton', { count: total, n: num(total) }),
  };
}

/** One line per table: the finished rows the rules left alone (D24). */
export function skippedLines(t: Tr, skipped: SkippedRows[], locale: Locale): string[] {
  const byTable = new Map<string, { target: SkippedRows['target']; names: string[] }>();
  for (const s of skipped) {
    const key = `${s.target.name_en}|${s.target.name_fa ?? ''}`;
    const g = byTable.get(key) ?? { target: s.target, names: [] };
    for (const n of s.names) { const name = n || t('row.untitled'); if (!g.names.includes(name)) g.names.push(name); }
    byTable.set(key, g);
  }
  return [...byTable.values()].map((g) => t('auto.skipped', { table: erpLabel(g.target, locale), names: g.names.join(locale === 'fa' ? '، ' : ', ') }));
}
