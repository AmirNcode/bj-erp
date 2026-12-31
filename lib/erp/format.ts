// Pure display helpers for ERP cells (spec §9). No Next.js imports.
import { formatNumber as intlNumber } from '@/lib/i18n/format';
import { gregorianToPersianDateObject } from '@/lib/leave/dateConvert';
import { formatPhone } from '@/lib/erp/phone';
import { placeName } from '@/lib/erp/places';
import type { CellValue, Cells, ErpCurrency, ErpField, ErpRow, ListOption, OptionColor, Person, Places } from '@/lib/erp/types';

type Locale = 'fa' | 'en';

/** Name of a field, table, form or module: English in en; Farsi in fa, falling back to the English name when there is none. */
export const erpLabel = (x: { name_fa: string | null; name_en: string }, locale: string): string =>
  locale === 'en' ? x.name_en : x.name_fa || x.name_en;

/** Loose twin for names whose English part is optional (currencies). */
export const fieldName = (f: { name_fa: string | null; name_en: string | null }, locale: Locale): string =>
  locale === 'en' ? f.name_en || f.name_fa || '' : f.name_fa || f.name_en || '';

export const formatNumber = (v: number, decimals: number, locale: Locale): string =>
  intlNumber(v, locale, { minimumFractionDigits: decimals, maximumFractionDigits: decimals });

/** Amount with its currency's symbol (or ISO code) and decimals; no entry = field decimals, no symbol. */
export function formatMoney(amount: number, cur: ErpCurrency | null, fieldDecimals: number, locale: Locale): string {
  if (!cur) return formatNumber(amount, fieldDecimals, locale);
  return `${cur.symbol || cur.iso_code} ${formatNumber(amount, cur.decimals, locale)}`;
}

const PERSIAN_DIGITS = '۰۱۲۳۴۵۶۷۸۹';

/** An integer string (Rial values can pass 2^53) grouped by thousands. */
export function formatRial(v: string, locale: Locale): string {
  const neg = v.startsWith('-');
  const digits = neg ? v.slice(1) : v;
  const grouped = digits.replace(/\B(?=(\d{3})+(?!\d))/g, locale === 'fa' ? '٬' : ',');
  const out = (neg ? '-' : '') + grouped;
  return locale === 'fa' ? out.replace(/\d/g, (d) => PERSIAN_DIGITS[Number(d)]) : out;
}

/** `YYYY/MM/DD` on the Persian calendar (digits follow the locale). */
export function formatJalali(iso: string, locale: Locale): string {
  return gregorianToPersianDateObject(iso, locale)?.format('YYYY/MM/DD') ?? '';
}

const toFa = (s: string): string => s.replace(/\d/g, (d) => PERSIAN_DIGITS[Number(d)]);
const loc = (s: string, locale: Locale): string => (locale === 'fa' ? toFa(s) : s);
const OFFSET_MS = (3 * 60 + 30) * 60_000;

/** The instant moved to the fixed +03:30 clock, read through the UTC getters; null when `iso` is not a time. */
function shifted(iso: string): Date | null {
  const ms = Date.parse(iso);
  return Number.isNaN(ms) ? null : new Date(ms + OFFSET_MS);
}
const p2 = (n: number) => String(n).padStart(2, '0');

/** The +03:30 calendar day of an instant, Gregorian `YYYY-MM-DD` ('' when `iso` is not a time). */
export function erpDay(iso: string): string {
  const d = shifted(iso);
  return d ? `${d.getUTCFullYear()}-${p2(d.getUTCMonth() + 1)}-${p2(d.getUTCDate())}` : '';
}

/** `YYYY-MM-DD hh:mm:ss`, Jalali, fixed +03:30; a string that is not a time comes back unchanged. */
export function formatErpTime(iso: string, locale: Locale): string {
  const d = shifted(iso);
  if (!d) return iso;
  const day = gregorianToPersianDateObject(erpDay(iso), locale)?.format('YYYY-MM-DD');
  if (!day) return iso;
  return `${day} ${loc(`${p2(d.getUTCHours())}:${p2(d.getUTCMinutes())}:${p2(d.getUTCSeconds())}`, locale)}`;
}

/** A time for reading, not for a table: `10 Dey 1405, 21:00`, fa `۱۰ دی ۱۴۰۵، ۲۱:۰۰`; Jalali, fixed +03:30. */
export function formatErpMoment(iso: string, locale: Locale): string {
  const d = shifted(iso);
  const day = d && gregorianToPersianDateObject(erpDay(iso), locale)?.format('D MMMM YYYY');
  return d && day ? `${day}${locale === 'fa' ? '،' : ','} ${loc(`${p2(d.getUTCHours())}:${p2(d.getUTCMinutes())}`, locale)}` : iso;
}

/** A stored fraction as a shown percent: `12.5%`, fa `۱۲٫۵٪`. */
export function formatPercent(fraction: number, decimals: number, locale: Locale): string {
  const shown = Math.round((fraction * 100 + Math.sign(fraction) * Number.EPSILON) * 10 ** decimals) / 10 ** decimals;
  const n = formatNumber(Object.is(shown, -0) ? 0 : shown, decimals, locale);
  return locale === 'fa' ? `${n}٪` : `${n}%`;
}

