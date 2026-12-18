'use client';

import { useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Columns3, GripVertical } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { moveInList } from '@/lib/erp/columnMove';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import { byOrder, type PrefsChange } from '@/lib/erp/prefs';
import { isAutomatic, type ErpField, type GridPrefs } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { ModalContent } from '../ErpModal';

type PanelProps = {
  fields: ErpField[]; // active fields, by position
  primaryId: string;
  prefs: GridPrefs;
  locale: 'fa' | 'en';
  onChange: (c: PrefsChange) => void;
  /** Called after Apply or Cancel (closes the dialog). */
  onDone?: () => void;
};

const EDGE = 32; // px from the list's edge where a drag scrolls it

export const hiddenCount = (fields: ErpField[], prefs: GridPrefs, primaryId: string): number =>
  fields.filter((f) => f.active && f.id !== primaryId && !isAutomatic(f.type) && prefs.hidden.includes(f.id)).length;

/**
 * "Manage fields" (replaces Hide fields + Arrange columns): one dialog to drag the columns into order and tick
 * which are shown. Nothing changes until Apply; saved like every view choice (the view for its owner, else the
 * person's own copy). The primary field stays first and always shown.
 */
export function ManageFields(p: PanelProps & { inView: boolean; className?: string }) {
  const t = useTranslations('erp.grid');
  const tv = useTranslations('erp.views');
  const [open, setOpen] = useState(false);
  const n = hiddenCount(p.fields, p.prefs, p.primaryId);
  return (
    <>
      <button
        type="button"
        aria-pressed={n > 0}
        onClick={() => setOpen(true)}
        className={cn(
          'inline-flex h-8 shrink-0 items-center gap-1.5 whitespace-nowrap rounded-sm px-2.5 text-13 outline-none transition-colors focus-visible:ring-[3px] focus-visible:ring-ring/50 [&_svg]:size-4 max-md:h-11',
          n > 0 ? 'bg-secondary font-medium text-primary' : 'text-foreground/80 hover:bg-band',
          p.className,
        )}
      >
        <Columns3 aria-hidden="true" />
        {t('manage')}
        {n > 0 && (
          <span className="rounded-sm bg-background px-1.5 text-11 font-semibold tabular-nums text-primary">
            {t('hiddenShort', { n: formatNumber(n, 0, p.locale) })}
          </span>
        )}
      </button>
      <Dialog open={open} onOpenChange={setOpen}>
        <ModalContent className="sm:max-w-[460px]">
          <DialogHeader>
            <DialogTitle>{t('manage')}</DialogTitle>
            <DialogDescription>{t('manageIntro')} {p.inView ? tv('arrangeNote') : tv('arrangeNoteDefault')}</DialogDescription>
          </DialogHeader>
          {open && <FieldsPanel {...p} onDone={() => setOpen(false)} />}
        </ModalContent>
      </Dialog>
    </>
  );
}

