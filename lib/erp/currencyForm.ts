// Pure form logic for the ERP currency dialog (spec §8). No Next.js imports.
import { formatRial } from '@/lib/erp/format';
import { normaliseDigits } from '@/lib/erp/query';
import type { CurrencyInput, ErpReason } from '@/lib/erp/types';

export type CurrencyForm = {
  iso_code: string; name_fa: string; name_en: string; symbol: string; decimals: string; general_rate: string;
};

export function validateCurrencyForm(input: CurrencyForm): Partial<Record<keyof CurrencyForm, ErpReason>> {
  const out: Partial<Record<keyof CurrencyForm, ErpReason>> = {};
  const nameFa = input.name_fa.trim();
  if (!nameFa) out.name_fa = 'name_required';
  else if (nameFa.length > 80) out.name_fa = 'too_long';
  if (input.name_en.trim().length > 80) out.name_en = 'too_long';
  if (!/^[A-Z]{3}$/.test(input.iso_code.trim())) out.iso_code = 'bad_value';
  const dec = normaliseDigits(input.decimals).trim();
  if (!/^\d+$/.test(dec) || Number(dec) > 4) out.decimals = 'bad_value';
  const rate = normaliseDigits(input.general_rate).trim();
  if (rate && !(/^\d+(\.\d+)?$/.test(rate) && Number(rate) > 0)) out.general_rate = 'bad_value';
  return out;
}

/** Call only after `validateCurrencyForm` returned no errors. */
export function toCurrencyInput(form: CurrencyForm, id?: string): CurrencyInput {
  const rate = normaliseDigits(form.general_rate).trim();
  return {
    ...(id ? { id } : {}),
    iso_code: form.iso_code.trim(),
    name_fa: form.name_fa.trim(),
    name_en: form.name_en.trim() || null,
    symbol: form.symbol.trim() || null,
    decimals: Number(normaliseDigits(form.decimals).trim()),
    general_rate: rate || null,
  };
}

/** A stored rate (text, may carry trailing zeros) without the trailing zeros: `1050000.0000` → `1050000`. */
export const rateText = (r: string | null): string => (r ? (r.includes('.') ? r.replace(/\.?0+$/, '') : r) : '');

/** A stored rate for display: grouped integer part, digits follow the locale. */
export function showRate(r: string, locale: 'fa' | 'en'): string {
  const [int, frac] = rateText(r).split('.');
  return formatRial(int, locale) + (frac ? (locale === 'fa' ? '٫' : '.') + (locale === 'fa' ? frac.replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)]) : frac) : '');
}
