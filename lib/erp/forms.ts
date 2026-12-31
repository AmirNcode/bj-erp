// Pure helpers for ERP forms (FR-102 forms spec). No Next.js imports.
import { linkIdsFromValue, linkSaveValue } from '@/lib/erp/links';
import type { CellValue, ErpField, ErpForm, ErpRow, FormItem, LinkDelta, LinkValue, ShowWhen } from '@/lib/erp/types';

/** A link item's value is the `string[]` of chosen row ids (owner or reverse side alike). */
export type FormValues = Record<string, CellValue | null>;
type FieldItem = Extract<FormItem, { t: 'field' }>;

const READ_ONLY: ErpField['type'][] = ['lookup', 'rollup', 'formula', 'auto_number', 'created_at', 'created_by', 'updated_at', 'updated_by'];

/** Field items whose field is missing or retired are dropped; headings stay. */
export function visibleItems(form: ErpForm): FormItem[] {
  return form.items.filter((it) => {
    if (it.t === 'heading') return true;
    const f = form.fields.find((x) => x.id === it.field_id);
    return !!f && f.active;
  });
}

/** Types a "show only when" rule may not hide; same list as SQL `erp_form_can_hide`. Assignment persons neither. */
const NEVER_HIDDEN: ErpField['type'][] = ['link', 'names', 'province', 'city', ...READ_ONLY];
export const canHaveRule = (f: ErpField): boolean => !NEVER_HIDDEN.includes(f.type) && !f.config?.assign;
/** Fields a rule may look at. */
export const canBeController = (f: ErpField): boolean => f.active && (f.type === 'checkbox' || f.type === 'single_select');

/**
 * The item's rule while it works, else null. A broken one (controller retired, retyped, off the form or ruled
 * itself; no chosen option left; the field may no longer be hidden) counts as no rule: the item always shows.
 * Same rule as SQL `erp_form_rules`; both run tests/fixtures/erp-form-visibility-cases.json.
 */
export function workingRule(form: Pick<ErpForm, 'items' | 'fields'>, it: FormItem): ShowWhen | null {
  if (it.t !== 'field' || !it.show_when) return null;
  const w = it.show_when;
  const f = form.fields.find((x) => x.id === it.field_id);
  const c = form.fields.find((x) => x.id === w.field_id);
  if (!f || !c || !f.active || !c.active || c.id === f.id || !canHaveRule(f)) return null;
  if (!form.items.some((x) => x.t === 'field' && x.field_id === c.id && !x.show_when)) return null;
  if (c.type === 'checkbox') return w.values === true ? w : null;
  if (c.type !== 'single_select' || !Array.isArray(w.values)) return null;
  const chosen = w.values;
  return (c.config?.options ?? []).some((o) => o.active && chosen.includes(o.id)) ? w : null;
}

/** Fields on the form that these values hide. */
export function hiddenIds(form: ErpForm, values: FormValues): Set<string> {
  const out = new Set<string>();
  for (const it of form.items) {
    const w = workingRule(form, it);
    if (!w || it.t !== 'field') continue;
    const v = values[w.field_id];
    if (w.values === true ? v !== true : !(typeof v === 'string' && w.values.includes(v))) out.add(it.field_id);
  }
  return out;
}

/** `visibleItems` without the ones these values hide. */
export function shownItems(form: ErpForm, values: FormValues): FormItem[] {
  const hidden = hiddenIds(form, values);
  return visibleItems(form).filter((it) => it.t !== 'field' || !hidden.has(it.field_id));
}

export function isInputItem(field: ErpField, canAssign: boolean): boolean {
  if (READ_ONLY.includes(field.type)) return false;
  if (field.config?.assign && !canAssign) return false;
  return true;
}

export function isEmptyValue(v: CellValue | null | undefined): boolean {
  return v === undefined || v === null || v === '' || v === false || (Array.isArray(v) && v.length === 0);
}

