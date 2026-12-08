// Pure display helpers for ERP cells (spec §9). No Next.js imports.
import { formatNumber as intlNumber } from '@/lib/i18n/format';
import { gregorianToPersianDateObject } from '@/lib/leave/dateConvert';
import type { CellValue, Cells, ErpCurrency, ErpField, ListOption, OptionColor, Person } from '@/lib/erp/types';

type Locale = 'fa' | 'en';

export const fieldName = (f: { name_fa: string; name_en: string | null }, locale: Locale): string =>
  locale === 'en' ? f.name_en || f.name_fa : f.name_fa;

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

type Ctx = { locale: Locale; people: Record<string, Person>; currencies: ErpCurrency[]; cells?: Cells };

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
        return v.flatMap((id) => (ctx.people[id] ? [ctx.people[id].full_name] : [])).join(locale === 'fa' ? '، ' : ', ');
      }
      return typeof v === 'string' ? ctx.people[v]?.full_name ?? '' : '';
    case 'currency': {
      const id = typeof v === 'object' && !Array.isArray(v) ? v.c : undefined;
      const c = ctx.currencies.find((x) => x.id === id);
      return c ? fieldName(c, locale) : '';
    }
    case 'auto_number':
      return typeof v === 'number' ? formatNumber(v, 0, locale) : '';
    case 'link':
    case 'lookup':
    case 'rollup':
    case 'formula':
      return '';
  }
}
