// Pure rules of the automation form (FR-105 §5.1, §5.2): what can fill what, and the checks that give instant feedback.
// Mirrors SQL `private.erp_automation_check` except A17 / A18 (rules watching each other, defaults), which only the server can judge.
import { parseCellInput, type CellRaw } from '@/lib/erp/cellInput';
import type { AutoFill, AutoKind, AutoMoment, AutoSource, AutomationInput, AutoTrigger, CellValue, ErpField, ErpReason, FieldType } from '@/lib/erp/types';

const TEXT_TYPES: FieldType[] = ['text', 'long_text', 'email', 'url', 'phone'];
/** Fields a rule never writes. */
const NOT_WRITABLE: FieldType[] = ['auto_number', 'lookup', 'rollup', 'formula', 'names', 'created_at', 'created_by', 'updated_at', 'updated_by'];
/** Fields a rule never copies from. */
const NOT_COPYABLE: FieldType[] = ['lookup', 'rollup', 'formula', 'names', 'created_at', 'created_by', 'updated_at', 'updated_by'];

/** Fields a rule can't wait for: they are never part of a save (D22). */
const NOT_WATCHABLE: FieldType[] = ['auto_number', 'lookup', 'rollup', 'formula', 'created_at', 'created_by', 'updated_at', 'updated_by'];
export const MOMENTS: AutoMoment[] = ['filled', 'changed', 'cleared'];

export const isWatchable = (f: ErpField): boolean => f.active && !NOT_WATCHABLE.includes(f.type);
export const isMoment = (v: AutoTrigger['values']): v is AutoMoment => typeof v === 'string';

/** What a newly picked trigger field starts with. */
export const firstTriggerValues = (f: ErpField | undefined): AutoTrigger['values'] =>
  !f || f.type === 'single_select' ? [] : f.type === 'checkbox' ? true : 'filled';

export const isWritableTarget = (f: ErpField): boolean => f.active && !NOT_WRITABLE.includes(f.type);

const isMany = (f: ErpField): boolean => (f.type === 'person' || f.type === 'link') && !!f.config?.multiple;

/** Can this source field's value be copied into `target`? (§5.2: same type; any text type or auto-number into text / long text; links to the same table.) */
function copies(target: ErpField, src: ErpField): boolean {
  if (src.id === target.id || !src.active || NOT_COPYABLE.includes(src.type) || !isWritableTarget(target)) return false;
  if (target.type === 'text' || target.type === 'long_text') {
    if (!(TEXT_TYPES.includes(src.type) || src.type === 'auto_number')) return false;
  } else if (src.type !== target.type) return false;
  if (target.type === 'link') {
    if (!src.config?.target_table_id || src.config.target_table_id !== target.config?.target_table_id) return false;
  }
  if (isMany(src) && !isMany(target)) return false;
  return true;
}

/** Fields of the source table that can be copied into `target` (the "A field of this row" list). */
export function compatibleSources(target: ErpField, sourceFields: ErpField[]): ErpField[] {
  return sourceFields.filter((f) => copies(target, f));
}

export function emptyAutomation(tableId: string, kind: AutoKind): AutomationInput {
  return {
    table_id: tableId, kind, name_en: '', name_fa: null,
    trigger: { field_id: '', values: [] },
    action: kind === 'create' ? { names_field_id: null, fills: [] } : { fills: [] },
    ask: true,
  };
}

/** An amount goes with its currency field, a city with its province: such fields are kept up to date together. */
const keepGroup = (f: ErpField): string =>
  (f.type === 'money' ? f.config?.currency_field_id : f.type === 'city' ? f.config?.province_field_id : undefined) ?? f.id;

/** Can this line be kept up to date? Only a copy (a field, or the name) can follow its source. */
export const canKeep = (fill: AutoFill): boolean =>
  fill.from.some((s) => s.t === 'field' || s.t === 'name') && !fill.from.some((s) => s.t === 'actor' || s.t === 'today');

/** Replaces one line; its Keep up to date also moves the currency / province / amount lines that go with it, and drops when it can't apply. */
export function setFillLine(fills: AutoFill[], i: number, next: AutoFill, target: ErpField[]): AutoFill[] {
  const group = (x: AutoFill) => { const f = target.find((t) => t.id === x.field_id); return f ? keepGroup(f) : x.field_id; };
  const keep = !!next.keep && canKeep(next);
  return fills.map((x, j) => {
    const line = j === i ? next : x;
    if (j !== i && group(x) !== group(next)) return x;
    const plain: AutoFill = { field_id: line.field_id, from: line.from };
    return keep && canKeep(line) ? { ...plain, keep: true } : plain;
  });
}

const empty = (v: CellValue | null | undefined): boolean =>
  v === undefined || v === null || v === '' || (Array.isArray(v) && v.length === 0);

/** Does a fixed value pass the target field's own editor rules? (`erp_cell`; people and cities are checked by the server.) */
function fixedOk(f: ErpField, v: CellValue): boolean {
  if (f.type === 'link') return false;
  if (f.type === 'checkbox') return typeof v === 'boolean';
  if (empty(v)) return false;
  const live = new Set((f.config?.options ?? []).filter((o) => o.active).map((o) => o.id));
  if (f.type === 'single_select') return typeof v === 'string' && live.has(v);
  if (f.type === 'multi_select') return Array.isArray(v) && (v as unknown[]).every((x) => typeof x === 'string' && live.has(x));
  const raw: CellRaw = typeof v === 'number' ? String(v) : (v as CellRaw);
  const r = parseCellInput(f, raw);
  return !('error' in r) && r.value !== null;
}

