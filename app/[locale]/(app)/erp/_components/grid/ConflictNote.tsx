'use client';

import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { displayCell, erpLabel } from '@/lib/erp/format';
import { formatPersianConsentTimestamp } from '@/lib/i18n/format';
import type { ConflictItem, ErpField } from '@/lib/erp/types';
import { useErpBoot } from '../ErpBootContext';
import type { TableCtx } from './types';

/** Someone else changed this cell first: shows their value and lets the user keep it or re-apply their own. */
export function ConflictNote({ item, field, ctx, onKeepTheirs, onUseMine }: {
  item: ConflictItem; field: ErpField; ctx: Pick<TableCtx, 'locale' | 'people' | 'currencies'>; onKeepTheirs: () => void; onUseMine: () => void;
}) {
  const t = useTranslations('erp.edit');
  const { places } = useErpBoot();
  const tLinks = useTranslations('erp.links');
  const time = formatPersianConsentTimestamp(item.at, ctx.locale);
  const message = field.type === 'link'
    ? tLinks('conflictNote', { name: item.actor_name, time })
    : t('conflictNote', {
      name: item.actor_name, time,
      value: displayCell(field, item.value ?? undefined, { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places }) || '—',
    });
  return (
    <div role="alert" data-conflict className="mt-1 grid gap-1 whitespace-normal text-xs" aria-label={erpLabel(field, ctx.locale)}>
      <p className="text-destructive">{message}</p>
      <div className="flex flex-wrap gap-1.5">
        <Button type="button" variant="outline" size="sm" onClick={onKeepTheirs}>{t('keepTheirs')}</Button>
        <Button type="button" variant="outline" size="sm" onClick={onUseMine}>{t('useMine')}</Button>
      </div>
    </div>
  );
}
