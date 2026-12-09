import { describe, expect, it } from 'vitest';
import fixture from '@/tests/fixtures/erp-formula-cases.json';
import {
  asValueField, checkFormula, formulaText, parseFormula, previewFormula, READABLE_TYPES, tehranToday,
} from '@/lib/erp/formula';
import { formulaErrorText } from '@/lib/erp/formulaErrors';
import type { ErpCurrency, ErpField, ErpRow, FormulaNode } from '@/lib/erp/types';

const mk = (name: string, type: ErpField['type'], config: ErpField['config'] = {}, over: Partial<ErpField> = {}): ErpField => ({
  id: `f-${name}`, table_id: 't', type, name_fa: name, name_en: name, config, position: 0, active: true, ...over,
});

type FxField = { name: string; type: ErpField['type']; config?: { decimals?: number; currency?: string; show_rial?: boolean } };
const fxFields: ErpField[] = (fixture.fields as FxField[]).map((f) =>
  mk(f.name, f.type, {
    ...(f.config?.decimals !== undefined ? { decimals: f.config.decimals } : {}),
    ...(f.config?.show_rial ? { show_rial: true } : {}),
    ...(f.config?.currency ? { currency_field_id: `f-${f.config.currency}` } : {}),
  }));
const rename = (n: unknown): unknown => {
  if (Array.isArray(n)) return n.map(rename);
  if (n && typeof n === 'object') {
    return Object.fromEntries(Object.entries(n).map(([k, v]) => [k, k === 'f' && typeof v === 'string' ? `f-${v}` : rename(v)]));
  }
  return n;
};

describe('fixture', () => {
  for (const c of fixture.cases as { name: string; ast: unknown; error?: string; expect?: { kind: string; currency: string | null } }[]) {
    it(c.name, () => {
      const r = checkFormula(rename(c.ast) as FormulaNode, fxFields);
      if (c.error) {
        expect(r.ok).toBe(false);
        expect(!r.ok && r.code).toBe(c.error);
      } else {
        expect(r.ok).toBe(true);
        if (r.ok) {
          expect(r.kind).toBe(c.expect!.kind);
          expect(r.currencyFieldId).toBe(c.expect!.currency ? `f-${c.expect!.currency}` : null);
        }
      }
    });
  }
});

const parse = (text: string, fields: ErpField[] = fxFields) => parseFormula(text, fields);
const ast = (text: string, fields: ErpField[] = fxFields) => {
  const r = parse(text, fields);
  if (!r.ok) throw new Error(`${r.code} ${JSON.stringify(r)}`);
  return r.ast;
};

describe('parser', () => {
  it('parse_precedence', () => {
    expect(ast('1+2*3')).toEqual({ op: '+', a: { n: '1' }, b: { op: '*', a: { n: '2' }, b: { n: '3' } } });
    expect(ast('(1+2)*3')).toEqual({ op: '*', a: { op: '+', a: { n: '1' }, b: { n: '2' } }, b: { n: '3' } });
    expect(ast('-2*3')).toEqual({ op: '*', a: { neg: { n: '2' } }, b: { n: '3' } });
    expect(ast('--1')).toEqual({ neg: { neg: { n: '1' } } });
    expect(ast('8/2/2')).toEqual({ op: '/', a: { op: '/', a: { n: '8' }, b: { n: '2' } }, b: { n: '2' } });
  });

  it('parse_farsi', () => {
    const fa = [mk('تعداد', 'number'), mk('قیمت واحد', 'number'), mk('Qty', 'number')];
    expect(ast('{تعداد} × {قیمت واحد}', fa)).toEqual({ op: '*', a: { f: 'f-تعداد' }, b: { f: 'f-قیمت واحد' } });
    expect(ast('۱۲٫۵')).toEqual({ n: '12.5' });
    expect(ast('round({Qty}، 2)', fa)).toEqual({ fn: 'ROUND', args: [{ f: 'f-Qty' }, { n: '2' }] });
    expect(ast('۸ ÷ ۲ − ۱')).toEqual({ op: '-', a: { op: '/', a: { n: '8' }, b: { n: '2' } }, b: { n: '1' } });
  });

  it('parse_en_name', () => {
    const fs = [mk('تعداد', 'number', {}, { name_en: 'Item Count' })];
    expect(ast('{ item   COUNT }', fs)).toEqual({ f: 'f-تعداد' });
  });

  it('parse_escape', () => {
    const fs = [mk('a}b', 'number')];
    expect(ast('{a\\}b}', fs)).toEqual({ f: 'f-a}b' });
  });

  it('parse_errors', () => {
    expect(parse('{Qty')).toMatchObject({ ok: false, code: 'syntax', detail: 'unclosed_brace', at: 0 });
    expect(parse('({Qty}')).toMatchObject({ code: 'syntax', detail: 'unclosed_paren', at: 0 });
    expect(parse('{Nope}')).toMatchObject({ code: 'unknown_field', args: ['Nope'] });
    expect(parse('FOO(1)')).toMatchObject({ code: 'unknown_function', args: ['FOO'] });
    expect(parse('1'.repeat(501))).toMatchObject({ code: 'too_long', args: ['text'] });
    expect(parse('1 +')).toMatchObject({ code: 'syntax', detail: 'missing_value', at: 2, near: '+' });
    expect(parse('1 $ 2')).toMatchObject({ code: 'syntax', detail: 'unexpected', at: 2 });
    const dup = [mk('A', 'number'), mk('a', 'number', {}, { id: 'x2' })];
    expect(parse('{A}', dup)).toMatchObject({ code: 'ambiguous_field', args: ['A'] });
  });
});

