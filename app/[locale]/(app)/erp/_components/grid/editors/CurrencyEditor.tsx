'use client';

import { useId } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { CurrencyPicker } from '../pickers';
import type { ErpCurrency } from '@/lib/erp/types';
import { useBlurFormat } from './useBlurFormat';

export type CurrencyDraft = { c: string; r: string };

/**
 * Entry picker + deal rate. "Use today's rate" shows only for the entry already saved on the row
 * (the server reads the saved cell) and only when that entry has a general rate.
 */
export function CurrencyEditor({ draft, onChange, currencies, locale, label, savedEntry, pendingRate, onUseToday, invalid, describedBy, rateError }: {
  draft: CurrencyDraft;
  onChange: (d: CurrencyDraft) => void;
  currencies: ErpCurrency[];
  locale: 'fa' | 'en';
  label: string;
  savedEntry: string | null;
  pendingRate: boolean;
  onUseToday: () => void;
  invalid?: boolean;
  describedBy?: string;
  rateError?: string | null;
}) {
  const t = useTranslations('erp.edit');
  const id = useId();
  const rate = useBlurFormat(draft.r);
  const picked = currencies.find((c) => c.id === draft.c);
  const hasRate = !!picked?.general_rate;
  return (
    <div className="grid gap-2">
      <CurrencyPicker
        currencies={currencies}
        value={draft.c ? [draft.c] : []}
        onChange={(v) => onChange({ ...draft, c: v[0] ?? '' })}
        multiple={false}
        label={t('currencyEntry')}
        locale={locale}
      />
      <div className="grid gap-1">
        <label htmlFor={`${id}-rate`} className="text-xs text-muted-foreground">{t('dealRate')}</label>
        <Input
          id={`${id}-rate`}
          value={rate.shown}
          onFocus={rate.onFocus}
          onBlur={rate.onBlur}
          onChange={(e) => onChange({ ...draft, r: e.target.value })}
          inputMode="decimal"
          dir="ltr"
          aria-label={`${label}: ${t('dealRate')}`}
          aria-invalid={invalid || undefined}
          aria-describedby={describedBy}
          className="h-9 tabular-nums"
        />
      </div>
      {picked && !hasRate && <p className="whitespace-normal text-xs text-muted-foreground">{t('noRateToday')}</p>}
      {picked && hasRate && savedEntry === picked.id && (
        <Button type="button" variant="outline" size="sm" pending={pendingRate} onClick={onUseToday}>
          {t('useTodayRate')}
        </Button>
      )}
      {rateError && <p role="alert" className="whitespace-normal text-sm text-destructive">{rateError}</p>}
    </div>
  );
}
