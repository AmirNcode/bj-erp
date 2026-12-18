'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { ArrowDown, ArrowUp, Columns3 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { erpLabel } from '@/lib/erp/format';
import { byOrder } from '@/lib/erp/prefs';
import { isAutomatic, type ErpField, type GridPrefs } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { ModalContent } from '../ErpModal';

/**
 * Arrange columns: the order of every field but the first (it stays pinned first). Saved in the view,
 * or for the person alone when no view is picked. Up / down buttons, or Alt + arrow keys on a row.
 */
export function ArrangeColumns({ fields, primaryId, prefs, locale, inView, onApply }: {
  fields: ErpField[]; primaryId: string; prefs: GridPrefs; locale: 'fa' | 'en'; inView: boolean;
  onApply: (order: string[]) => void;
}) {
  const t = useTranslations('erp.views');
  const [open, setOpen] = useState(false);
  const start = () => fields.filter((f) => f.active && f.id !== primaryId).sort(byOrder(prefs.order)).map((f) => f.id);
  const [ids, setIds] = useState<string[]>(start);
  const byId = new Map(fields.map((f) => [f.id, f]));
  const hidden = (f: ErpField) => (isAutomatic(f.type) ? !(prefs.shown ?? []).includes(f.id) : prefs.hidden.includes(f.id));

  const move = (i: number, d: -1 | 1) => {
    const j = i + d;
    if (j < 0 || j >= ids.length) return;
    const next = [...ids];
    [next[i], next[j]] = [next[j], next[i]];
    setIds(next);
    // Keep focus on the moved row's own button.
    requestAnimationFrame(() => document.querySelector<HTMLElement>(`[data-arrange="${next[j]}"]`)?.focus());
  };

  return (
    <>
      <button
        type="button"
        onClick={() => { setIds(start()); setOpen(true); }}
        className="inline-flex h-8 shrink-0 items-center gap-1.5 whitespace-nowrap rounded-sm px-2.5 text-13 text-foreground/80 outline-none hover:bg-band focus-visible:ring-[3px] focus-visible:ring-ring/50 [&_svg]:size-4"
      >
        <Columns3 aria-hidden="true" />
        {t('arrange')}
      </button>
      <Dialog open={open} onOpenChange={setOpen}>
        <ModalContent className="sm:max-w-[440px]">
          <DialogHeader>
            <DialogTitle>{t('arrange')}</DialogTitle>
            <DialogDescription>{inView ? t('arrangeNote') : t('arrangeNoteDefault')} {t('arrangeKeys')}</DialogDescription>
          </DialogHeader>
          <ol className="-mx-1 flex max-h-[55dvh] flex-col gap-px overflow-auto px-1">
            {ids.map((id, i) => {
              const f = byId.get(id);
              if (!f) return null;
              const name = erpLabel(f, locale);
              return (
                <li
                  key={id}
                  data-arrange={id}
                  tabIndex={0}
                  onKeyDown={(e) => {
                    if (!e.altKey) return;
                    if (e.key === 'ArrowUp') { e.preventDefault(); move(i, -1); }
                    if (e.key === 'ArrowDown') { e.preventDefault(); move(i, 1); }
                  }}
                  className="flex h-10 items-center gap-2 rounded-sm border border-border bg-background ps-3 pe-1 text-sm outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50"
                >
                  <span className="w-6 text-xs tabular-nums text-muted-foreground">{new Intl.NumberFormat(locale === 'fa' ? 'fa-IR' : 'en-US').format(i + 2)}</span>
                  <span className={cn('min-w-0 flex-1 truncate', hidden(f) && 'text-muted-foreground')}>{name}</span>
                  <Button type="button" variant="ghost" size="icon-sm" aria-label={t('moveUp', { name })} disabled={i === 0} onClick={() => move(i, -1)}>
                    <ArrowUp aria-hidden="true" />
                  </Button>
                  <Button type="button" variant="ghost" size="icon-sm" aria-label={t('moveDown', { name })} disabled={i === ids.length - 1} onClick={() => move(i, 1)}>
                    <ArrowDown aria-hidden="true" />
                  </Button>
                </li>
              );
            })}
          </ol>
          <DialogFooter className="sm:justify-between">
            <Button type="button" variant="ghost" onClick={() => { onApply([]); setOpen(false); }}>{t('resetOrder')}</Button>
            <div className="flex gap-2">
              <Button type="button" variant="outline" onClick={() => setOpen(false)}>{t('cancel')}</Button>
              <Button type="button" onClick={() => { onApply(ids); setOpen(false); }}>{t('apply')}</Button>
            </div>
          </DialogFooter>
        </ModalContent>
      </Dialog>
    </>
  );
}