/** Field ids (form order) of required items on screen still empty; same rules as SQL `erp_form_missing`. */
export function missingRequired(form: ErpForm, values: FormValues): string[] {
  const out: string[] = [];
  for (const it of shownItems(form, values)) {
    if (it.t !== 'field' || !it.required) continue;
    const f = form.fields.find((x) => x.id === it.field_id);
    if (!f || READ_ONLY.includes(f.type) || f.config?.assign) continue;
    if (isEmptyValue(values[it.field_id])) out.push(it.field_id);
  }
  return out;
}

/** Initial values of an update form. */
export function rowValues(form: ErpForm, row: ErpRow): FormValues {
  const out: FormValues = {};
  for (const it of form.items) {
    if (it.t !== 'field') continue;
    const f = form.fields.find((x) => x.id === it.field_id);
    if (!f) continue;
    if (f.type === 'link') out[f.id] = linkIdsFromValue(row.computed?.[f.id] as LinkValue | undefined);
    else if (row.cells[f.id] !== undefined) out[f.id] = row.cells[f.id];
  }
  return out;
}

export const sameValue = (a: unknown, b: unknown) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

/** Only input items whose value changed. Cleared = `null`. For a create form pass `before = {}`. */
export function changedCells(
  form: ErpForm, before: FormValues, after: FormValues, canAssign: boolean,
): Record<string, CellValue | LinkDelta | null> {
  const out: Record<string, CellValue | LinkDelta | null> = {};
  for (const it of form.items) {
    if (it.t !== 'field') continue;
    const f = form.fields.find((x) => x.id === it.field_id);
    if (!f || !isInputItem(f, canAssign)) continue;
    if (f.type === 'link') {
      const b = (before[f.id] as string[] | null | undefined) ?? [];
      const a = (after[f.id] as string[] | null | undefined) ?? [];
      const v = linkSaveValue(f, b, a);
      if (Array.isArray(v) ? sameValue(v, b) : v.added.length === 0 && v.removed.length === 0) continue;
      out[f.id] = v;
      continue;
    }
    if (sameValue(before[f.id], after[f.id]) || (isEmptyValue(before[f.id]) && isEmptyValue(after[f.id]))) continue;
    out[f.id] = isEmptyValue(after[f.id]) ? null : (after[f.id] as CellValue);
  }
  return out;
}

/** Starting values of a new row: the `default` of every active input item that has one. */
export function defaultValues(form: ErpForm, canAssign: boolean): FormValues {
  const out: FormValues = {};
  for (const it of visibleItems(form)) {
    if (it.t !== 'field') continue;
    const f = form.fields.find((x) => x.id === it.field_id);
    if (!f || !isInputItem(f, canAssign)) continue;
    const d = f.config?.default;
    if (d === undefined || d === null || isEmptyValue(d as CellValue)) continue;
    out[f.id] = Array.isArray(d) ? [...d] : d;
  }
  return out;
}

/**
 * Cells of a new row: what the person filled in, plus an explicit `null` for every defaulted item left empty
 * (so a cleared default is not filled in again by the database).
 */
export function createCells(
  form: ErpForm, values: FormValues, canAssign: boolean,
): Record<string, CellValue | LinkDelta | null> {
  const out = changedCells(form, {}, values, canAssign);
  for (const id of Object.keys(defaultValues(form, canAssign))) {
    if (isEmptyValue(values[id]) && !(id in out)) out[id] = null;
  }
  return out;
}

export function itemLabel(item: FieldItem, field: ErpField, locale: 'fa' | 'en'): string {
  if (locale === 'fa') return item.label_fa || field.name_fa || field.name_en;
  return item.label_en || field.name_en;
}

export function itemHelp(item: FieldItem, locale: 'fa' | 'en'): string | null {
  return (locale === 'fa' ? item.help_fa : item.help_en || item.help_fa) || null;
}

export function moveItem(items: FormItem[], from: number, to: number): FormItem[] {
  const out = [...items];
  if (from === to || from < 0 || to < 0 || from >= items.length || to >= items.length) return out;
  const [m] = out.splice(from, 1);
  out.splice(to, 0, m);
  return out;
}
