// Pure helpers for sub-forms inside a link field (FR-102 g2). No Next.js imports.
import { createCells, defaultValues, isEmptyValue, missingRequired, type FormValues } from '@/lib/erp/forms';
import type { FillState } from '@/lib/erp/formClear';
import type { ErpError, ErpField, ErpForm, NewRowInput } from '@/lib/erp/types';

/** A new row typed into a link field's inline sub-form; `id` is a client id that also sits in the parent link value. */
export type NewRowDraft = { id: string; fieldId: string; formId: string; values: FormValues;
  /** Finished with Done once; until then the open sub-form shows no chip. */
  done?: boolean;
  /** Single link: the picked row ids this new row took the place of; they come back when it is removed or ignored. */
  replaced?: string[];
  /** FillState of the row (lib/erp/formClear.ts): fields the person changed, whose text does not parse, emptied by hiding. */
  touched?: string[]; invalid?: string[]; cleared?: string[] };

/** Key of a message about the whole sub-form in its `field id -> message` errors. */
export const DRAFT_ERROR = '_form';

export const MAX_NEW_ROWS = 20;

const ids = (v: FormValues[string] | undefined): string[] => (Array.isArray(v) ? (v as string[]) : []);

export function addDraft(
  values: FormValues, drafts: NewRowDraft[], field: ErpField, formId: string, newId: string, initial: FormValues = {}, cleared: string[] = [],
): { values: FormValues; drafts: NewRowDraft[] } {
  if (drafts.length >= MAX_NEW_ROWS) return { values, drafts };
  const draft: NewRowDraft = { id: newId, fieldId: field.id, formId, values: { ...initial }, ...(cleared.length ? { cleared } : {}) };
  if (field.config?.multiple !== true) {
    const earlier = drafts.filter((d) => d.fieldId === field.id);
    const replaced = ids(values[field.id]).flatMap((x) => {
      const d = earlier.find((e) => e.id === x);
      return d ? d.replaced ?? [] : [x];
    });
    return {
      values: { ...values, [field.id]: [newId] },
      drafts: [...drafts.filter((d) => d.fieldId !== field.id), replaced.length ? { ...draft, replaced } : draft],
    };
  }
  return { values: { ...values, [field.id]: [...ids(values[field.id]), newId] }, drafts: [...drafts, draft] };
}

/** A link value without one draft; the row it replaced (single link) takes its place again. */
const without = (value: string[], d: NewRowDraft): string[] => value.flatMap((x) => (x === d.id ? d.replaced ?? [] : [x]));

export function removeDraft(
  values: FormValues, drafts: NewRowDraft[], id: string,
): { values: FormValues; drafts: NewRowDraft[] } {
  const d = drafts.find((x) => x.id === id);
  const next = { ...values };
  if (d) next[d.fieldId] = without(ids(values[d.fieldId]), d);
  return { values: next, drafts: drafts.filter((x) => x.id !== id) };
}

export function mergePick(value: string[], draftIds: string[], picked: string[], multiple: boolean): string[] {
  if (!multiple) return picked.length ? [picked[0]] : value.filter((x) => draftIds.includes(x));
  const kept = value.filter((x) => draftIds.includes(x) || picked.includes(x));
  return [...kept, ...picked.filter((x) => !kept.includes(x))];
}

export function dropUnlinkedDrafts(drafts: NewRowDraft[], fieldId: string, value: string[]): NewRowDraft[] {
  return drafts.filter((d) => d.fieldId !== fieldId || value.includes(d.id));
}

/** The link values without the given drafts (empty sub-forms are never sent). */
export function withoutDrafts(values: FormValues, dropped: NewRowDraft[]): FormValues {
  const out = { ...values };
  for (const d of dropped) out[d.fieldId] = without(ids(out[d.fieldId]), d);
  return out;
}

/** A draft as the state the clearing rules work on, and back. */
export const draftFill = (d: NewRowDraft): FillState =>
  ({ before: {}, values: d.values, invalid: new Set(d.invalid), touched: new Set(d.touched), cleared: new Set(d.cleared) });
export const fillDraft = (d: NewRowDraft, s: FillState): NewRowDraft =>
  ({ ...d, values: s.values, invalid: [...s.invalid], touched: [...s.touched], cleared: [...s.cleared] });

/**
 * Entries = values the person added or cleared; values equal to the child form's defaults do not count, nor do
 * fields the form itself emptied by hiding them. Text that does not parse counts.
 */
export function draftHasEntries(d: NewRowDraft, sub?: ErpForm): boolean {
  const defaults = sub ? defaultValues(sub, sub.table.access === 'edit') : {};
  if (d.invalid?.length) return true;
  return Object.entries(d.values).some(([k, v]) => {
    if (d.cleared?.includes(k)) return false;
    if (k in defaults) return JSON.stringify(v ?? null) !== JSON.stringify(defaults[k]);
    return !isEmptyValue(v);
  });
}

export function draftMissing(sub: ErpForm, d: NewRowDraft): string[] {
  return missingRequired(sub, d.values);
}

/** `p_new` of a submit: drafts still linked in the parent value and whose child form shipped. */
export function newRowsPayload(
  form: ErpForm, values: FormValues, drafts: NewRowDraft[], build: boolean,
): NewRowInput[] {
  const out: NewRowInput[] = [];
  for (const d of drafts) {
    if (!ids(values[d.fieldId]).includes(d.id)) continue;
    const sub = form.subforms?.[d.formId];
    if (!sub) continue;
    out.push({
      id: d.id, form: d.formId, form_version: sub.version, field: d.fieldId,
      cells: createCells(sub, d.values, build || sub.table.access === 'edit'),
    });
  }
  return out;
}

/** Primary value as a label; '' when empty (caller falls back to the "New row" copy). */
export function draftLabel(sub: ErpForm, d: NewRowDraft): string {
  const v = d.values[sub.table.primary_field_id];
  if (typeof v === 'string') return v.trim();
  if (typeof v === 'number') return String(v);
  return '';
}

export function errorTarget(e: ErpError): { newRow: string | null; fieldId: string | null } {
  return { newRow: e.new_row ?? null, fieldId: e.field_id ?? null };
}