describe('checkFormula details', () => {
  const chk = (text: string, fields = fxFields, self?: string, selfName?: string) => {
    const r = checkFormula(ast(text, fields), fields, self, selfName);
    return r.ok ? r : { code: r.code, args: r.args };
  };
  it('check_details', () => {
    expect(chk('{Note} + 1')).toEqual({ code: 'bad_kind', args: ['field', 'Note', 'text'] });
    expect(chk('{Deadline} * 2')).toEqual({ code: 'bad_kind', args: ['*', 'date', 'number'] });
    expect(chk('-{Deadline}')).toEqual({ code: 'bad_kind', args: ['neg', 'date'] });
    expect(chk('{Unit price} + {Other price}')).toEqual({ code: 'currency_mismatch', args: ['Cur', 'Cur2'] });
    expect(chk('ROUND({Qty}, 9)')).toEqual({ code: 'bad_args', args: ['ROUND'] });
    expect(chk('{Qty} * {Unit price}')).toMatchObject({ ok: true, kind: 'money', reads: ['f-Qty', 'f-Unit price'] });
  });
  it('cycle', () => {
    const a = mk('A', 'formula', { kind: 'number', ast: { f: 'f-B' }, reads: ['f-B'] });
    const b = mk('B', 'formula', { kind: 'number', ast: { f: 'f-A' }, reads: ['f-A'] });
    expect(chk('{B}', [a, b], 'f-A')).toEqual({ code: 'cycle', args: ['A', 'B', 'A'] });
    expect(chk('{A}', [a, b], 'f-A')).toEqual({ code: 'cycle', args: ['A', 'A'] });
    expect(chk('{A}', [a, b], undefined, 'New')).toMatchObject({ ok: true });
  });
  it('chain', () => {
    const fs = [mk('N', 'number')];
    for (let i = 1; i <= 5; i++) {
      fs.push(mk(`F${i}`, 'formula', { kind: 'number', reads: [i === 1 ? 'f-N' : `f-F${i - 1}`] }));
    }
    const x = mk('X', 'formula', { kind: 'number', reads: [] });
    expect(chk('{F5} + 1', [...fs, x], 'f-X')).toEqual({ code: 'too_long', args: ['chain'] });
    expect(chk('{F4} + 1', [...fs, x], 'f-X')).toMatchObject({ ok: true });
  });
  it('expanded size (SQL erp_formula_expanded)', () => {
    const sumOf = (id: string, n: number): FormulaNode =>
      Array.from({ length: n - 1 }).reduce<FormulaNode>((acc) => ({ op: '+', a: acc, b: { f: id } }), { f: id });
    const qty = mk('Qty', 'number');
    const c1 = mk('C1', 'formula', { kind: 'number', ast: { f: 'f-Qty' }, reads: ['f-Qty'] });
    const c2 = mk('C2', 'formula', { kind: 'number', ast: sumOf('f-C1', 50), reads: ['f-C1'] });
    const fs = [qty, c1, c2];
    expect(checkFormula(sumOf('f-C2', 6), fs, 'f-new')).toMatchObject({ ok: true });            // 11 + 6 × 149 = 905
    expect(checkFormula(sumOf('f-C2', 7), fs, 'f-new')).toEqual({ ok: false, code: 'too_long', args: ['expanded'] });
    // a dependent: C3 = 6 × C2 is fine today; C1 growing by one node pushes it over
    const c3 = mk('C3', 'formula', { kind: 'number', ast: sumOf('f-C2', 6), reads: ['f-C2'] });
    expect(checkFormula({ op: '+', a: { f: 'f-Qty' }, b: { f: 'f-Qty' } }, [...fs, c3], 'f-C1'))
      .toEqual({ ok: false, code: 'too_long', args: ['expanded', 'C3'] });
    expect(checkFormula({ f: 'f-Qty' }, [...fs, c3], 'f-C1')).toMatchObject({ ok: true });
  });
  it('ROUND digits as SQL reads them (a whole number 0–4)', () => {
    expect(chk('ROUND({Qty}, 04)')).toMatchObject({ ok: true });
    expect(chk('ROUND({Qty}, 2.00)')).toMatchObject({ ok: true });
    expect(chk('ROUND({Qty}, 2.5)')).toEqual({ code: 'bad_args', args: ['ROUND'] });
    expect(chk('ROUND({Qty}, 05)')).toEqual({ code: 'bad_args', args: ['ROUND'] });
  });
  it('number literal over 20 digits', () => {
    expect(parse('123456789012345678901')).toMatchObject({ ok: false, code: 'too_long', args: ['number'], at: 0 });
    expect(parse('12345678901234567890')).toMatchObject({ ok: true });
  });
  it('bad_node and limits', () => {
    expect(checkFormula({ n: '1);drop' } as FormulaNode, fxFields)).toMatchObject({ code: 'bad_node' });
    expect(READABLE_TYPES).toContain('formula');
  });
});