/** Minutes as `h:mm`. */
export function formatDuration(min: number, locale: Locale): string {
  const m = Math.max(0, Math.round(min));
  return loc(`${Math.floor(m / 60)}:${p2(m % 60)}`, locale);
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The value of a field in a row: `auto_no`, an automatic column of the row, or the stored cell. */
export function cellOf(f: ErpField, row: ErpRow): CellValue | undefined {
  switch (f.type) {
    case 'auto_number': return row.auto_no ?? undefined;
    case 'created_at': return row.created_at;
    case 'created_by': return row.created_by ?? undefined;
    case 'updated_at': return row.updated_at;
    case 'updated_by': return row.updated_by ?? undefined;
    default: return row.cells[f.id];
  }
}

const DOT: Record<OptionColor, string> = {
  gray: 'bg-slate-500',
  blue: 'bg-blue-600',
  green: 'bg-green-600',
  yellow: 'bg-yellow-500',
  orange: 'bg-orange-500',
  red: 'bg-red-600',
  purple: 'bg-purple-600',
};
export const optionDotClass = (color: OptionColor): string => DOT[color] ?? DOT.gray;

type Ctx = { locale: Locale; people: Record<string, Person>; currencies: ErpCurrency[]; places: Places | null; cells?: Cells };

const optionName = (o: ListOption, locale: Locale) => (locale === 'en' ? o.name_en || o.name_fa : o.name_fa);

/** Plain-text form of one cell (grid text, search, exports). `''` for an empty or unknown value. */
export function displayCell(f: ErpField, v: CellValue | undefined, ctx: Ctx): string {
  if (v === undefined || v === null) return '';
  const { locale } = ctx;
  const options = f.config?.options ?? [];
  switch (f.type) {
    case 'text':
    case 'long_text':
      return String(v);
    case 'number':
      return typeof v === 'number' ? formatNumber(v, f.config?.decimals ?? 0, locale) : '';
    case 'money': {
      if (typeof v !== 'number') return '';
      const link = f.config?.currency_field_id ? ctx.cells?.[f.config.currency_field_id] : undefined;
      const entry = link && typeof link === 'object' && !Array.isArray(link)
        ? ctx.currencies.find((c) => c.id === link.c) ?? null
        : null;
      return formatMoney(v, entry, f.config?.decimals ?? 0, locale);
    }
    case 'date':
      return typeof v === 'string' ? formatJalali(v, locale) : '';
    case 'single_select': {
      const o = options.find((x) => x.id === v);
      return o ? optionName(o, locale) : '';
    }
    case 'multi_select': {
      if (!Array.isArray(v)) return '';
      const names = v.flatMap((id) => {
        const o = options.find((x) => x.id === id);
        return o ? [optionName(o, locale)] : [];
      });
      return names.join(locale === 'fa' ? '، ' : ', ');
    }
    case 'checkbox':
      return v === true ? '✓' : '';
    case 'person':
      if (Array.isArray(v)) {
        return v.flatMap((id) => (typeof id === 'string' && ctx.people[id] ? [ctx.people[id].full_name] : [])).join(locale === 'fa' ? '، ' : ', ');
      }
      return typeof v === 'string' ? ctx.people[v]?.full_name ?? '' : '';
    case 'currency': {
      const id = typeof v === 'object' && !Array.isArray(v) ? v.c : undefined;
      const c = ctx.currencies.find((x) => x.id === id);
      return c ? fieldName(c, locale) : '';
    }
    case 'auto_number':
      return typeof v === 'number' ? formatNumber(v, 0, locale) : '';
    case 'email':
    case 'url':
      return typeof v === 'string' ? v : '';
    case 'phone':
      return typeof v === 'string' ? formatPhone(v) : '';
    case 'province':
    case 'city':
      return typeof v === 'string' ? placeName(f.type, v, ctx.places, locale) : '';
    case 'percent':
      return typeof v === 'number' ? formatPercent(v, f.config?.decimals ?? 0, locale) : '';
    case 'duration':
      return typeof v === 'number' ? formatDuration(v, locale) : '';
    case 'rating': {
      if (typeof v !== 'number') return '';
      const max = f.config?.max ?? 5;
      return '★'.repeat(v) + '☆'.repeat(Math.max(0, max - v));
    }
    case 'created_at':
    case 'updated_at':
      return typeof v === 'string' ? formatErpTime(v, locale) : '';
    case 'created_by':
    case 'updated_by':
      if (typeof v !== 'string') return '';
      return UUID.test(v) ? ctx.people[v]?.full_name ?? '' : v;
    case 'names':
      return Array.isArray(v)
        ? v.flatMap((n) => (typeof n === 'object' && typeof n.text === 'string' ? [n.text] : [])).join(locale === 'fa' ? '، ' : ', ')
        : '';
    case 'link':
    case 'lookup':
    case 'rollup':
    case 'formula':
      return '';
  }
}
