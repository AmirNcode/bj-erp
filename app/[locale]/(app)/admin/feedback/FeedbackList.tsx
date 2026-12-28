'use client';

import { useEffect, useState, useTransition } from 'react';
import { Bookmark, BookmarkCheck, ChevronDown } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { EmptyState } from '@/components/EmptyState';
import { Button } from '@/components/ui/button';
import { clearFeedback, getFeedback, setFeedbackSaved } from '@/lib/actions/admin-feedback';
import { ADMIN_LOCALE } from '@/lib/admin/locale';
import type { FeedbackItem, FeedbackPage } from '@/lib/admin/types';
import { formatPersianConsentTimestamp } from '@/lib/i18n/format';
import { ClearFeedback } from './ClearFeedback';

const DETAILS = ['page', 'locale', 'screen', 'window', 'display', 'user_agent', 'app_version'] as const;
const MB = 1_048_576;

/**
 * Loads its own data, so no report is kept in the browser's page cache. `stamp` changes with every page
 * load and refresh, and the list then starts again from the first page.
 */
export function FeedbackList({ stamp }: { stamp: string }) {
  const t = useTranslations('admin.feedback');
  // `newest` comes from the first page only: Clear must never reach an item the admin has not been shown.
  const [page, setPage] = useState<FeedbackPage | null>(null);
  const [error, setError] = useState('');
  const [busy, startTransition] = useTransition();

  useEffect(() => {
    let current = true;
    getFeedback(null)
      .then((result) => {
        if (!current) return;
        if (result.ok) setPage(result.page);
        setError(result.ok ? '' : result.error);
      })
      .catch(() => current && setError(t('failed')));
    return () => { current = false; };
  }, [stamp, t]);

  function run(action: () => Promise<string | null>) {
    setError('');
    startTransition(async () => {
      try {
        setError((await action()) ?? '');
      } catch {
        setError(t('failed'));
      }
    });
  }

  const toggle = (item: FeedbackItem) =>
    run(async () => {
      const result = await setFeedbackSaved(item.id, !item.saved);
      if (!result.ok) return result.error;
      setPage((p) => {
        // A refresh meanwhile may already contain the change.
        if (p?.items.find((i) => i.id === item.id)?.saved !== item.saved) return p;
        return {
          ...p,
          items: p.items.map((i) => (i.id === item.id ? { ...i, saved: !item.saved } : i)),
          unsaved: p.unsaved + (item.saved ? 1 : -1),
        };
      });
      return null;
    });

  const more = () =>
    run(async () => {
      if (!page) return null;
      const result = await getFeedback(page.next);
      if (!result.ok) return result.error;
      // Not onto a list that a refresh has replaced meanwhile.
      setPage((p) => (p?.next !== page.next ? p : { ...result.page, items: [...p.items, ...result.page.items], newest: p.newest }));
      return null;
    });

  const clear = () =>
    run(async () => {
      if (!page?.newest) return null;
      const cleared = await clearFeedback(page.newest);
      if (!cleared.ok) return cleared.error;
      const result = await getFeedback(null);
      if (!result.ok) return result.error;
      setPage(result.page);
      return null;
    });

  if (!page) {
    return error
      ? <p role="alert" className="text-sm text-destructive">{error}</p>
      : <p role="status" className="text-sm text-muted-foreground">{t('loading')}</p>;
  }

  return (
    // rr-block: usage recordings must never contain a report.
    <div className="rr-block flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <p className="text-xs text-muted-foreground">{t('space', { used: Math.ceil(page.image_bytes / MB) })}</p>
        <ClearFeedback count={page.unsaved} pending={busy} onConfirm={clear} />
      </div>
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      {page.items.length === 0 ? <EmptyState message={t('none')} /> : (
        <ul className="divide-y divide-border">
          {page.items.map((item) => (
            <li key={item.id} data-testid="feedback-row" className="flex flex-col gap-3 py-4 first:pt-0">
              <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-sm">
                <bdi className="font-semibold">{item.name ?? '—'}</bdi>
                <span className="font-mono text-xs text-muted-foreground">{item.personnel_no ?? '—'}</span>
                <span className="text-xs text-muted-foreground">
                  {formatPersianConsentTimestamp(item.created_at, ADMIN_LOCALE)}
                </span>
                <span className="font-mono text-xs text-muted-foreground" title={t('reference')}>
                  {item.id.slice(0, 8)}
                </span>
                <Button
                  variant={item.saved ? 'secondary' : 'outline'}
                  size="sm"
                  className="ms-auto"
                  aria-pressed={item.saved}
                  pending={busy}
                  onClick={() => toggle(item)}
                  data-testid="feedback-save"
                >
                  {item.saved ? <BookmarkCheck aria-hidden /> : <Bookmark aria-hidden />}
                  {item.saved ? t('saved') : t('save')}
                </Button>
              </div>
              <p dir="auto" className="w-fit max-w-prose whitespace-pre-wrap text-start text-sm [overflow-wrap:anywhere]">
                {item.body}
              </p>
              {item.images.length > 0 && (
                <div className="flex flex-wrap gap-3">
                  {item.images.map((n) => {
                    const src = `/api/feedback/${item.id}/${n}`;
                    return (
                      <a key={n} href={src} target="_blank" rel="noreferrer"
                        className="rounded-md outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50">
                        {/* Never next/image: its optimizer would keep a copy of a private picture. */}
                        {/* eslint-disable-next-line @next/next/no-img-element */}
                        <img src={src} alt={t('image', { n })} loading="lazy"
                          className="size-28 rounded-md border border-border object-cover object-top" />
                      </a>
                    );
                  })}
                </div>
              )}
              <details className="group text-xs">
                <summary className="flex w-fit cursor-pointer list-none items-center gap-1 rounded-md py-1 text-muted-foreground hover:text-foreground focus-visible:ring-[3px] focus-visible:ring-ring/50 focus-visible:outline-none [&::-webkit-details-marker]:hidden">
                  <ChevronDown aria-hidden="true" className="size-3.5 transition-transform group-open:rotate-180" />
                  {t('details')}
                </summary>
                <dl className="mt-1 grid grid-cols-[auto_minmax(0,1fr)] gap-x-4 gap-y-1">
                  {DETAILS.filter((key) => item.meta[key]).map((key) => (
                    <div key={key} className="contents">
                      <dt className="text-muted-foreground">{t(`meta.${key}`)}</dt>
                      <dd className="[overflow-wrap:anywhere]">{item.meta[key]}</dd>
                    </div>
                  ))}
                </dl>
              </details>
            </li>
          ))}
        </ul>
      )}
      {page.next && (
        <Button variant="outline" className="self-center" pending={busy} onClick={more} data-testid="feedback-more">
          {t('more')}
        </Button>
      )}
    </div>
  );
}
