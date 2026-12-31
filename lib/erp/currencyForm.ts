// Pure form logic for the ERP currency dialog (spec §8). No Next.js imports.
import { formatRial } from '@/lib/erp/format';
import { normaliseDigits } from '@/lib/erp/query';
import type { CurrencyInput, ErpReason, RateSource } from '@/lib/erp/types';

export type CurrencyForm = {
  iso_code: string; name_fa: string; name_en: string; symbol: string; decimals: string; general_rate: string;
  rate_source: RateSource; rate_base_id: string; rate_percent: string;
};

const PERCENT_SCALE = 4;

/**
 * A typed percent as the database takes it (`-30`, `12.5`): Persian digits, `+`, a trailing `%` / `٪`,
 * and a comma or `٫` as the decimal sign. Null when it is not a number above −100 and up to 1000 with
 * at most 4 decimals.
 */
export function parsePercent(s: string): string | null {
  const text = s
    .replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0))
    .replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660))
    .replace(/[\s\u200e\u200f\u2066-\u2069]/g, '')
    .replace(/[%٪]$/, '')
    .replace(/[,٫]/g, '.')
    .replace(/^−/, '-');
  const m = /^([+-])?(\d+)(?:\.(\d*))?$/.exec(text);
  if (!m) return null;
  const int = m[2].replace(/^0+(?=\d)/, '');
  const frac = (m[3] ?? '').replace(/0+$/, '');
  if (frac.length > PERCENT_SCALE) return null;
  const abs = frac ? `${int}.${frac}` : int;
  const out = m[1] === '-' && abs !== '0' ? `-${abs}` : abs;
  return Number(out) > -100 && Number(out) <= 1000 ? out : null;
}

/** A decimal string as a whole number of 10^-scale units. */
function units(s: string, scale: number): bigint {
  const [int, frac = ''] = s.replace('-', '').split('.');
  const n = BigInt(int + frac.padEnd(scale, '0'));
  return s.startsWith('-') ? -n : n;
}

/**
 * base × (1 + percent / 100) as `private.erp_rate_from` rounds it: a whole Rial when the unrounded result
 * is 100 or more, else 4 decimals, half up. Null without a base rate or a usable percent.
 */
export function percentPreview(base: string | null, percent: string): string | null {
  const pct = parsePercent(percent);
  if (!base || pct === null) return null;
  const zeros = (n: number) => BigInt(`1${'0'.repeat(n)}`);
  const scale = base.split('.')[1]?.length ?? 0;
  // result = num / den, exactly.
  const num = units(base, scale) * (units('100', PERCENT_SCALE) + units(pct, PERCENT_SCALE));
  const den = zeros(scale + PERCENT_SCALE + 2);
  const places = num >= den * BigInt(100) ? 0 : 4;
  const two = BigInt(2);
  const q = (num * zeros(places) * two + den) / (den * two);
  const digits = q.toString().padStart(places + 1, '0');
  return places ? rateText(`${digits.slice(0, -places)}.${digits.slice(-places)}`) : digits;
}

/** A percent for display with its sign: `−30 %`, fa `−۳۰٪`, kept left to right inside Farsi text. */
export function showPercent(percent: string, locale: 'fa' | 'en'): string {
  const [int, frac] = rateText(percent.replace('-', '')).split('.');
  const sign = percent.startsWith('-') ? '−' : Number(percent) > 0 ? '+' : '';
  const n = frac ? `${int}.${frac}` : int;
  const shown = locale === 'fa'
    ? `${n.replace('.', '٫').replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)])}٪`
    : `${n}\u00a0%`;
  return `\u2066${sign}${shown}\u2069`;
}

export function validateCurrencyForm(input: CurrencyForm): Partial<Record<keyof CurrencyForm, ErpReason>> {
  const out: Partial<Record<keyof CurrencyForm, ErpReason>> = {};
  const nameFa = input.name_fa.trim();
  if (!nameFa) out.name_fa = 'name_required';
  else if (nameFa.length > 80) out.name_fa = 'too_long';
  if (input.name_en.trim().length > 80) out.name_en = 'too_long';
  if (!/^[A-Z]{3}$/.test(input.iso_code.trim())) out.iso_code = 'bad_value';
  const dec = normaliseDigits(input.decimals).trim();
  if (!/^\d+$/.test(dec) || Number(dec) > 4) out.decimals = 'bad_value';
  if (input.rate_source === 'manual') {
    const rate = normaliseDigits(input.general_rate).trim();
    if (rate && !(/^\d+(\.\d+)?$/.test(rate) && Number(rate) > 0)) out.general_rate = 'bad_value';
  }
  if (input.rate_source === 'percent') {
    if (!input.rate_base_id) out.rate_base_id = 'rate_base';
    if (parsePercent(input.rate_percent) === null) out.rate_percent = 'bad_value';
  }
  return out;
}

/**
 * Call only after `validateCurrencyForm` returned no errors. A market row sends no rate and no base, a
 * percent row only its base and percent: the database computes those rates.
 */
export function toCurrencyInput(form: CurrencyForm, id?: string): CurrencyInput {
  const rate = normaliseDigits(form.general_rate).trim();
  return {
    ...(id ? { id } : {}),
    iso_code: form.iso_code.trim(),
    name_fa: form.name_fa.trim(),
    name_en: form.name_en.trim() || null,
    symbol: form.symbol.trim() || null,
    decimals: Number(normaliseDigits(form.decimals).trim()),
    rate_source: form.rate_source,
    ...(form.rate_source === 'manual' ? { general_rate: rate || null, rate_base_id: null, rate_percent: null }
      : form.rate_source === 'percent' ? { rate_base_id: form.rate_base_id, rate_percent: parsePercent(form.rate_percent) }
      : {}),
  };
}

/** A stored rate (text, may carry trailing zeros) without the trailing zeros: `1050000.0000` → `1050000`. */
export const rateText = (r: string | null): string => (r ? (r.includes('.') ? r.replace(/\.?0+$/, '') : r) : '');

/** A stored rate for display: grouped integer part, digits follow the locale. */
export function showRate(r: string, locale: 'fa' | 'en'): string {
  const [int, frac] = rateText(r).split('.');
  return formatRial(int, locale) + (frac ? (locale === 'fa' ? '٫' : '.') + (locale === 'fa' ? frac.replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)]) : frac) : '');
}
