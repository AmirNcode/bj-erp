// Client mirror of SQL `erp_cell`: instant feedback before a save. Pure; the server stays the judge.
import { normaliseDigits } from '@/lib/erp/query';
import type { CellValue, CurrencyCell, ErpField, ErpReason } from '@/lib/erp/types';

export type CellRaw = string | string[] | boolean | CurrencyCell | null;
export type CellParse = { value: CellValue | null } | { error: ErpReason };

const LIMIT = 1e15;
const bad: CellParse = { error: 'bad_value' };

function parseNumber(raw: string): number | null {
  const s = normaliseDigits(raw.trim());
  if (!/^[-+]?(\d+\.?\d*|\.\d+)$/.test(s)) return null;
  const n = Number(s);
  return Number.isFinite(n) ? n : null;
}

const round = (n: number, d: number): number => {
  const p = 10 ** d;
  const r = Math.round((n + Math.sign(n) * Number.EPSILON) * p) / p;
  return Object.is(r, -0) ? 0 : r;
};

export function parseCellInput(f: ErpField, raw: CellRaw): CellParse {
  switch (f.type) {
    case 'auto_number':
    case 'link':
    case 'lookup':
    case 'rollup':
    case 'formula':
      return bad;
    case 'text':
    case 'long_text': {
      if (raw === null) return { value: null };
      if (typeof raw !== 'string') return bad;
      const s = raw.trim();
      if (!s) return { value: null };
      if (s.length > (f.type === 'text' ? 10_000 : 100_000)) return { error: 'too_long' };
      return { value: s };
    }
    case 'number':
    case 'money': {
      if (raw === null) return { value: null };
      if (typeof raw !== 'string') return bad;
      if (!raw.trim()) return { value: null };
      const n = parseNumber(raw);
      if (n === null || Math.abs(n) >= LIMIT) return bad;
      const d = f.type === 'money' ? 4 : Math.min(4, Math.max(0, f.config?.decimals ?? 0));
      const r = round(n, d);
      return Math.abs(r) >= LIMIT ? bad : { value: r };
    }
    case 'date': {
      if (raw === null) return { value: null };
      if (typeof raw !== 'string') return bad;
      const s = raw.trim();
      if (!s) return { value: null };
      const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(s);
      if (!m) return bad;
      const d = new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
      const ok = d.getUTCFullYear() === +m[1] && d.getUTCMonth() === +m[2] - 1 && d.getUTCDate() === +m[3];
      return ok ? { value: s } : bad;
    }
    case 'person': {
      if (raw === null) return { value: null };
      if (f.config?.multiple) {
        const list = typeof raw === 'string' ? [raw] : Array.isArray(raw) ? raw : null;
        if (!list) return bad;
        const ids = [...new Set(list.map((x) => (typeof x === 'string' ? x.trim() : '')).filter((x) => x !== ''))];
        if (ids.length > 50) return { error: 'too_many_people' };
        return ids.length ? { value: ids } : { value: null };
      }
      if (Array.isArray(raw) && raw.length > 1) return { error: 'person_single' };
      const one = Array.isArray(raw) ? raw[0] ?? '' : raw;
      if (typeof one !== 'string') return bad;
      return one.trim() ? { value: one.trim() } : { value: null };
    }
    case 'single_select': {
      if (raw === null) return { value: null };
      const one = Array.isArray(raw) ? (raw.length <= 1 ? raw[0] ?? '' : null) : raw;
      if (typeof one !== 'string') return bad;
      return one.trim() ? { value: one.trim() } : { value: null };
    }
    case 'multi_select': {
      if (raw === null) return { value: null };
      if (!Array.isArray(raw)) return bad;
      const ids = [...new Set(raw.filter((x) => typeof x === 'string' && x !== ''))];
      return ids.length ? { value: ids } : { value: null };
    }
    case 'checkbox':
      if (raw === null || raw === false) return { value: null };
      return raw === true ? { value: true } : bad;
    case 'currency': {
      if (raw === null) return { value: null };
      if (typeof raw !== 'object' || Array.isArray(raw) || typeof raw.c !== 'string' || !raw.c) return bad;
      if (raw.r === null || raw.r === undefined) return { value: { c: raw.c, r: null } };
      if (typeof raw.r !== 'number' || !(raw.r > 0) || raw.r >= LIMIT) return bad;
      return { value: { c: raw.c, r: raw.r } };
    }
  }
}