describe('error_text', () => {
  const t = (k: string, v?: Record<string, string>) => `${k} ${JSON.stringify(v ?? {})}`;
  const flds = [...fxFields, mk('تعداد', 'number', {}, { name_en: 'Count' })];
  const say = (e: Parameters<typeof formulaErrorText>[1], locale = 'en') => formulaErrorText(t, e, flds, locale);
  it('each case has its own key', () => {
    const cases: [Parameters<typeof formulaErrorText>[1], string][] = [
      [{ code: 'syntax', args: [], detail: 'unclosed_brace', at: 0, near: '{Qty' }, 'err_syntax_unclosed_brace'],
      [{ code: 'syntax', args: [], detail: 'unclosed_paren', at: 0, near: '(' }, 'err_syntax_unclosed_paren'],
      [{ code: 'syntax', args: [], detail: 'missing_value', at: 2, near: '+' }, 'err_syntax_missing_value'],
      [{ code: 'syntax', args: [], detail: 'unexpected', at: 2, near: '$' }, 'err_syntax_unexpected'],
      [{ code: 'unknown_field', args: ['Nope'] }, 'err_unknown_field'],
      [{ code: 'ambiguous_field', args: ['Qty'] }, 'err_ambiguous_field'],
      [{ code: 'bad_kind', args: ['field', 'Note', 'text'] }, 'err_bad_kind_field'],
      [{ code: 'bad_kind', args: ['*', 'date', 'number'] }, 'err_bad_kind_op'],
      [{ code: 'bad_kind', args: ['neg', 'date'] }, 'err_bad_kind_neg'],
      [{ code: 'currency_mismatch', args: ['Cur', 'Cur2'] }, 'err_currency_mismatch'],
      [{ code: 'unknown_function', args: ['FOO'] }, 'err_unknown_function'],
      [{ code: 'bad_args', args: ['ROUND'] }, 'err_bad_args'],
      [{ code: 'too_long', args: ['nodes'] }, 'err_too_long_nodes'],
      [{ code: 'too_long', args: ['depth'] }, 'err_too_long_depth'],
      [{ code: 'too_long', args: ['chain'] }, 'err_too_long_chain'],
      [{ code: 'too_long', args: ['text'] }, 'err_too_long_text'],
      [{ code: 'too_long', args: ['expanded'] }, 'err_too_long_expanded'],
      [{ code: 'too_long', args: ['expanded', 'C3'] }, 'err_too_long_expanded_dep'],
      [{ code: 'too_long', args: ['number'] }, 'err_too_long_number'],
      [{ code: 'cycle', args: ['A', 'B', 'A'] }, 'err_cycle'],
      [{ code: 'bad_node', args: [] }, 'err_bad_node'],
    ];
    const seen = new Set<string>();
    for (const [e, key] of cases) {
      const s = say(e);
      expect(s).toContain(`formulas.${key} `);
      expect(s).not.toContain('errors.bad_formula');
      seen.add(s.split(' ')[0]);
    }
    expect(seen.size).toBe(cases.length);
    expect(say({ code: 'nonsense', args: [] })).toContain('errors.bad_formula');
    expect(say({ code: 'syntax', args: [] })).toContain('errors.bad_formula');
  });
  it('details', () => {
    expect(say({ code: 'syntax', args: [], detail: 'unclosed_brace', at: 0, near: '{Qty' }, 'fa')).toContain('"at":"۱"');
    expect(say({ code: 'syntax', args: [], detail: 'unclosed_brace', at: 0, near: '{Qty' }, 'en')).toContain('"at":"1"');
    expect(say({ code: 'unknown_field', args: ['تعداد'] }, 'en')).toContain('"name":"Count"');
    expect(say({ code: 'unknown_field', args: ['تعداد'] }, 'fa')).toContain('"name":"تعداد"');
    expect(say({ code: 'bad_kind', args: ['*', 'date', 'number'] })).toContain('"op":"×"');
    expect(say({ code: 'bad_kind', args: ['-', 'date', 'money'] })).toContain('"op":"−"');
    expect(say({ code: 'bad_args', args: ['ROUND'] })).toContain('formulas.usage_ROUND');
    expect(say({ code: 'cycle', args: ['A', 'B', 'A'] })).toContain('A → B → A');
  });
});