/** Draft of order + show / hide; Apply sends one `fields_set` change. */
export function FieldsPanel({ fields, primaryId, prefs, locale, onChange, onDone }: PanelProps) {
  const t = useTranslations('erp.grid');
  const tv = useTranslations('erp.views');
  const active = fields.filter((f) => f.active);
  const primary = active.find((f) => f.id === primaryId);
  const savedOrder = active.filter((f) => f.id !== primaryId).sort(byOrder(prefs.order)).map((f) => f.id);
  const savedHidden = prefs.hidden.filter((id) => active.some((f) => f.id === id && !isAutomatic(f.type)));
  const savedShown = (prefs.shown ?? []).filter((id) => active.some((f) => f.id === id && isAutomatic(f.type)));

  const [order, setOrder] = useState<string[]>(savedOrder);
  const [hidden, setHidden] = useState<string[]>(savedHidden);
  const [shown, setShown] = useState<string[]>(savedShown);
  const [said, setSaid] = useState('');
  const listRef = useRef<HTMLUListElement>(null);
  const drag = useRef<{ id: string; pointerId: number; y: number; frame: number } | null>(null);
  const [drop, setDrop] = useState<{ id: string; at: number } | null>(null);

  const same = (a: string[], b: string[]) => a.length === b.length && a.every((x) => b.includes(x));
  const changed = order.some((id, i) => id !== savedOrder[i]) || !same(hidden, savedHidden) || !same(shown, savedShown);
  const rows = order.map((id) => active.find((f) => f.id === id)).filter((f): f is ErpField => Boolean(f));

  useEffect(() => () => { if (drag.current) cancelAnimationFrame(drag.current.frame); }, []);

  const move = (id: string, at: number) => {
    const next = moveInList(order, id, at);
    if (next === order) return;
    setOrder(next);
    const f = active.find((x) => x.id === id)!;
    setSaid(t('fieldMoved', { name: erpLabel(f, locale), n: formatNumber(next.indexOf(id) + 2, 0, locale), total: formatNumber(next.length + 1, 0, locale) }));
    requestAnimationFrame(() => document.querySelector<HTMLElement>(`[data-move="${id}"]`)?.focus());
  };
  const insertAtY = (y: number) => {
    const els = [...(listRef.current?.querySelectorAll<HTMLElement>('[data-field]') ?? [])];
    const i = els.findIndex((el) => { const r = el.getBoundingClientRect(); return y < r.top + r.height / 2; });
    return i < 0 ? els.length : i;
  };
  // Runs each frame of a drag, so a pointer held at the edge keeps a long list scrolling.
  const follow = () => {
    const d = drag.current;
    const list = listRef.current;
    if (!d || !list) return;
    const r = list.getBoundingClientRect();
    if (d.y < r.top + EDGE) list.scrollTop -= 8;
    else if (d.y > r.bottom - EDGE) list.scrollTop += 8;
    const at = insertAtY(d.y);
    setDrop((cur) => (cur?.id === d.id && cur.at === at ? cur : { id: d.id, at }));
    d.frame = requestAnimationFrame(follow);
  };
  const endDrag = (y: number | null) => {
    const d = drag.current;
    if (!d) return;
    cancelAnimationFrame(d.frame);
    drag.current = null;
    setDrop(null);
    if (y !== null) move(d.id, insertAtY(y));
  };

  const isShown = (f: ErpField) => (isAutomatic(f.type) ? shown.includes(f.id) : !hidden.includes(f.id));
  const toggle = (f: ErpField) => {
    const flip = (list: string[]) => (list.includes(f.id) ? list.filter((x) => x !== f.id) : [...list, f.id]);
    if (isAutomatic(f.type)) setShown(flip); else setHidden(flip);
  };

  const from = drop ? order.indexOf(drop.id) : -1;
  const line = drop && drop.at !== from && drop.at !== from + 1 ? drop.at : null;

  const check = (f: ErpField) => {
    const isPrimary = f.id === primaryId;
    return (
      <label className="flex min-h-10 min-w-0 flex-1 items-center gap-2.5 text-sm max-md:min-h-11">
        <input
          type="checkbox"
          className="size-4 shrink-0 accent-primary"
          checked={isPrimary || isShown(f)}
          disabled={isPrimary}
          onChange={() => toggle(f)}
        />
        <span className={cn('truncate', !isPrimary && !isShown(f) && 'text-muted-foreground')}>{erpLabel(f, locale)}</span>
        {isPrimary && <span className="ms-auto shrink-0 text-xs text-muted-foreground">{t('primaryAlwaysShown')}</span>}
      </label>
    );
  };

  return (
    <div className="flex min-h-0 flex-col gap-3">
      <ul ref={listRef} className="-mx-1 flex max-h-[55dvh] min-h-0 flex-col gap-px overflow-y-auto px-1">
        {primary && (
          <li className="flex shrink-0 items-center gap-1 rounded-sm bg-band/60 pe-3 ps-9 max-md:ps-12">{check(primary)}</li>
        )}
        {rows.map((f, i) => (
          <li key={f.id} data-field={f.id}
            className={cn('relative flex shrink-0 items-center gap-1 rounded-sm border border-border bg-background pe-3', drop?.id === f.id && 'opacity-60')}>
            {line === i && <span aria-hidden="true" className="pointer-events-none absolute inset-x-0 -top-px h-0.5 bg-primary" />}
            {line === rows.length && i === rows.length - 1 && (
              <span aria-hidden="true" className="pointer-events-none absolute inset-x-0 -bottom-px h-0.5 bg-primary" />
            )}
            <button
              type="button"
              data-move={f.id}
              aria-label={t('moveField', { name: erpLabel(f, locale) })}
              title={t('moveFieldHint')}
              className="inline-flex size-8 shrink-0 cursor-grab touch-none items-center justify-center rounded-sm text-muted-foreground outline-none select-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-inset focus-visible:ring-ring/50 active:cursor-grabbing max-md:size-11"
              onKeyDown={(e) => {
                if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return;
                e.preventDefault();
                if (e.key === 'ArrowUp' ? i > 0 : i < rows.length - 1) move(f.id, e.key === 'ArrowUp' ? i - 1 : i + 2);
              }}
              onPointerDown={(e) => {
                if (e.button !== 0 || drag.current) return;
                e.currentTarget.setPointerCapture(e.pointerId);
                drag.current = { id: f.id, pointerId: e.pointerId, y: e.clientY, frame: requestAnimationFrame(follow) };
              }}
              onPointerMove={(e) => { if (drag.current?.pointerId === e.pointerId) drag.current.y = e.clientY; }}
              onPointerUp={(e) => { if (drag.current?.pointerId === e.pointerId) endDrag(e.clientY); }}
              onPointerCancel={() => endDrag(null)}
            >
              <GripVertical className="size-4" aria-hidden="true" />
            </button>
            {check(f)}
          </li>
        ))}
      </ul>
      <p className="sr-only" aria-live="polite">{said}</p>
      <DialogFooter className="gap-2 sm:justify-between">
        <div className="flex gap-2">
          <Button type="button" variant="ghost" className="max-md:h-11"
            onClick={() => setOrder(active.filter((f) => f.id !== primaryId).map((f) => f.id))}>
            {tv('resetOrder')}
          </Button>
          <Button type="button" variant="ghost" className="max-md:h-11"
            onClick={() => { setHidden([]); setShown(active.filter((f) => isAutomatic(f.type)).map((f) => f.id)); }}>
            {t('showAll')}
          </Button>
        </div>
        <div className="flex gap-2">
          <Button type="button" variant="outline" className="max-md:h-11" onClick={() => onDone?.()}>{tv('cancel')}</Button>
          <Button type="button" className="max-md:h-11" disabled={!changed}
            onClick={() => { onChange({ kind: 'fields_set', order, hidden, shown }); onDone?.(); }}>
            {tv('apply')}
          </Button>
        </div>
      </DialogFooter>
    </div>
  );
}
