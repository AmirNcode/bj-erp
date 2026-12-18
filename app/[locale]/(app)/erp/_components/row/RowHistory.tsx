'use client';

import { erpLabel } from '@/lib/erp/format';
import { useCallback, useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { erpRowHistory } from '@/lib/actions/erp';
import { historyLine } from '@/lib/erp/history';
import { formatPersianConsentTimestamp } from '@/lib/i18n/format';
import type { HistoryEntry } from '@/lib/erp/types';
import { ListSkeleton } from '@/components/Skeletons';
import type { TableCtx } from '../grid/types';

const PAGE = 50;

/**
 * This row's change log, newest first (spec A9). `version` is the row version: a save in the
 * Fields tab reloads the first page so the new entry shows without losing the tab's state.
 */
export function RowHistory({ ctx, rowId, version }: { ctx: TableCtx; rowId: string; version: number }) {
  const t = useTranslations('erp');
  const [entries, setEntries] = useState<HistoryEntry[] | null>(null);
  const [more, setMore] = useState(false);
  const [failed, setFailed] = useState(false);
  const [paging, setPaging] = useState(false);
  const addPeople = useRef(ctx.addPeople);
  useEffect(() => { addPeople.current = ctx.addPeople; });

  useEffect(() => {
    let live = true;
    void erpRowHistory(rowId).then((r) => {
      if (!live) return;
      if (r.ok) {
        setEntries(r.data);
        setMore(r.data.length >= PAGE);
        setFailed(false);
      } else setFailed(true);
    });
    return () => { live = false; };
  }, [rowId, version]);

  const loadMore = useCallback(async () => {
    const last = entries?.[entries.length - 1];
    if (!last) return;
    setPaging(true);
    const r = await erpRowHistory(rowId, last.seq);
    setPaging(false);
    if (r.ok) {
      setEntries((cur) => [...(cur ?? []), ...r.data]);
      setMore(r.data.length >= PAGE);
    } else setFailed(true);
  }, [entries, rowId]);

  if (failed && !entries) return <p role="alert" className="text-sm text-destructive">{t('row.loadError')}</p>;
  if (!entries) return <ListSkeleton />;
  if (entries.length === 0) return <p className="max-w-prose text-sm text-muted-foreground">{t('row.noHistory')}</p>;

  const lctx = { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places, linked: ctx.table.linked };
  const sep = ctx.locale === 'fa' ? '، ' : ', ';
  const names = (xs: { label: string; deleted: boolean }[]) =>
    xs.map((x) => (x.deleted ? `${x.label} ${t('links.deletedRow')}` : x.label)).join(sep);
  return (
    <div className="grid gap-4">
      <ol className="grid">
        {entries.map((e) => {
          const line = historyLine(e, ctx.table.fields, lctx);
          const field = line.retired ? t('row.retiredField', { field: line.field || '—' }) : line.field;
          return (
            <li key={e.seq} className="flex gap-3 border-b border-border py-3 text-sm last:border-b-0">
              <span aria-hidden="true" className="mt-0.5 inline-flex size-7 shrink-0 items-center justify-center rounded-full bg-secondary text-xs font-semibold text-primary">
                {(e.actor_name || '?').trim().charAt(0)}
              </span>
              <div className="grid min-w-0 flex-1 gap-0.5">
              <p className="font-medium">
                {line.kind === 'create' && t('row.created', { name: e.actor_name })}
                {line.kind === 'delete' && t('row.deleted', { name: e.actor_name })}
                {line.kind === 'update' && t('row.changed', { name: e.actor_name, field })}
              </p>
              {e.form && (
                <p className="text-xs text-muted-foreground">
                  {t('row.viaForm', { name: erpLabel(e.form, ctx.locale) })}
                  {!e.form.active && ` ${t('row.retiredForm')}`}
                </p>
              )}
              {e.automation && (
                <p className="text-xs text-muted-foreground">
                  {t('auto.by', { name: erpLabel(e.automation, ctx.locale) })}
                  {!e.automation.active && ` ${t('auto.ruleOff')}`}
                </p>
              )}
              {line.links && (
                <p className="whitespace-normal break-words">
                  {[
                    line.links.added.length > 0 && t('links.added', { names: names(line.links.added) }),
                    line.links.removed.length > 0 && t('links.removed', { names: names(line.links.removed) }),
                    line.links.reordered && t('links.reordered'),
                  ].filter(Boolean).join(' · ')}
                </p>
              )}
              {line.kind === 'update' && !line.links && (
                <p className="whitespace-normal break-words">{t('row.change', { from: line.from, to: line.to })}</p>
              )}
              <p className="text-xs tabular-nums text-muted-foreground">{formatPersianConsentTimestamp(e.at, ctx.locale)}</p>
              </div>
            </li>
          );
        })}
      </ol>
      {failed && <p role="alert" className="text-sm text-destructive">{t('row.loadError')}</p>}
      {more && (
        <Button type="button" variant="outline" pending={paging} onClick={loadMore} className="justify-self-start max-md:h-11">
          {t('row.loadMore')}
        </Button>
      )}
    </div>
  );
}
