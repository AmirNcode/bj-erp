// ERP formulas (FR-102 formulas round): parser, checker, canonical text and browser preview.
// Pure: no Next / React imports. SQL (`private.erp_formula_check`) is the authority; the checker mirrors its
// rules and check order so the builder shows the same sentence before and after saving.
// Spec: docs/specs/2026-12-08-erp-formulas-design.md · plan: docs/plans/2026-12-08-erp-formulas.md (Task 3).

import { erpNameKey } from '@/lib/erp/fieldForm';
import { erpDay, erpLabel } from '@/lib/erp/format';
import type {
  ErpCurrency, ErpField, ErpRow, FieldType, FormulaFn, FormulaKind, FormulaNode,
} from '@/lib/erp/types';

export const READABLE_TYPES: FieldType[] = [
  'number', 'money', 'date', 'auto_number', 'formula', 'percent', 'duration', 'rating', 'created_at', 'updated_at',
];

/** `args` = what SQL puts in `names[1…]`. */
export type FormulaError = { code: string; args: string[]; at?: number; detail?: string; near?: string };
export type FormulaFail = { ok: false } & FormulaError;

const FUNCTIONS: FormulaFn[] = ['TODAY', 'DAYS', 'WORKDAYS', 'ROUND', 'ABS', 'MIN', 'MAX'];
const MAX_TEXT = 500;
const MAX_NODES = 100;
const MAX_DEPTH = 20;
const MAX_CHAIN = 5;
const MAX_EXPANDED = 1000;
const MAX_NUMBER = 20;
const NUMBER_RE = /^[0-9]+(\.[0-9]+)?$/;

const fail = (code: string, args: string[] = [], extra: Partial<FormulaError> = {}): FormulaFail =>
  ({ ok: false, code, args, ...extra });

// ───────────────────────── parser ─────────────────────────

type Tok =
  | { t: 'num'; v: string; at: number }
  | { t: 'name'; v: string; at: number }
  | { t: 'ident'; v: string; at: number }
  | { t: 'op'; v: '+' | '-' | '*' | '/'; at: number }
  | { t: '(' | ')' | ','; at: number }
  | { t: 'unclosed'; at: number }
  | { t: 'bad'; at: number }
  | { t: 'end'; at: number };

function digitOf(ch: string): string | null {
  if (ch >= '0' && ch <= '9') return ch;
  const c = ch.charCodeAt(0);
  if (c >= 0x06f0 && c <= 0x06f9) return String(c - 0x06f0);
  if (c >= 0x0660 && c <= 0x0669) return String(c - 0x0660);
  return null;
}

function tokenize(text: string): Tok[] {
  const out: Tok[] = [];
  let i = 0;
  while (i < text.length) {
    const ch = text[i];
    if (/\s/.test(ch) || ch === '‌' || ch === '‏' || ch === '‎') { i++; continue; }
    const d = digitOf(ch);
    if (d !== null) {
      const at = i;
      let v = '';
      while (i < text.length && digitOf(text[i]) !== null) v += digitOf(text[i++]);
      if ((text[i] === '.' || text[i] === '٫') && i + 1 < text.length && digitOf(text[i + 1]) !== null) {
        v += '.';
        i++;
        while (i < text.length && digitOf(text[i]) !== null) v += digitOf(text[i++]);
      }
      out.push({ t: 'num', v, at });
      continue;
    }
    if (ch === '{') {
      const at = i;
      let name = '';
      let closed = false;
      i++;
      while (i < text.length) {
        const c = text[i];
        if (c === '\\' && (text[i + 1] === '}' || text[i + 1] === '{' || text[i + 1] === '\\')) {
          name += text[i + 1];
          i += 2;
        } else if (c === '}') {
          closed = true;
          i++;
          break;
        } else {
          name += c;
          i++;
        }
      }
      out.push(closed ? { t: 'name', v: name, at } : { t: 'unclosed', at });
      continue;
    }
    if (ch === '+') out.push({ t: 'op', v: '+', at: i });
    else if (ch === '-' || ch === '−') out.push({ t: 'op', v: '-', at: i });
    else if (ch === '*' || ch === '×') out.push({ t: 'op', v: '*', at: i });
    else if (ch === '/' || ch === '÷') out.push({ t: 'op', v: '/', at: i });
    else if (ch === '(' || ch === ')') out.push({ t: ch, at: i });
    else if (ch === ',' || ch === '،') out.push({ t: ',', at: i });
    else if (/\p{L}/u.test(ch) || ch === '_') {
      const at = i;
      let v = '';
      while (i < text.length && /[\p{L}\p{N}_]/u.test(text[i])) v += text[i++];
      out.push({ t: 'ident', v, at });
      continue;
    } else out.push({ t: 'bad', at: i });
    i++;
  }
  out.push({ t: 'end', at: text.length });
  return out;
}

