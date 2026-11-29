/**
 * Product page (Products › add / edit): the columns-and-defaults table. Existing rows keep their
 * column key; a row typed with "Add column" either names an existing column (a built-in or an item
 * column of the library, matched by name in either language) and reuses it, or becomes a new item
 * column on Save. A new List column's values are typed comma-separated; the first is the default.
 */
import { parseFieldOptions } from './fieldOptions';
import type { FieldDef, FieldType, Product } from './types';

export type ProductDefault = Product['fields'][number]['default'];

export type ProductRow =
  | { uid: string; kind: 'old'; field: string; default: ProductDefault }
  | { uid: string; kind: 'new'; name: string; type: FieldType; value: ProductDefault; list: string };

/** A column the name of a typed row can point at. */
export type KnownColumn = { key: string; type: FieldType; names: string[]; options?: string[] };

/** The built-ins a product can default (not the item "type"); qty is a number, the rest text. */
export const PRODUCT_BUILTINS = ['size', 'rating', 'qty', 'unit'] as const;

export function knownColumns(library: FieldDef[], builtinName: (key: string) => string[]): KnownColumn[] {
  return [
    ...PRODUCT_BUILTINS.map((k) => ({ key: k, type: (k === 'qty' ? 'number' : 'text') as FieldType, names: builtinName(k) })),
    ...library.filter((d) => d.entity === 'item' && d.active).map((d) => ({ key: d.key, type: d.type, names: [d.label_fa, d.label_en], options: d.options })),
  ];
}

const norm = (s: string) => s.trim().replace(/\s+/g, ' ').toLocaleLowerCase();

export function matchColumn(name: string, known: KnownColumn[]): KnownColumn | null {
  const n = norm(name);
  if (!n) return null;
  return known.find((c) => c.names.some((x) => x && norm(x) === n)) ?? null;
}

export type RowProblem = 'name' | 'values' | 'duplicate';

/** What stops a typed row from saving, per row uid. */
export function rowProblems(rows: ProductRow[], known: KnownColumn[]): Map<string, RowProblem> {
  const out = new Map<string, RowProblem>();
  const seen = new Set<string>();
  for (const r of rows) {
    if (r.kind === 'old') { seen.add(`k:${r.field}`); continue; }
    if (!r.name.trim()) { out.set(r.uid, 'name'); continue; }
    const m = matchColumn(r.name, known);
    const id = m ? `k:${m.key}` : `n:${norm(r.name)}`;
    if (seen.has(id)) { out.set(r.uid, 'duplicate'); continue; }
    seen.add(id);
    if (!m && r.type === 'select' && parseFieldOptions(r.list, 'comma').length === 0) out.set(r.uid, 'values');
  }
  return out;
}

const clean = (v: ProductDefault): ProductDefault => (v === '' || v === undefined ? null : v);

/**
 * A typed row's value only if it fits the column its name matched (`sales_product_default` refuses
 * the rest): the value may have been typed under another type before the name matched.
 */
export function fitDefault(v: ProductDefault, c: KnownColumn): ProductDefault {
  const x = clean(v);
  if (x === null) return null;
  switch (c.type) {
    case 'number': return typeof x === 'number' ? x : null;
    case 'yes_no': return typeof x === 'boolean' ? x : null;
    case 'date': return typeof x === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(x) ? x : null;
    case 'select': return typeof x === 'string' && (c.options ?? []).includes(x) ? x : null;
    default: return typeof x === 'string' ? x : null;
  }
}

/** The save payload: product `fields` (new columns as `new:<i>`) and the columns to create first. */
export function buildProductSave(rows: ProductRow[], known: KnownColumn[]): {
  fields: { field: string; default: ProductDefault }[];
  columns: { label_fa: string; label_en: string; type: FieldType; options: string[] }[];
} {
  const columns: { label_fa: string; label_en: string; type: FieldType; options: string[] }[] = [];
  const fields = rows.map((r) => {
    if (r.kind === 'old') return { field: r.field, default: clean(r.default) };
    const m = matchColumn(r.name, known);
    if (m) return { field: m.key, default: fitDefault(r.value, m) };
    const name = r.name.trim().replace(/\s+/g, ' ');
    const options = r.type === 'select' ? parseFieldOptions(r.list, 'comma') : [];
    columns.push({ label_fa: name, label_en: name, type: r.type, options });
    return { field: `new:${columns.length - 1}`, default: r.type === 'select' ? options[0] ?? null : clean(r.value) };
  });
  return { fields, columns };
}
