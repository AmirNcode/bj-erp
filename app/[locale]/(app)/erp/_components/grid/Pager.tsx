'use client';

import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { formatNumber } from '@/lib/erp/format';

/** `page` is 1-based. Previous / Next are hidden when there is nowhere to go. */
export function Pager({ page, pageSize, total, locale, onPage, compact = false }: {
  page: number; pageSize: number; total: number; locale: 'fa' | 'en'; onPage: (p: number) => void;
  /** Grid footer: small buttons, no own count line. */
  compact?: boolean;
}) {
  const t = useTranslations('erp.grid');
  if (total === 0) return null;
  const from = (page - 1) * pageSize + 1;
  const to = Math.min(total, page * pageSize);
  const last = page * pageSize >= total;
  const n = (v: number) => formatNumber(v, 0, locale);
  if (compact) {
    return (
      <nav aria-label={t('pager', { from: n(from), to: n(to), total: n(total) })} className="flex items-center gap-1">
        {page > 1 && <Button type="button" variant="ghost" size="xs" onClick={() => onPage(page - 1)}>{t('previous')}</Button>}
        <span className="tabular-nums">{t('pager', { from: n(from), to: n(to), total: n(total) })}</span>
        {!last && <Button type="button" variant="ghost" size="xs" onClick={() => onPage(page + 1)}>{t('next')}</Button>}
      </nav>
    );
  }
  return (
    <nav aria-label={t('pager', { from: n(from), to: n(to), total: n(total) })} className="flex flex-wrap items-center justify-between gap-2">
      <p className="text-sm tabular-nums text-muted-foreground" aria-live="polite">
        {t('pager', { from: n(from), to: n(to), total: n(total) })}
      </p>
      <div className="flex gap-2">
        {page > 1 && (
          <Button type="button" variant="outline" className="max-md:h-11" onClick={() => onPage(page - 1)}>
            {t('previous')}
          </Button>
        )}
        {!last && (
          <Button type="button" variant="outline" className="max-md:h-11" onClick={() => onPage(page + 1)}>
            {t('next')}
          </Button>
        )}
      </div>
    </nav>
  );
}