class ParseStop {
  constructor(readonly err: FormulaFail) {}
}

export function parseFormula(
  text: string, fields: ErpField[],
): { ok: true; ast: FormulaNode } | FormulaFail {
  if (text.length > MAX_TEXT) return fail('too_long', ['text']);
  const toks = tokenize(text);
  let p = 0;
  const near = (at: number) => text.slice(at, at + 12);
  const syntax = (detail: string, at: number) =>
    new ParseStop(fail('syntax', [], { at, detail, near: near(at) }));
  const active = fields.filter((f) => f.active);

  const resolve = (name: string): string => {
    const key = erpNameKey(name);
    const hits = active.filter((f) => (f.name_fa && erpNameKey(f.name_fa) === key) || erpNameKey(f.name_en) === key);
    if (hits.length === 0) throw new ParseStop(fail('unknown_field', [name]));
    if (hits.length > 1) throw new ParseStop(fail('ambiguous_field', [name]));
    return hits[0].id;
  };

  /** `prev` = index of the operator / `(` / `,` that needs a value here (-1 at the start). */
  const missingOrUnexpected = (tok: Tok, prev: number): ParseStop => {
    if (tok.t === 'unclosed') return syntax('unclosed_brace', tok.at);
    const valueless = tok.t === 'end' || tok.t === ')' || tok.t === ',' || (tok.t === 'op' && tok.v !== '-');
    if (valueless && prev >= 0) return syntax('missing_value', prev);
    if (tok.t === 'end') return syntax('missing_value', 0);
    return syntax('unexpected', tok.at);
  };

  const expr = (prev: number): FormulaNode => {
    let left = term(prev);
    while (toks[p].t === 'op' && (toks[p] as { v: string }).v !== '*' && (toks[p] as { v: string }).v !== '/') {
      const o = toks[p++] as Extract<Tok, { t: 'op' }>;
      left = { op: o.v, a: left, b: term(o.at) };
    }
    return left;
  };
  const term = (prev: number): FormulaNode => {
    let left = unary(prev);
    while (toks[p].t === 'op' && ((toks[p] as { v: string }).v === '*' || (toks[p] as { v: string }).v === '/')) {
      const o = toks[p++] as Extract<Tok, { t: 'op' }>;
      left = { op: o.v, a: left, b: unary(o.at) };
    }
    return left;
  };
  const unary = (prev: number): FormulaNode => {
    const tok = toks[p];
    if (tok.t === 'op' && tok.v === '-') {
      p++;
      return { neg: unary(tok.at) };
    }
    return primary(prev);
  };
  const primary = (prev: number): FormulaNode => {
    const tok = toks[p];
    if (tok.t === 'num') {
      if (tok.v.length > MAX_NUMBER) throw new ParseStop(fail('too_long', ['number'], { at: tok.at }));
      p++;
      return { n: tok.v };
    }
    if (tok.t === 'name') {
      p++;
      return { f: resolve(tok.v) };
    }
    if (tok.t === '(') {
      p++;
      const inner = expr(tok.at);
      if (toks[p].t !== ')') throw syntax('unclosed_paren', tok.at);
      p++;
      return inner;
    }
    if (tok.t === 'ident') {
      const open = toks[p + 1];
      if (open.t !== '(') throw syntax('unexpected', tok.at);
      const fn = tok.v.toUpperCase();
      if (!FUNCTIONS.includes(fn as FormulaFn)) throw new ParseStop(fail('unknown_function', [tok.v]));
      p += 2;
      const args: FormulaNode[] = [];
      if (toks[p].t !== ')') {
        args.push(expr(open.at));
        while (toks[p].t === ',') {
          const comma = toks[p].at;
          p++;
          args.push(expr(comma));
        }
      }
      if (toks[p].t !== ')') throw syntax('unclosed_paren', open.at);
      p++;
      return { fn: fn as FormulaFn, args };
    }
    throw missingOrUnexpected(tok, prev);
  };

  try {
    const ast = expr(-1);
    const rest = toks[p];
    if (rest.t !== 'end') throw rest.t === 'unclosed' ? syntax('unclosed_brace', rest.at) : syntax('unexpected', rest.at);
    return { ok: true, ast };
  } catch (e) {
    if (e instanceof ParseStop) return e.err;
    throw e;
  }
}

