/**
 * Settings › Fields edit mode (FR-100): the draft rows the table edits and the diff sent to
 * `app_sales_save_fields`. Pure; the UI keeps the drafts in state.
 */

import { formatFieldOptions, parseFieldOptions } from './fieldOptions';
import type { FieldDef, FieldRowInput, FieldType } from './types';

export type DraftRow = {
  id: string | null;
  tempId: string;
  key: string | null;
  label_fa: string;
  label_en: string;
  type: FieldType;
  values: string;
  show_in_list: boolean;
  active: boolean;
  used: boolean;
};

let counter = 0;

export function draftFromDef(d: FieldDef): DraftRow {
  return {
    id: d.id,
    tempId: d.id,
    key: d.key,
    label_fa: d.label_fa,
    label_en: d.label_en,
    type: d.type,
    values: formatFieldOptions(d.options, 'comma'),
    show_in_list: d.show_in_list,
    active: d.active,
    used: !!d.used,
  };
}

export function emptyDraft(): DraftRow {
  counter += 1;
  return {
    id: null, tempId: `new-${counter}`, key: null, label_fa: '', label_en: '', type: 'text',
    values: '', show_in_list: false, active: true, used: false,
  };
}

/** A new row with nothing typed in its names or values: ignored on save. */
export function isBlank(r: DraftRow): boolean {
  return r.id === null && !r.label_fa.trim() && !r.label_en.trim() && !r.values.trim();
}

export function changedRows(drafts: DraftRow[], defs: FieldDef[]): { rows: FieldRowInput[]; index: number[] } {
  const byId = new Map(defs.map((d) => [d.id, d]));
  const rows: FieldRowInput[] = [];
  const index: number[] = [];
  drafts.forEach((r, i) => {
    if (r.id === null) {
      if (isBlank(r)) return;
      const row: FieldRowInput = {
        id: null, label_fa: r.label_fa.trim(), label_en: r.label_en.trim(), type: r.type,
        show_in_list: r.show_in_list, active: r.active,
      };
      if (r.type === 'select') row.options = parseFieldOptions(r.values, 'comma');
      rows.push(row);
      index.push(i);
      return;
    }
    const d = byId.get(r.id);
    if (!d) return;
    const row: FieldRowInput = { id: r.id };
    let changed = false;
    if (r.label_fa.trim() !== d.label_fa.trim()) { row.label_fa = r.label_fa.trim(); changed = true; }
    if (r.label_en.trim() !== d.label_en.trim()) { row.label_en = r.label_en.trim(); changed = true; }
    if (r.type !== d.type) { row.type = r.type; changed = true; }
    if (r.show_in_list !== d.show_in_list) { row.show_in_list = r.show_in_list; changed = true; }
    if (r.active !== d.active) { row.active = r.active; changed = true; }
    const valuesChanged = r.values !== formatFieldOptions(d.options, 'comma');
    if (r.type === 'select' && (valuesChanged || r.type !== d.type)) {
      row.options = parseFieldOptions(r.values, 'comma');
      changed = true;
    }
    if (changed) {
      rows.push(row);
      index.push(i);
    }
  });
  return { rows, index };
}