function sourceOk(target: ErpField, s: AutoSource, sourceFields: ErpField[], isCreate: boolean): boolean {
  switch (s.t) {
    case 'field': {
      const src = sourceFields.find((f) => f.id === s.field_id);
      return !!src && copies(target, src);
    }
    case 'fixed': return fixedOk(target, s.value);
    case 'actor': return target.type === 'person';
    case 'today': return target.type === 'date';
    case 'name': return isCreate && target.type === 'text';
  }
}

/**
 * Instant checks. Keys: `name_en`, `trigger`, `target`, `link`, `names`, `fills`, `fill.<target field id>`.
 * `target` = the target table's fields (create and update rules; `null` until a table is picked). A fill rule writes into `source`.
 */
export function validateAutomation(
  a: AutomationInput, source: ErpField[], target: ErpField[] | null,
): Partial<Record<string, ErpReason>> {
  const out: Partial<Record<string, ErpReason>> = {};
  const name = (a.name_en ?? '').trim();
  if (!name) out.name_en = 'name_required';
  else if (name.length > 80 || (a.name_fa ?? '').trim().length > 80) out.name_en = 'too_long';

  const tf = source.find((f) => f.id === a.trigger.field_id);
  if (!tf || !isWatchable(tf)) out.trigger = 'rule_trigger';
  else if (tf.type === 'checkbox') {
    if (typeof a.trigger.values !== 'boolean') out.trigger = 'rule_trigger';
  } else if (!isMoment(a.trigger.values)) {
    const live = new Set((tf.config?.options ?? []).filter((o) => o.active).map((o) => o.id));
    const vs = a.trigger.values;
    if (tf.type !== 'single_select' || !Array.isArray(vs) || vs.length === 0 || vs.some((v) => !live.has(v))) out.trigger = 'rule_trigger';
  }

  const isCreate = a.kind === 'create';
  if (isCreate && tf && !out.trigger && a.trigger.values === 'filled' && !empty(tf.config?.default)) out.trigger = 'rule_default';
  const toTarget = a.kind !== 'fill';
  const act = a.action;
  let writeTo: ErpField[] | null = source;
  if (toTarget) {
    writeTo = target;
    if (!act.target_table_id || !target) out.target = 'rule_link';
    else {
      const link = target.find((f) => f.id === act.link_field_id);
      const back = link ? source.find((f) => f.id === link.config?.reverse_field_id) : undefined;
      if (!link || !link.active || link.type !== 'link' || link.config?.target_table_id !== a.table_id || !back || !back.active) {
        out.link = 'rule_link';
      } else if (isCreate && act.names_field_id && !back.config?.multiple) out.link = 'rule_link_single';
    }
    if (isCreate && act.names_field_id) {
      const nf = source.find((f) => f.id === act.names_field_id);
      if (!nf || !nf.active || nf.type !== 'names') out.names = 'rule_trigger';
    }
  }

  if (!isCreate && act.fills.length === 0) out.fills = 'rule_empty';
  if (writeTo) {
    const targetOf = (id: string) => writeTo.find((f) => f.id === id);
    const filled = new Map<string, AutoFill>();
    for (const fill of act.fills) {
      const key = `fill.${fill.field_id}`;
      const f = targetOf(fill.field_id);
      if (toTarget && fill.field_id === act.link_field_id) {
        out.link = 'rule_link';
        continue;
      }
      if (!f || !isWritableTarget(f) || filled.has(fill.field_id)
        || fill.from.length === 0 || (fill.from.length > 1 && !(f.type === 'person' && f.config?.multiple))
        || fill.from.some((s) => !sourceOk(f, s, source, isCreate))) {
        out[key] = 'rule_fill';
      }
      filled.set(fill.field_id, fill);
    }
    for (const fill of act.fills) {
      const f = targetOf(fill.field_id);
      if (!f || out[`fill.${fill.field_id}`]) continue;
      if (f.type === 'money') {
        const cur = f.config?.currency_field_id;
        const copied = fill.from.filter((s): s is Extract<AutoSource, { t: 'field' }> => s.t === 'field');
        for (const s of copied) {
          const src = source.find((x) => x.id === s.field_id);
          const srcCur = src?.config?.currency_field_id;
          const ok = !!cur && !!srcCur && filled.get(cur)?.from.some((x) => x.t === 'field' && x.field_id === srcCur);
          if (!ok) out[`fill.${fill.field_id}`] = 'rule_money';
        }
      }
      if (f.type === 'city' && f.config?.province_field_id && !filled.has(f.config.province_field_id)) {
        out[`fill.${fill.field_id}`] = 'rule_fill';
      }
      if (fill.keep && !out[`fill.${fill.field_id}`]) {
        const split = act.fills.some((x) => {
          const g = targetOf(x.field_id);
          return !!g && keepGroup(g) === keepGroup(f) && !x.keep;
        });
        if (!isCreate || !canKeep(fill) || split) out[`fill.${fill.field_id}`] = 'rule_keep';
      }
    }
  }
  return out;
}
