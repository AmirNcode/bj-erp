// Pure rules of the automation form (FR-105 §5.1, §5.2): what can fill what, and the checks that give instant feedback.
// Mirrors SQL `private.erp_automation_check` except A17 / A18 (rules watching each other, defaults), which only the server can judge.
import { parseCellInput, type CellRaw } from '@/lib/erp/cellInput';
import type { AutoFill, AutoSource, AutomationInput, CellValue, ErpField, ErpReason, FieldType } from '@/lib/erp/types';

const TEXT_TYPES: FieldType[] = ['text', 'long_text', 'email', 'url', 'phone'];
/** Fields a rule never writes. */
const NOT_WRITABLE: FieldType[] = ['auto_number', 'lookup', 'rollup', 'formula', 'names', 'created_at', 'created_by', 'updated_at', 'updated_by'];
/** Fields a rule never copies from. */
const NOT_COPYABLE: FieldType[] = ['lookup', 'rollup', 'formula', 'names', 'created_at', 'created_by', 'updated_at', 'updated_by'];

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

export function emptyAutomation(tableId: string, kind: 'create' | 'fill'): AutomationInput {
  return {
    table_id: tableId, kind, name_en: '', name_fa: null,
    trigger: { field_id: '', values: [] },
    action: kind === 'create' ? { names_field_id: null, fills: [] } : { fills: [] },
    ask: true,
  };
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
 * Instant checks. Keys: `name_en`, `trigger`, `target`, `link`, `names`, `fill.<target field id>`.
 * `target` = the target table's fields (create rules; `null` until a table is picked). A fill rule writes into `source`.
 */
export function validateAutomation(
  a: AutomationInput, source: ErpField[], target: ErpField[] | null,
): Partial<Record<string, ErpReason>> {
  const out: Partial<Record<string, ErpReason>> = {};
  const name = (a.name_en ?? '').trim();
  if (!name) out.name_en = 'name_required';
  else if (name.length > 80 || (a.name_fa ?? '').trim().length > 80) out.name_en = 'too_long';

  const tf = source.find((f) => f.id === a.trigger.field_id);
  if (!tf || !tf.active || (tf.type !== 'single_select' && tf.type !== 'checkbox')) out.trigger = 'rule_trigger';
  else if (tf.type === 'checkbox') {
    if (typeof a.trigger.values !== 'boolean') out.trigger = 'rule_trigger';
  } else {
    const live = new Set((tf.config?.options ?? []).filter((o) => o.active).map((o) => o.id));
    const vs = a.trigger.values;
    if (!Array.isArray(vs) || vs.length === 0 || vs.some((v) => !live.has(v))) out.trigger = 'rule_trigger';
  }

  const isCreate = a.kind === 'create';
  const act = a.action;
  let writeTo: ErpField[] | null = source;
  if (isCreate) {
    writeTo = target;
    if (!act.target_table_id || !target) out.target = 'rule_link';
    else {
      const link = target.find((f) => f.id === act.link_field_id);
      const back = link ? source.find((f) => f.id === link.config?.reverse_field_id) : undefined;
      if (!link || !link.active || link.type !== 'link' || link.config?.target_table_id !== a.table_id || !back || !back.active) {
        out.link = 'rule_link';
      } else if (act.names_field_id && !back.config?.multiple) out.link = 'rule_link_single';
    }
    if (act.names_field_id) {
      const nf = source.find((f) => f.id === act.names_field_id);
      if (!nf || !nf.active || nf.type !== 'names') out.names = 'rule_trigger';
    }
  }

  if (writeTo) {
    const targetOf = (id: string) => writeTo.find((f) => f.id === id);
    const filled = new Map<string, AutoFill>();
    for (const fill of act.fills) {
      const key = `fill.${fill.field_id}`;
      const f = targetOf(fill.field_id);
      if (isCreate && fill.field_id === act.link_field_id) {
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
    }
  }
  return out;
}
