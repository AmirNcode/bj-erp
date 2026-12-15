import type { CellRaw } from '@/lib/erp/cellInput';
import { formatPhone } from '@/lib/erp/phone';
import { normaliseDigits } from '@/lib/erp/query';
import type { CellValue, CurrencyCell, ErpField, NameItem } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import type { CurrencyDraft } from './editors/CurrencyEditor';

export type Draft = string | string[] | boolean | CurrencyDraft | NameItem[];

/** Editor draft for a stored cell value. A person cell may hold a string or an array, whatever the config says. */
export function initDraft(field: ErpField, v: CellValue | undefined): Draft {
  switch (field.type) {
    case 'phone':
      return typeof v === 'string' ? formatPhone(v) : '';
    case 'single_select':
      return typeof v === 'string' ? [v] : [];
    case 'person':
      return typeof v === 'string' ? [v] : Array.isArray(v) ? (v as string[]) : [];
    case 'multi_select':
      return Array.isArray(v) ? v : [];
    case 'names': {
      const items = Array.isArray(v) ? (v as unknown[]).flatMap((n) => (n && typeof n === 'object' && 'id' in n && 'text' in n ? [n as NameItem] : [])) : [];
      // The editor shows no box for an empty list: start with one blank (blanks are dropped on save).
      return items.length > 0 ? items : [{ id: newId(), text: '' }];
    }
    case 'checkbox':
      return v === true;
    case 'currency': {
      const c = v && typeof v === 'object' && !Array.isArray(v) ? (v as CurrencyCell) : null;
      return { c: c?.c ?? '', r: c?.r == null ? '' : String(c.r) };
    }
    case 'percent':
      // Full precision (never the display rounding), so saving an untouched cell changes nothing.
      return typeof v === 'number' ? String(Number((v * 100).toFixed(4))) : '';
    case 'duration':
      return typeof v === 'number' ? `${Math.floor(v / 60)}:${String(Math.round(v) % 60).padStart(2, '0')}` : '';
    default:
      return v === undefined || v === null ? '' : String(v);
  }
}

export function toRaw(field: ErpField, d: Draft): CellRaw | 'bad' {
  if (field.type === 'currency') {
    const { c, r } = d as CurrencyDraft;
    if (!c) return r.trim() ? 'bad' : null;
    if (!r.trim()) return { c, r: null };
    const n = Number(normaliseDigits(r.trim()));
    return Number.isFinite(n) ? { c, r: n } : 'bad';
  }
  return d as CellRaw;
}
