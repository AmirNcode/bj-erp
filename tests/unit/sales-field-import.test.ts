import { describe, expect, it } from 'vitest';
import { BUILTIN_RECORD_FIELDS } from '@/lib/sales/builtinFields';
import {
  exportRows, FIELD_COLUMNS, fieldNameKey, inactiveWrites, parseFieldSheet, withoutInactive, type FieldColumn, type FieldIoLabels,
} from '@/lib/sales/fieldImport';
import type { Cell } from '@/lib/sales/xlsx';
import type { FieldDef, FieldType } from '@/lib/sales/types';

const faH: Record<FieldColumn, string> = {
  key: 'کلید', label_fa: 'نام فارسی', label_en: 'نام انگلیسی', type: 'نوع', values: 'مقادیر',
  show_in_list: 'نمایش در فهرست', active: 'فعال', builtin: 'ثابت',
};
const enH: Record<FieldColumn, string> = {
  key: 'Key', label_fa: 'Farsi name', label_en: 'English name', type: 'Type', values: 'Values',
  show_in_list: 'Show in list', active: 'Active', builtin: 'Built-in',
};
const labels: FieldIoLabels = {
  builtin: Object.fromEntries(BUILTIN_RECORD_FIELDS.map((b) => [b.key, { fa: `ف-${b.key}`, en: `en-${b.key}` }])),
  headers: { fa: faH, en: enH },
  types: {
    fa: { text: 'متن', number: 'عدد', date: 'تاریخ', select: 'فهرست', yes_no: 'بله/خیر' },
    en: { text: 'Text', number: 'Number', date: 'Date', select: 'List', yes_no: 'Yes/No' },
  },
};

const def = (id: string, over: Partial<FieldDef> = {}): FieldDef => ({
  id, entity: 'rfp', key: `x_${id}`, label_fa: `فیلد ${id}`, label_en: `Field ${id}`, type: 'text', options: [],
  position: Number(id), show_in_list: false, active: true, ...over,
});
const defs: FieldDef[] = [
  def('1'), def('2', { type: 'select', options: ['1,000 bar', 'x'], show_in_list: true }),
  def('3', { active: false, used: true, type: 'number' }),
];

const sheet = (headers: FieldColumn[], ...rows: Cell[][]): Cell[][] => [headers.map((h) => enH[h]), ...rows];

describe('fieldNameKey', () => {
  it('folds like SQL sales_name_key', () => {
    expect(fieldNameKey('  Inquiry   Type ')).toBe(fieldNameKey('inquiry type'));
    expect(fieldNameKey('كيف')).toBe(fieldNameKey('کیف'));
    expect(fieldNameKey('a‌b')).toBe('ab');
    expect(fieldNameKey('Inquiry-Type')).not.toBe(fieldNameKey('Inquiry Type'));
  });
});

