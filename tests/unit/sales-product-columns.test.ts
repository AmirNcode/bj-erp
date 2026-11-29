import { describe, expect, it } from 'vitest';
import { buildProductSave, fitDefault, knownColumns, matchColumn, rowProblems, type ProductRow } from '@/lib/sales/productColumns';
import type { FieldDef } from '@/lib/sales/types';

const lib: FieldDef[] = [
  { id: '1', entity: 'item', key: 'x_material', label_fa: 'جنس', label_en: 'Material', type: 'select', options: ['CS', 'SS'], position: 1, show_in_list: false, active: true },
  { id: '2', entity: 'item', key: 'x_old', label_fa: 'قدیمی', label_en: 'Old', type: 'text', options: [], position: 2, show_in_list: false, active: false },
  { id: '3', entity: 'rfp', key: 'x_ref', label_fa: 'مرجع', label_en: 'Ref', type: 'text', options: [], position: 1, show_in_list: false, active: true },
];
const names: Record<string, string[]> = { size: ['Size', 'سایز'], rating: ['Rating'], qty: ['Qty', 'تعداد'], unit: ['Unit'] };
const known = knownColumns(lib, (k) => names[k]);
const row = (p: Partial<Extract<ProductRow, { kind: 'new' }>>): ProductRow =>
  ({ uid: p.uid ?? 'u', kind: 'new', name: '', type: 'text', value: null, list: '', ...p });

describe('matchColumn', () => {
  it('finds built-ins and active item columns by either name, ignoring case and spaces', () => {
    expect(matchColumn('  size ', known)?.key).toBe('size');
    expect(matchColumn('تعداد', known)?.type).toBe('number');
    expect(matchColumn('material', known)?.key).toBe('x_material');
    expect(matchColumn('جنس', known)?.key).toBe('x_material');
  });
  it('skips retired item columns and record fields', () => {
    expect(matchColumn('Old', known)).toBeNull();
    expect(matchColumn('Ref', known)).toBeNull();
    expect(matchColumn('', known)).toBeNull();
  });
});

describe('rowProblems', () => {
  it('flags a nameless row, a List with no values and a column already in the table', () => {
    const rows: ProductRow[] = [
      { uid: 'a', kind: 'old', field: 'size', default: null },
      row({ uid: 'b', name: ' ' }),
      row({ uid: 'c', name: 'Grade', type: 'select', list: ' , ' }),
      row({ uid: 'd', name: 'SIZE' }),
      row({ uid: 'e', name: 'Coating' }),
      row({ uid: 'f', name: 'coating ' }),
    ];
    const p = rowProblems(rows, known);
    expect(p.get('a')).toBeUndefined();
    expect(p.get('b')).toBe('name');
    expect(p.get('c')).toBe('values');
    expect(p.get('d')).toBe('duplicate');
    expect(p.get('e')).toBeUndefined();
    expect(p.get('f')).toBe('duplicate');
  });
});

describe('buildProductSave', () => {
  it('keeps old rows, reuses matched columns and creates the rest with new:<i>', () => {
    const rows: ProductRow[] = [
      { uid: 'a', kind: 'old', field: 'unit', default: '' },
      row({ uid: 'b', name: 'Qty', value: 4 }),
      row({ uid: 'c', name: 'Grade', type: 'select', list: 'A105, F316 ، A105' }),
      row({ uid: 'd', name: ' Coating  type ', type: 'text', value: 'Epoxy' }),
    ];
    expect(buildProductSave(rows, known)).toEqual({
      fields: [
        { field: 'unit', default: null },
        { field: 'qty', default: 4 },
        { field: 'new:0', default: 'A105' },
        { field: 'new:1', default: 'Epoxy' },
      ],
      columns: [
        { label_fa: 'Grade', label_en: 'Grade', type: 'select', options: ['A105', 'F316'] },
        { label_fa: 'Coating type', label_en: 'Coating type', type: 'text', options: [] },
      ],
    });
  });
});

describe('fitDefault (a value typed before the name matched)', () => {
  it('drops a value of the wrong type for the matched column', () => {
    const qty = matchColumn('Qty', known)!;
    const size = matchColumn('Size', known)!;
    const material = matchColumn('Material', known)!;
    expect(fitDefault('Epoxy', qty)).toBeNull();
    expect(fitDefault(4, qty)).toBe(4);
    expect(fitDefault(5, size)).toBeNull();
    expect(fitDefault('SS', material)).toBe('SS');
    expect(fitDefault('Brass', material)).toBeNull();
  });
  it('is applied by buildProductSave', () => {
    expect(buildProductSave([row({ name: 'qty', value: 'Epoxy' })], known).fields).toEqual([{ field: 'qty', default: null }]);
  });
});
