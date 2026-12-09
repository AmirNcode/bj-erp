'use client';

import { useRef } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { Star } from 'lucide-react';
import { formatNumber } from '@/lib/erp/format';
import { normaliseDigits } from '@/lib/erp/query';
import { cn } from '@/lib/utils';

/**
 * Stars 1 … max as buttons. A click or a digit key picks (`onPick` saves); clicking the saved value clears it (the keyboard has the Clear button).
 * Arrow keys move the draft by one (mirrored in right-to-left) and the focus with it.
 */
export function RatingEditor({ value, saved, max, label, onChange, onPick, onClear, describedBy }: {
  value: string; saved: string; max: number; label: string;
  onChange: (v: string) => void; onPick: (v: string) => void; onClear: () => void;
  invalid?: boolean; describedBy?: string;
}) {
  const t = useTranslations('erp.grid');
  const locale = useLocale() === 'en' ? 'en' : 'fa';
  const rtl = locale === 'fa';
  const box = useRef<HTMLDivElement>(null);
  const n = Number(value) || 0;

  const focusStar = (i: number) => box.current?.querySelectorAll<HTMLElement>('[data-star]')[i - 1]?.focus();
  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.altKey || e.ctrlKey || e.metaKey) return;
    if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
      e.preventDefault();
      const up = (e.key === 'ArrowRight') !== rtl;
      const next = Math.min(max, Math.max(1, n + (up ? 1 : -1)));
      onChange(String(next));
      focusStar(next);
    } else {
      // Persian / Arabic digit keys count too; 0 is the 10th star when the scale goes to 10.
      const d = normaliseDigits(e.key);
      const v = d === '0' && max === 10 ? 10 : /^[1-9]$/.test(d) ? Number(d) : 0;
      if (v > 0 && v <= max) {
        e.preventDefault();
        onPick(String(v));
      }
    }
  };

  return (
    <div className="flex items-center gap-1">
      <div
        ref={box}
        role="group"
        aria-label={label}
        aria-describedby={describedBy}
        onKeyDown={onKeyDown}
        className="flex items-center"
      >
        {Array.from({ length: max }, (_, i) => i + 1).map((i) => (
          <button
            key={i}
            type="button"
            data-star
            aria-label={t('ratingOf', { n: formatNumber(i, 0, locale), max: formatNumber(max, 0, locale) })}
            aria-pressed={i === n}
            onClick={(e) => (e.detail > 0 && String(i) === saved ? onClear() : onPick(String(i)))}
            className="inline-flex size-8 items-center justify-center rounded-sm outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-11"
          >
            <Star className={cn('size-5', i <= n ? 'fill-current text-amber-500' : 'text-muted-foreground')} aria-hidden="true" />
          </button>
        ))}
      </div>
      <button
        type="button"
        onClick={onClear}
        className="sr-only focus:not-sr-only focus:px-1 focus:text-xs focus:underline"
      >
        {t('ratingClear')}
      </button>
    </div>
  );
}
