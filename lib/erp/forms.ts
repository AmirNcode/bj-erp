// Pure helpers for ERP forms (FR-102 forms spec). No Next.js imports.
import { linkIdsFromValue, linkSaveValue } from '@/lib/erp/links';
import type { CellValue, ErpField, ErpForm, ErpRow, FormItem, LinkDelta, LinkValue } from '@/lib/erp/types';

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

export function isInputItem(field: ErpField, canAssign: boolean): boolean {
  if (READ_ONLY.includes(field.type)) return false;
  if (field.config?.assign && !canAssign) return false;
  return true;
}

export function isEmptyValue(v: CellValue | null | undefined): boolean {
  return v === undefined || v === null || v === '' || v === false || (Array.isArray(v) && v.length === 0);
}

/** Field ids (form order) of required visible items still empty; same rules as SQL `erp_form_missing`. */
export function missingRequired(form: ErpForm, values: FormValues): string[] {
  const out: string[] = [];
  for (const it of visibleItems(form)) {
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

const same = (a: unknown, b: unknown) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

/**
 * Values after the row was reloaded: the fresh row's values plus only what the person edited
 * (fields where `values` differs from the old `before`). Untouched fields take the new row's value,
 * so a later save never sends a stale copy of someone else's change.
 */
export function rebaseValues(oldBefore: FormValues, values: FormValues, newBefore: FormValues): FormValues {
  const out: FormValues = { ...newBefore };
  for (const k of new Set([...Object.keys(oldBefore), ...Object.keys(values)])) {
    if (same(values[k], oldBefore[k])) continue;
    if (values[k] === undefined) delete out[k];
    else out[k] = values[k];
  }
  return out;
}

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
      if (Array.isArray(v) ? same(v, b) : v.added.length === 0 && v.removed.length === 0) continue;
      out[f.id] = v;
      continue;
    }
    if (same(before[f.id], after[f.id])) continue;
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
