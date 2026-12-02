'use client';

import { useEffect, useRef } from 'react';
import { useTranslations } from 'next-intl';
import { X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { PersianDateField } from '@/components/PersianDateField';
import { dateObjectToGregorian, gregorianToPersianDateObject } from '@/lib/leave/dateConvert';

/** Jalali picker; `value` and `onChange` are Gregorian `YYYY-MM-DD` ('' = empty). Choosing a date commits (CellEditor). */
export function DateEditor({ id, value, onChange, onClear, locale }: {
  id: string; value: string; onChange: (iso: string) => void; onClear: () => void; locale: 'fa' | 'en';
}) {
  const t = useTranslations('erp.edit');
  // The picker reports today the moment its empty input gains focus; only a click inside the calendar
  // or a key typed into the input is a real choice.
  const real = useRef(false);
  useEffect(() => {
    const down = (e: Event) => { real.current = e.target instanceof Element && e.target.closest('.rmdp-portal') !== null; };
    const key = (e: KeyboardEvent) => { real.current = e.target instanceof HTMLInputElement && e.key !== 'Tab'; };
    document.addEventListener('pointerdown', down, true);
    document.addEventListener('keydown', key, true);
    return () => { document.removeEventListener('pointerdown', down, true); document.removeEventListener('keydown', key, true); };
  }, []);
  return (
    <div className="flex items-center gap-1">
      <PersianDateField
        id={id}
        locale={locale}
        portal
        value={value ? gregorianToPersianDateObject(value, locale) : null}
        onChange={(d) => { if (d && real.current) onChange(dateObjectToGregorian(d)); }}
      />
      <Button type="button" variant="ghost" size="icon" aria-label={t('clear')} className="shrink-0 max-md:size-11" onClick={onClear}>
        <X aria-hidden="true" />
      </Button>
    </div>
  );
}