// ───────────────────────── checker ─────────────────────────

type K = { k: FormulaKind; c: string | null };
class CheckStop {
  constructor(readonly err: FormulaFail) {}
}

const isObj = (x: unknown): x is Record<string, unknown> => typeof x === 'object' && x !== null && !Array.isArray(x);
const sameKeys = (o: Record<string, unknown>, keys: string[]) => {
  const have = Object.keys(o);
  return have.length === keys.length && keys.every((k) => k in o);
};

/** Shape walk. Returns the node count; null = bad shape. Tracks depth through `box`. */
function shapeWalk(node: unknown, depth: number, box: { nodes: number; depth: number }): boolean {
  if (depth > 400) { box.depth = depth; return true; }          // too deep to walk: reported as too_long
  if (!isObj(node)) return false;
  box.nodes++;
  if (depth > box.depth) box.depth = depth;
  if ('n' in node) return sameKeys(node, ['n']) && typeof node.n === 'string' && node.n.length <= 20 && NUMBER_RE.test(node.n);
  if ('f' in node) return sameKeys(node, ['f']) && typeof node.f === 'string';
  if ('op' in node) {
    return sameKeys(node, ['op', 'a', 'b']) && ['+', '-', '*', '/'].includes(node.op as string)
      && shapeWalk(node.a, depth + 1, box) && shapeWalk(node.b, depth + 1, box);
  }
  if ('neg' in node) return sameKeys(node, ['neg']) && shapeWalk(node.neg, depth + 1, box);
  if ('fn' in node) {
    return sameKeys(node, ['fn', 'args']) && typeof node.fn === 'string' && Array.isArray(node.args)
      && node.args.every((a) => shapeWalk(a, depth + 1, box));
  }
  return false;
}

