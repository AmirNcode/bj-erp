/**
 * Excel export / import of the Record fields table (FR-100). Pure; the UI reads and writes
 * the sheet with `lib/sales/xlsx.ts`.
 */

import { BUILTIN_RECORD_FIELDS } from './builtinFields';
import { formatFieldOptions, parseFieldOptions } from './fieldOptions';
import type { FieldDef, FieldRowInput, FieldType } from './types';
import type { Cell } from './xlsx';

export const FIELD_COLUMNS = ['key', 'label_fa', 'label_en', 'type', 'values', 'show_in_list', 'active', 'builtin'] as const;
export type FieldColumn = (typeof FIELD_COLUMNS)[number];
export type Lang = 'fa' | 'en';

export type FieldIoLabels = {
  builtin: Record<string, { fa: string; en: string }>;
  headers: Record<Lang, Record<FieldColumn, string>>;
  types: Record<Lang, Record<FieldType, string>>;
};

export const YES_NO: Record<Lang, { yes: string; no: string }> = {
  fa: { yes: 'بله', no: 'خیر' },
  en: { yes: 'Yes', no: 'No' },
};
const YES = new Set(['yes', 'بله', '1', 'true']);
const NO = new Set(['no', 'خیر', '0', 'false']);

export type FieldImportError =
  | 'ambiguous' | 'badType' | 'badYesNo' | 'noName' | 'duplicateInFile'
  | 'typeInUse' | 'valuesRequired' | 'noHeader' | 'tooManyRows';
export type FieldImportItem = {
  row: number;
  kind: 'new' | 'update' | 'unchanged' | 'builtin' | 'error';
  input?: FieldRowInput;
  error?: FieldImportError;
};

const MAX_ROWS = 500;
const BUILTIN_KEYS = new Set(BUILTIN_RECORD_FIELDS.map((b) => b.key));

/** Twin of SQL `private.sales_name_key`: Arabic ي/ك → ی/ک, no ZWNJ, trimmed, one space, lower case. */
export function fieldNameKey(s: string): string {
  return s
    .replace(/ي/g, 'ی')
    .replace(/ك/g, 'ک')
    .replace(/‌/g, '')
    .trim()
    .replace(/\s+/g, ' ')
    .toLowerCase();
}

const text = (c: Cell | undefined) => String(c ?? '').trim();
const yesNo = (lang: Lang, v: boolean) => (v ? YES_NO[lang].yes : YES_NO[lang].no);

export function exportRows(defs: FieldDef[], labels: FieldIoLabels, lang: Lang): Cell[][] {
  const out: Cell[][] = [FIELD_COLUMNS.map((c) => labels.headers[lang][c])];
  for (const b of BUILTIN_RECORD_FIELDS) {
    const l = labels.builtin[b.key];
    out.push([b.key, l?.fa ?? '', l?.en ?? '', labels.types[lang][b.type], '', yesNo(lang, b.list), yesNo(lang, true), yesNo(lang, true)]);
  }
  for (const d of [...defs].filter((x) => x.entity === 'rfp').sort((a, b) => a.position - b.position)) {
    out.push([
      d.key, d.label_fa, d.label_en, labels.types[lang][d.type],
      d.type === 'select' ? formatFieldOptions(d.options, 'comma') : '',
      yesNo(lang, d.show_in_list), yesNo(lang, d.active), yesNo(lang, false),
    ]);
  }
  return out;
}

type Parsed = { item: FieldImportItem; defId?: string; names: string[] };

