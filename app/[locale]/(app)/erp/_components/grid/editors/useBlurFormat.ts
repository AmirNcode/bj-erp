import { useState } from 'react';
import { useLocale } from 'next-intl';
import { formatNumber } from '@/lib/erp/format';
import { normaliseDigits } from '@/lib/erp/query';

/**
 * Number text while editing, grouped locale digits while the input rests. The draft (`raw`) is never
 * touched; only what the input shows changes, so the save path keeps reading the raw text.
 */
export function useBlurFormat(raw: string, autoFocus?: boolean) {
  const locale = useLocale() === 'en' ? 'en' : 'fa';
  const [focused, setFocused] = useState(!!autoFocus);
  const s = normaliseDigits(raw.trim());
  let shown = raw;
  // Up to 15 significant digits: past that Number() rounds, so the raw text is shown instead.
  if (!focused && /^[-+]?(\d+\.?\d*|\.\d+)$/.test(s) && s.replace(/\D/g, '').length <= 15) {
    const n = Number(s);
    if (Number.isFinite(n)) shown = formatNumber(n, Math.min(4, (s.split('.')[1] ?? '').length), locale);
  }
  return { shown, onFocus: () => setFocused(true), onBlur: () => setFocused(false) };
}