export function checkFormula(
  ast: FormulaNode, fields: ErpField[], self?: string, selfName = '',
): { ok: true; kind: FormulaKind; currencyFieldId: string | null; reads: string[] } | FormulaFail {
  const box = { nodes: 0, depth: 0 };
  if (!shapeWalk(ast, 1, box)) return fail('bad_node');
  if (box.nodes > MAX_NODES) return fail('too_long', ['nodes']);
  if (box.depth > MAX_DEPTH) return fail('too_long', ['depth']);

  const byId = new Map(fields.map((f) => [f.id, f]));
  const nameOf = (id: string) => (byId.get(id)?.name_fa || byId.get(id)?.name_en) ?? id;
  const reads: string[] = [];
  const bad = (code: string, args: string[]) => new CheckStop(fail(code, args));

  const walk = (node: FormulaNode): K => {
    if ('n' in node) return { k: 'number', c: null };
    if ('f' in node) {
      const f = byId.get(node.f);
      if (!f || !f.active) throw bad('unknown_field', [f ? f.name_fa || f.name_en : node.f]);
      if (!reads.includes(f.id)) reads.push(f.id);
      if (f.type === 'number' || f.type === 'auto_number' || f.type === 'percent' || f.type === 'duration' || f.type === 'rating') {
        return { k: 'number', c: null };
      }
      if (f.type === 'created_at' || f.type === 'updated_at') return { k: 'date', c: null };
      if (f.type === 'money') return { k: 'money', c: f.config.currency_field_id ?? null };
      if (f.type === 'date') return { k: 'date', c: null };
      if (f.type === 'formula') {
        const k = f.config.kind ?? 'number';
        return { k, c: k === 'money' ? f.config.currency_field_id ?? null : null };
      }
      throw bad('bad_kind', ['field', f.name_fa || f.name_en, f.type]);
    }
    if ('neg' in node) {
      const x = walk(node.neg);
      if (x.k === 'date') throw bad('bad_kind', ['neg', 'date']);
      return x;
    }
    if ('op' in node) {
      const a = walk(node.a);
      const b = walk(node.b);
      const refuse = () => bad('bad_kind', [node.op, a.k, b.k]);
      const op = node.op;
      if (op === '+' || op === '-') {
        if (a.k === 'number' && b.k === 'number') return a;
        if (a.k === 'money' && b.k === 'money') {
          if (a.c !== b.c) throw bad('currency_mismatch', [nameOf(a.c ?? ''), nameOf(b.c ?? '')]);
          return a;
        }
        if (a.k === 'date' && b.k === 'date' && op === '-') return { k: 'number', c: null };
        if (a.k === 'date' && b.k === 'number') return a;
        throw refuse();
      }
      if (a.k === 'number' && b.k === 'number') return a;
      if (a.k === 'money' && b.k === 'number') return a;
      if (op === '*' && a.k === 'number' && b.k === 'money') return b;
      throw refuse();
    }
    // function call: name first, then the arguments, then arity and kinds
    if (!FUNCTIONS.includes(node.fn)) throw bad('unknown_function', [node.fn]);
    const ks = node.args.map(walk);
    const argErr = () => bad('bad_args', [node.fn]);
    const n = ks.length;
    switch (node.fn) {
      case 'TODAY':
        if (n !== 0) throw argErr();
        return { k: 'date', c: null };
      case 'DAYS':
      case 'WORKDAYS':
        if (n !== 1 || ks[0].k !== 'date') throw argErr();
        return { k: 'number', c: null };
      case 'ROUND': {
        const lit = node.args[1];
        if (n !== 2 || ks[0].k === 'date' || !('n' in lit) || !/^0*[0-4](\.0+)?$/.test(lit.n)) throw argErr();
        return ks[0];
      }
      case 'ABS':
        if (n !== 1 || ks[0].k === 'date') throw argErr();
        return ks[0];
      default: {                                        // MIN / MAX
        if (n < 2 || n > 10 || ks.some((x) => x.k !== ks[0].k)) throw argErr();
        if (ks[0].k === 'money') {
          const clash = ks.find((x) => x.c !== ks[0].c);
          if (clash) throw bad('currency_mismatch', [nameOf(ks[0].c ?? ''), nameOf(clash.c ?? '')]);
        }
        return ks[0];
      }
    }
  };

  let top: K;
  try {
    top = walk(ast);
  } catch (e) {
    if (e instanceof CheckStop) return e.err;
    throw e;
  }

  if (self) {
    const cyc = findCycle(self, selfName || byId.get(self)?.name_fa || byId.get(self)?.name_en || '', reads, fields);
    if (cyc) return fail('cycle', cyc);
    const chain = chainLength(self, reads, fields);
    if (chain > MAX_CHAIN) return fail('too_long', ['chain']);
  }
  // every reference inlined in full (SQL private.erp_formula_expanded): this formula, then each formula that reads it
  if (expandedSize(ast, fields) > MAX_EXPANDED) return fail('too_long', ['expanded']);
  if (self) {
    for (const dep of dependents(self, fields)) {
      if (dep.config.ast && expandedSize(dep.config.ast, fields, { id: self, ast }) > MAX_EXPANDED) {
        return fail('too_long', ['expanded', dep.name_fa || dep.name_en]);
      }
    }
  }
  return { ok: true, kind: top.k, currencyFieldId: top.k === 'money' ? top.c : null, reads };
}