describe('parseFieldSheet', () => {
  it('reads fa and en headers', () => {
    const en = parseFieldSheet([['Key', 'English name'], ['x_1', 'Renamed']], defs, labels);
    const fa = parseFieldSheet([['کلید', 'نام انگلیسی'], ['x_1', 'Renamed']], defs, labels);
    expect(en.items[0]).toMatchObject({ row: 2, kind: 'update', input: { id: '1', label_en: 'Renamed' } });
    expect(fa.items[0].kind).toBe('update');
  });

  it('no name column = noHeader', () => {
    expect(parseFieldSheet([['Foo', 'Bar'], ['a', 'b']], defs, labels).fileError).toBe('noHeader');
  });

  it('built-in by key and by flag', () => {
    const r = parseFieldSheet(sheet(['key', 'label_en', 'builtin'], ['title', 'x', ''], ['', 'Whatever', 'Yes']), defs, labels);
    expect(r.items.map((i) => i.kind)).toEqual(['builtin', 'builtin']);
  });

  it('unknown key (file from another server) falls back to the name', () => {
    const r = parseFieldSheet(
      sheet(['key', 'label_fa', 'label_en'], ['x_nope', 'تازه', 'Fresh'], ['x_other', '', 'Field 1'], ['x_gone', '', '']),
      defs, labels,
    );
    expect(r.items[0]).toMatchObject({ kind: 'new', input: { id: null, label_fa: 'تازه', label_en: 'Fresh' } });
    expect(r.items[1]).toMatchObject({ kind: 'unchanged' });
    expect(r.items[2]).toMatchObject({ kind: 'error', error: 'noName' });
  });

  it('name match prefers the active def; two active = ambiguous', () => {
    const both = [
      def('1', { label_en: 'Same', label_fa: 'الف' }), def('2', { label_en: 'Other', label_fa: 'ب' }),
      def('5', { label_en: 'same', label_fa: 'zz', active: false }),
    ];
    const r = parseFieldSheet(sheet(['label_en', 'show_in_list'], ['Same', 'yes']), both, labels);
    expect(r.items[0].input?.id).toBe('1');
    const amb = parseFieldSheet(sheet(['label_fa', 'label_en'], ['ب', 'Same']), both, labels);
    expect(amb.items[0]).toMatchObject({ kind: 'error', error: 'ambiguous' });
  });

  it('new row defaults and blank cell keeps existing', () => {
    const r = parseFieldSheet(sheet(['key', 'label_fa', 'label_en', 'type'], ['', 'تازه', '', ''], ['x_1', '', '', '']), defs, labels);
    expect(r.items[0]).toMatchObject({ kind: 'new', input: { id: null, label_fa: 'تازه', type: 'text', show_in_list: false, active: true } });
    expect(r.items[1].kind).toBe('unchanged');
  });

  it('same new name twice = duplicateInFile on both', () => {
    const r = parseFieldSheet(sheet(['label_en'], ['Brand new'], ['  brand NEW']), defs, labels);
    expect(r.items.map((i) => i.error)).toEqual(['duplicateInFile', 'duplicateInFile']);
  });

  it('type change on a used def = typeInUse; bad cells', () => {
    const r = parseFieldSheet(sheet(['key', 'label_en', 'type'], ['x_3', '', 'Text'], ['x_1', '', 'wat']), defs, labels);
    expect(r.items[0].error).toBe('typeInUse');
    expect(r.items[1].error).toBe('badType');
    const y = parseFieldSheet(sheet(['key', 'label_en', 'active'], ['x_1', '', 'maybe']), defs, labels);
    expect(y.items[0].error).toBe('badYesNo');
  });

  it('List without values', () => {
    const r = parseFieldSheet(sheet(['label_en', 'type'], ['Pick', 'List']), defs, labels);
    expect(r.items[0].error).toBe('valuesRequired');
  });

  it.each(['fa', 'en'] as const)('roundtrip %s', (lang) => {
    const rows = exportRows(defs, labels, lang);
    expect(rows[0]).toEqual(FIELD_COLUMNS.map((c) => labels.headers[lang][c]));
    expect(rows).toHaveLength(1 + 36 + defs.length);
    const r = parseFieldSheet(rows, defs, labels);
    expect(r.counts).toEqual({ new: 0, update: 0, unchanged: defs.length, builtin: 36, error: 0 });
  });

  it('type names exist for every type', () => {
    const t: FieldType[] = ['text', 'number', 'date', 'select', 'yes_no'];
    expect(t.every((x) => labels.types.fa[x] && labels.types.en[x])).toBe(true);
  });
});

describe('inactive rows (confirm before import)', () => {
  const r = parseFieldSheet(
    sheet(['key', 'label_en', 'active'],
      ['', 'New on', 'Yes'], ['', 'New off', 'No'], ['x_1', 'Renamed', 'No'], ['x_2', '', 'No'], ['x_3', 'Back on', 'Yes']),
    defs, labels,
  );
  const writes = r.items.filter((i) => i.kind === 'new' || i.kind === 'update');

  it('lists new inactive fields and fields the file switches off', () => {
    expect(inactiveWrites(writes).map((i) => i.row)).toEqual([3, 4, 5]);
  });

  it('skipping drops new inactive rows and only the switch-off of updates', () => {
    const kept = withoutInactive(writes);
    expect(kept.map((i) => i.row)).toEqual([2, 4, 6]);
    expect(kept[1].input).toEqual({ id: '1', label_en: 'Renamed' });
    expect(kept[2].input).toMatchObject({ id: '3', active: true });
  });
});