describe('formulaText', () => {
  const fs = [mk('a', 'number', {}, { name_en: 'Alpha' }), mk('b', 'number'), mk('c', 'number'), mk('d', 'date'), mk('x}y\\', 'number')];
  const A: FormulaNode = { f: 'f-a' };
  const B: FormulaNode = { f: 'f-b' };
  const C: FormulaNode = { f: 'f-c' };
  const op = (o: '+' | '-' | '*' | '/', a: FormulaNode, b: FormulaNode): FormulaNode => ({ op: o, a, b });
  const trees: FormulaNode[] = [
    op('-', A, op('-', B, C)), op('-', op('-', A, B), C), op('/', A, op('*', B, C)), op('*', op('+', A, B), C),
    op('+', A, op('*', B, C)), op('+', A, op('+', B, C)), { neg: { neg: A } }, { neg: op('+', A, B) },
    op('*', { neg: A }, B), op('-', A, { neg: B }), { neg: { n: '2.5' } }, { f: 'f-x}y\\' },
    { fn: 'TODAY', args: [] }, { fn: 'DAYS', args: [{ f: 'f-d' }] }, { fn: 'WORKDAYS', args: [{ f: 'f-d' }] },
    { fn: 'ROUND', args: [op('/', A, B), { n: '2' }] }, { fn: 'ABS', args: [{ neg: A }] },
    { fn: 'MIN', args: [A, B, op('+', C, { n: '1' })] }, { fn: 'MAX', args: [A, { fn: 'MIN', args: [B, C] }] },
    op('+', { f: 'f-d' }, op('*', A, { n: '3' })),
  ];
  it('text_roundtrip', () => {
    expect(trees).toHaveLength(20);
    for (const tr of trees) {
      for (const l of ['fa', 'en'] as const) {
        const text = formulaText(tr, fs, l);
        expect(parseFormula(text, fs), text).toEqual({ ok: true, ast: tr });
      }
    }
  });
  it('shapes', () => {
    expect(formulaText(op('-', A, op('-', B, C)), fs, 'fa')).toBe('{a} - ({b} - {c})');
    expect(formulaText(op('+', op('+', A, B), C), fs, 'fa')).toBe('{a} + {b} + {c}');
    expect(formulaText(A, fs, 'en')).toBe('{Alpha}');
    expect(formulaText({ f: 'gone' }, fs, 'fa')).toBe('{?}');
    expect(formulaText({ f: 'f-x}y\\' }, fs, 'fa')).toBe('{x\\}y\\\\}');
  });
});