function nodeCount(node: unknown): number {
  if (!isObj(node)) return 0;
  let n = 1;
  if ('op' in node) n += nodeCount(node.a) + nodeCount(node.b);
  else if ('neg' in node) n += nodeCount(node.neg);
  else if ('fn' in node && Array.isArray(node.args)) for (const a of node.args) n += nodeCount(a);
  return n;
}

/** Field ids a tree reads, with repeats (SQL `erp_formula_reads`). */
function refsOf(node: unknown, out: string[] = []): string[] {
  if (!isObj(node)) return out;
  if ('f' in node && typeof node.f === 'string') out.push(node.f);
  else if ('op' in node) { refsOf(node.a, out); refsOf(node.b, out); }
  else if ('neg' in node) refsOf(node.neg, out);
  else if ('fn' in node && Array.isArray(node.args)) for (const a of node.args) refsOf(a, out);
  return out;
}

/** Nodes once every active formula it reads is inlined (each reference counted), level by level as SQL does. */
function expandedSize(ast: FormulaNode, fields: ErpField[], over?: { id: string; ast: FormulaNode }): number {
  const byId = new Map(activeFormulas(fields).map((f) => [f.id, f]));
  const treeOf = (id: string) => (over && id === over.id ? over.ast : byId.get(id)?.config.ast);
  const level = (pairs: [unknown, number][]) => {
    const next = new Map<string, number>();
    for (const [tree, m] of pairs) {
      for (const id of refsOf(tree)) if (byId.has(id)) next.set(id, (next.get(id) ?? 0) + m);
    }
    return next;
  };
  let total = nodeCount(ast);
  let refs = level([[ast, 1]]);
  for (let i = 0; i < 8 && refs.size > 0 && total <= MAX_EXPANDED; i++) {
    for (const [id, m] of refs) total += m * nodeCount(treeOf(id));
    if (total > MAX_EXPANDED) break;
    refs = level([...refs].map(([id, m]) => [treeOf(id), m] as [unknown, number]));
  }
  return total;
}