export function parseFieldSheet(
  rows: Cell[][],
  defs: FieldDef[],
  labels: FieldIoLabels,
): { items: FieldImportItem[]; counts: Record<FieldImportItem['kind'], number>; fileError?: 'noHeader' | 'tooManyRows' } {
  const counts: Record<FieldImportItem['kind'], number> = { new: 0, update: 0, unchanged: 0, builtin: 0, error: 0 };
  const rfp = defs.filter((d) => d.entity === 'rfp');

  // Header: each cell matched against either language's header text.
  const col: Partial<Record<FieldColumn, number>> = {};
  (rows[0] ?? []).forEach((cell, i) => {
    const t = text(cell).toLowerCase();
    if (!t) return;
    for (const c of FIELD_COLUMNS) {
      if (col[c] !== undefined) continue;
      if (labels.headers.fa[c].toLowerCase() === t || labels.headers.en[c].toLowerCase() === t) col[c] = i;
    }
  });
  if (col.label_fa === undefined && col.label_en === undefined) return { items: [], counts, fileError: 'noHeader' };

  const data: { row: number; cells: Cell[] }[] = [];
  rows.slice(1).forEach((cells, i) => {
    if (cells.some((c) => text(c) !== '')) data.push({ row: i + 2, cells });
  });
  if (data.length > MAX_ROWS) return { items: [], counts, fileError: 'tooManyRows' };

  const typeByName = new Map<string, FieldType>();
  for (const lang of ['fa', 'en'] as const) {
    for (const [t, name] of Object.entries(labels.types[lang])) typeByName.set(name.trim().toLowerCase(), t as FieldType);
  }
  const readBool = (s: string): boolean | undefined => {
    const v = s.toLowerCase();
    return YES.has(v) ? true : NO.has(v) ? false : undefined;
  };

  const parsed: Parsed[] = data.map(({ row, cells }) => {
    const get = (c: FieldColumn) => (col[c] === undefined ? '' : text(cells[col[c]!]));
    const err = (error: FieldImportError, names: string[] = [], defId?: string): Parsed => ({ item: { row, kind: 'error', error }, names, defId });
    const key = get('key');
    const fa = get('label_fa');
    const en = get('label_en');
    const names = [fieldNameKey(fa), fieldNameKey(en)].filter(Boolean);

    if (readBool(get('builtin')) === true || BUILTIN_KEYS.has(key)) return { item: { row, kind: 'builtin' }, names: [] };

    // A key from another server (e.g. a file exported from the test stack) names no field
    // here: fall back to the names, so the row updates a same-named field or adds a new one.
    let def: FieldDef | undefined = key ? rfp.find((d) => d.key === key) : undefined;
    if (!def) {
      if (!names.length) return err('noName');
      const hits = (active: boolean) =>
        rfp.filter((d) => d.active === active && [d.label_fa, d.label_en].some((n) => names.includes(fieldNameKey(n))));
      let found = hits(true);
      if (!found.length) found = hits(false);
      if (found.length > 1) return err('ambiguous', names);
      def = found[0];
    }

    const typeCell = get('type');
    let type: FieldType | undefined;
    if (typeCell) {
      type = typeByName.get(typeCell.toLowerCase());
      if (!type) return err('badType', names, def?.id);
    }
    const showCell = get('show_in_list');
    const activeCell = get('active');
    const show = showCell ? readBool(showCell) : undefined;
    const active = activeCell ? readBool(activeCell) : undefined;
    if ((showCell && show === undefined) || (activeCell && active === undefined)) return err('badYesNo', names, def?.id);
    const valuesCell = get('values');

    if (def) {
      const input: FieldRowInput = { id: def.id };
      let changed = false;
      if (fa && fa !== def.label_fa.trim()) { input.label_fa = fa; changed = true; }
      if (en && en !== def.label_en.trim()) { input.label_en = en; changed = true; }
      const typeChanged = !!type && type !== def.type;
      if (typeChanged) {
        if (def.used) return err('typeInUse', names, def.id);
        input.type = type;
        changed = true;
      }
      if (show !== undefined && show !== def.show_in_list) { input.show_in_list = show; changed = true; }
      if (active !== undefined && active !== def.active) { input.active = active; changed = true; }
      const merged = type ?? def.type;
      if (merged === 'select') {
        const same = valuesCell === formatFieldOptions(def.options, 'comma');
        if (typeChanged || (valuesCell && !same)) {
          const opts = valuesCell ? parseFieldOptions(valuesCell, 'comma') : def.options;
          if (typeChanged || opts.join('\n') !== def.options.join('\n')) {
            input.options = opts;
            changed = true;
          }
        }
        const finalOpts = input.options ?? def.options;
        if (!finalOpts.length) return err('valuesRequired', names, def.id);
      }
      return { item: { row, kind: changed ? 'update' : 'unchanged', input: changed ? input : undefined }, defId: def.id, names };
    }

    const merged = type ?? 'text';
    const input: FieldRowInput = { id: null, type: merged, show_in_list: show ?? false, active: active ?? true };
    if (fa) input.label_fa = fa;
    if (en) input.label_en = en;
    if (merged === 'select') {
      const opts = parseFieldOptions(valuesCell, 'comma');
      if (!opts.length) return err('valuesRequired', names);
      input.options = opts;
    }
    return { item: { row, kind: 'new', input }, names };
  });

  // The same def matched twice, or the same new name twice.
  const dupe = new Set<number>();
  const byDef = new Map<string, number[]>();
  const byName = new Map<string, number[]>();
  parsed.forEach((p, i) => {
    if (p.item.kind === 'builtin') return;
    if (p.defId) byDef.set(p.defId, [...(byDef.get(p.defId) ?? []), i]);
    else if (p.item.kind === 'new') for (const n of new Set(p.names)) byName.set(n, [...(byName.get(n) ?? []), i]);
  });
  for (const list of [...byDef.values(), ...byName.values()]) if (list.length > 1) list.forEach((i) => dupe.add(i));

  const items = parsed.map((p, i) => (dupe.has(i) ? ({ row: p.item.row, kind: 'error', error: 'duplicateInFile' } as FieldImportItem) : p.item));
  for (const it of items) counts[it.kind] += 1;
  return { items, counts };
}

/** Rows to write that leave a field inactive: new fields marked inactive, or fields the file switches off. */
export function inactiveWrites(writes: FieldImportItem[]): FieldImportItem[] {
  return writes.filter((i) => i.input?.active === false);
}

/** The writes without the inactive ones: a new inactive field is dropped, an update keeps its other changes. */
export function withoutInactive(writes: FieldImportItem[]): FieldImportItem[] {
  return writes.flatMap((i) => {
    if (i.input?.active !== false) return [i];
    if (i.kind === 'new') return [];
    const rest: FieldRowInput = { ...i.input };
    delete rest.active;
    return Object.keys(rest).length > 1 ? [{ ...i, input: rest }] : [];
  });
}