describe('preview', () => {
  const qty = mk('Qty', 'number');
  const cur = mk('Cur', 'currency');
  const price = mk('Unit price', 'money', { currency_field_id: 'f-Cur' });
  const dl = mk('Deadline', 'date');
  const fs = [qty, cur, price, dl];
  const eur = { id: 'eur', decimals: 2 } as ErpCurrency;
  const row = (cells: ErpRow['cells']): ErpRow => ({
    id: 'r', version: 1, auto_no: null, cells, created_at: '', created_by: null, updated_at: '', updated_by: null,
  });
  const run = (text: string, cells: ErpRow['cells'], decimals = 0, fields = fs) =>
    previewFormula(ast(text, fields), row(cells), fields, [eur], '2026-12-08', decimals);

  it('preview_line_total', () => {
    const c = { 'f-Cur': { c: 'eur', r: null }, 'f-Unit price': 33.335 };
    expect(run('{Qty} * {Unit price}', { ...c, 'f-Qty': 3 })).toBe(100.01);
    expect(run('{Qty} * {Unit price}', { ...c, 'f-Qty': 1 })).toBe(33.34);
    // no currency cell: the formula's own decimals
    expect(run('{Qty} * {Unit price}', { 'f-Unit price': 33.335, 'f-Qty': 1 }, 1)).toBe(33.3);
  });
  it('preview_negative_round', () => {
    expect(run('-0.005', {}, 2)).toBe(-0.01);
    expect(run('ROUND(-2.5, 0)', {})).toBe(-3);
  });
  it('preview_empty', () => expect(run('{Qty} * 2', {})).toBeNull());
  it('preview_div_zero', () => expect(run('{Qty} / 0', { 'f-Qty': 4 })).toBeNull());
  it('preview_days', () => expect(run('DAYS({Deadline})', { 'f-Deadline': '2026-12-05' })).toBe(-3));
  it('preview_date_plus', () => expect(run('{Deadline} + 1.5', { 'f-Deadline': '2026-12-05' })).toBe('2026-12-07'));
  it('preview_date_range', () => {
    expect(run('{Deadline} + 100000.4', { 'f-Deadline': '2026-12-05' })).toBe('2300-09-20');   // SQL: round first, then the 100000 cap
    expect(run('{Deadline} + 100000.5', { 'f-Deadline': '2026-12-05' })).toBeNull();
    expect(run('{Deadline} - 100000 - 100000 - 100000 - 100000 - 100000 - 100000 - 100000 - 100000', { 'f-Deadline': '2026-12-05' }))
      .toBeNull();                                                                               // before 0001-01-01
    expect(run('{Deadline} - 1', { 'f-Deadline': '0001-01-02' })).toBe('0001-01-01');
    expect(run('{Deadline} + 1', { 'f-Deadline': '9999-12-31' })).toBeNull();
  });
  it('preview_date_diff', () => expect(run('{Deadline} - TODAY()', { 'f-Deadline': '2026-12-10' })).toBe(2));
  it('preview_workdays', () => {
    expect(run('WORKDAYS({Deadline})', { 'f-Deadline': '2026-12-10' })).toBe('workdays');
    const inner = mk('Wd', 'formula', { kind: 'number', ast: ast('WORKDAYS({Deadline})'), reads: ['f-Deadline'] });
    expect(run('{Wd} + 1', {}, 0, [...fs, inner])).toBe('workdays');
  });
  it('preview_min_skips_empty', () => expect(run('MIN({Qty}, 5)', {})).toBe(5));
  it('preview_inner_formula_rounded', () => {
    const inner = mk('Half', 'formula', { kind: 'number', decimals: 0, ast: ast('{Qty} / 2'), reads: ['f-Qty'] });
    expect(run('{Half} * 10', { 'f-Qty': 5 }, 0, [...fs, inner])).toBe(30);
  });
});

describe('helpers', () => {
  it('as_value_field', () => {
    const f = mk('T', 'formula', { kind: 'money', currency_field_id: 'f-Cur', decimals: 2 });
    expect(asValueField(f)).toEqual({ ...f, type: 'money' });
    expect(asValueField(mk('T', 'formula', {})).type).toBe('number');
    const n = mk('N', 'number');
    expect(asValueField(n)).toBe(n);
  });
  it('tehran_today', () => {
    expect(tehranToday(new Date('2026-12-08T21:00:00Z'))).toBe('2026-12-09');
    expect(tehranToday(new Date('2026-12-08T12:00:00Z'))).toBe('2026-12-08');
  });
});