/** Active formulas that read `self`, directly or through other formulas, in id order (SQL check order). */
function dependents(self: string, fields: ErpField[]): ErpField[] {
  const fs = activeFormulas(fields).filter((f) => f.id !== self);
  const found = new Map<string, ErpField>();
  let wave = [self];
  for (let d = 0; d < 10 && wave.length > 0; d++) {
    const next: string[] = [];
    for (const f of fs) {
      if (!found.has(f.id) && (f.config.reads ?? []).some((r) => wave.includes(r))) { found.set(f.id, f); next.push(f.id); }
    }
    wave = next;
  }
  return [...found.values()].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

const activeFormulas = (fields: ErpField[]) => fields.filter((f) => f.active && f.type === 'formula');

/** Names along a loop that comes back to `self`, starting and ending with it; null = none. */
function findCycle(self: string, selfName: string, reads: string[], fields: ErpField[]): string[] | null {
  const byId = new Map(activeFormulas(fields).map((f) => [f.id, f]));
  const seen = new Set<string>();
  const dfs = (ids: string[], path: string[]): string[] | null => {
    for (const id of ids) {
      if (id === self) return [selfName, ...path, selfName];
      const f = byId.get(id);
      if (!f || seen.has(id)) continue;
      seen.add(id);
      const hit = dfs(f.config.reads ?? [], [...path, f.name_fa || f.name_en]);
      if (hit) return hit;
    }
    return null;
  };
  return dfs(reads, []);
}

/** Longest chain through `self` = formulas it builds on (itself included) + formulas that build on it. */
function chainLength(self: string, reads: string[], fields: ErpField[]): number {
  const fs = activeFormulas(fields).filter((f) => f.id !== self);
  const byId = new Map(fs.map((f) => [f.id, f]));
  const down = new Map<string, number>();
  const depthDown = (id: string, guard: Set<string>): number => {
    const f = byId.get(id);
    if (!f || guard.has(id)) return 0;
    if (down.has(id)) return down.get(id)!;
    guard.add(id);
    const v = 1 + Math.max(0, ...(f.config.reads ?? []).map((r) => depthDown(r, guard)));
    guard.delete(id);
    down.set(id, v);
    return v;
  };
  const below = 1 + Math.max(0, ...reads.map((r) => depthDown(r, new Set())));
  const up = new Map<string, number>();
  const depthUp = (id: string, guard: Set<string>): number => {
    if (up.has(id)) return up.get(id)!;
    guard.add(id);
    let best = 0;
    for (const f of fs) {
      if (guard.has(f.id) || !(f.config.reads ?? []).includes(id)) continue;
      best = Math.max(best, 1 + depthUp(f.id, guard));
    }
    guard.delete(id);
    up.set(id, best);
    return best;
  };
  return below + depthUp(self, new Set());
}

// ───────────────────────── canonical text ─────────────────────────

const PREC = { '+': 1, '-': 1, '*': 2, '/': 2 } as const;

export function formulaText(ast: FormulaNode, fields: ErpField[], locale: 'fa' | 'en'): string {
  const byId = new Map(fields.map((f) => [f.id, f]));
  const esc = (s: string) => s.replace(/\\/g, '\\\\').replace(/\}/g, '\\}').replace(/\{/g, '\\{');
  const go = (node: FormulaNode): string => {
    if ('n' in node) return node.n;
    if ('f' in node) {
      const f = byId.get(node.f);
      if (!f) return '{?}';
      return `{${esc(erpLabel(f, locale))}}`;
    }
    if ('neg' in node) {
      const inner = go(node.neg);
      return '-' + ('op' in node.neg ? `(${inner})` : inner);
    }
    if ('fn' in node) return `${node.fn}(${node.args.map(go).join(', ')})`;
    const p = PREC[node.op];
    const left = 'op' in node.a && PREC[node.a.op] < p ? `(${go(node.a)})` : go(node.a);
    const right = 'op' in node.b && PREC[node.b.op] <= p ? `(${go(node.b)})` : go(node.b);
    return `${left} ${node.op} ${right}`;
  };
  return go(ast);
}

// ───────────────────────── value helpers ─────────────────────────

/** A formula shown like the value it makes (so displayCell / lookupDisplay / rollupDisplay format it). */
export function asValueField(f: ErpField): ErpField {
  if (f.type !== 'formula') return f;
  const kind = f.config.kind;
  return { ...f, type: kind === 'money' || kind === 'date' ? kind : 'number' };
}

export function tehranToday(now: Date = new Date()): string {
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Tehran' }).format(now);
}

/** Half away from zero on the decimal value (SQL `numeric` round), not on the binary double. */
function roundHalfAway(x: number, d: number): number {
  if (!Number.isFinite(x)) return x;
  const a = Math.abs(x);
  if (a >= 1e15) return x;
  const s = String(Number(a.toPrecision(15)));
  const r = s.includes('e') ? Math.round(a * 10 ** d) / 10 ** d : Number(`${Math.round(Number(`${s}e${d}`))}e-${d}`);
  return r === 0 ? 0 : Math.sign(x) * r;
}

const dayNumber = (iso: string): number => {
  const [y, m, d] = iso.split('-').map(Number);
  const t = new Date(Date.UTC(2000, m - 1, d));
  t.setUTCFullYear(y);                                       // Date.UTC maps years 0–99 to 1900–1999
  return Math.round(t.getTime() / 86400000);
};
const FIRST_DAY = dayNumber('0001-01-01');
const LAST_DAY = dayNumber('9999-12-31');
const dayIso = (n: number): string => new Date(n * 86400000).toISOString().slice(0, 10);

type Val = number | string | null;

function usesWorkdays(node: FormulaNode, byId: Map<string, ErpField>, depth = 0): boolean {
  if ('n' in node) return false;
  if ('f' in node) {
    const f = byId.get(node.f);
    return !!(f && f.type === 'formula' && f.config.ast && depth < 6 && usesWorkdays(f.config.ast, byId, depth + 1));
  }
  if ('neg' in node) return usesWorkdays(node.neg, byId, depth);
  if ('op' in node) return usesWorkdays(node.a, byId, depth) || usesWorkdays(node.b, byId, depth);
  return node.fn === 'WORKDAYS' || node.args.some((a) => usesWorkdays(a, byId, depth));
}

/** Browser preview (spec §7). `'workdays'` = needs the server (working-day calendar). */
export function previewFormula(
  ast: FormulaNode, row: ErpRow, fields: ErpField[], currencies: ErpCurrency[], today: string, decimals: number,
): number | string | null | 'workdays' {
  const byId = new Map(fields.map((f) => [f.id, f]));
  if (usesWorkdays(ast, byId)) return 'workdays';
  const todayN = dayNumber(today);

  const finish = (v: Val, kind: FormulaKind, curField: string | null, dec: number): Val => {
    if (v === null || kind === 'date' || typeof v !== 'number') return v;
    let d = dec;
    if (kind === 'money' && curField) {
      const cell = row.cells[curField] as { c?: string } | undefined;
      const cur = cell && typeof cell === 'object' && !Array.isArray(cell) ? currencies.find((c) => c.id === cell.c) : undefined;
      if (cur) d = cur.decimals;
    }
    const r = roundHalfAway(v, d);
    return !Number.isFinite(r) || Math.abs(r) >= 1e15 ? null : r;
  };

  const ev = (node: FormulaNode, depth: number): Val => {
    if ('n' in node) return Number(node.n);
    if ('f' in node) {
      const f = byId.get(node.f);
      if (!f || !f.active) return null;
      if (f.type === 'auto_number') return row.auto_no;
      if (f.type === 'formula') {
        if (!f.config.ast || depth > 6) return null;
        const chk = checkFormula(f.config.ast, fields);
        if (!chk.ok) return null;
        return finish(ev(f.config.ast, depth + 1), chk.kind, chk.currencyFieldId, f.config.decimals ?? 0);
      }
      const cell = row.cells[f.id];
      if (f.type === 'created_at') return erpDay(row.created_at) || null;
      if (f.type === 'updated_at') return erpDay(row.updated_at) || null;
      if (f.type === 'number' || f.type === 'money' || f.type === 'percent' || f.type === 'duration' || f.type === 'rating') {
        return typeof cell === 'number' ? cell : null;
      }
      if (f.type === 'date') return typeof cell === 'string' ? cell : null;
      return null;
    }
    if ('neg' in node) {
      const x = ev(node.neg, depth);
      return typeof x === 'number' ? -x : null;
    }
    if ('op' in node) {
      const a = ev(node.a, depth);
      const b = ev(node.b, depth);
      if (a === null || b === null) return null;
      if (typeof a === 'string') {
        if (typeof b === 'string') return dayNumber(a) - dayNumber(b);
        const days = Math.sign(b) * Math.round(Math.abs(b));
        if (Math.abs(days) > 100000) return null;
        const out = dayNumber(a) + (node.op === '-' ? -days : days);
        return out < FIRST_DAY || out > LAST_DAY ? null : dayIso(out);
      }
      if (typeof b === 'string') return null;
      let r: number;
      if (node.op === '+') r = a + b;
      else if (node.op === '-') r = a - b;
      else if (node.op === '*') r = a * b;
      else r = b === 0 ? NaN : a / b;
      return Number.isFinite(r) ? r : null;
    }
    const vals = node.args.map((a) => ev(a, depth));
    switch (node.fn) {
      case 'TODAY': return today;
      case 'DAYS': return typeof vals[0] === 'string' ? dayNumber(vals[0]) - todayN : null;
      case 'WORKDAYS': return null;
      case 'ROUND': {
        const n = Number((node.args[1] as { n: string }).n);
        return typeof vals[0] === 'number' ? roundHalfAway(vals[0], n) : null;
      }
      case 'ABS': return typeof vals[0] === 'number' ? Math.abs(vals[0]) : null;
      default: {
        const live = vals.filter((v): v is number | string => v !== null);
        if (live.length === 0) return null;
        const pick = node.fn === 'MIN' ? (a: number | string, b: number | string) => (b < a ? b : a)
          : (a: number | string, b: number | string) => (b > a ? b : a);
        return live.reduce(pick);
      }
    }
  };

  const chk = checkFormula(ast, fields);
  if (!chk.ok) return null;
  return finish(ev(ast, 0), chk.kind, chk.currencyFieldId, decimals) as number | string | null;
}
