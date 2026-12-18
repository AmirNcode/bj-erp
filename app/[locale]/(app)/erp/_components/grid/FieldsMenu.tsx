'use client';

import { useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { EyeOff, GripVertical } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { moveInList } from '@/lib/erp/columnMove';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import type { PrefsChange } from '@/lib/erp/prefs';
import { isAutomatic, type ErpField, type GridPrefs } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { MenuPopover } from './pickers';

type PanelProps = {
  fields: ErpField[]; // active fields, by position
  primaryId: string;
  prefs: GridPrefs;
  locale: 'fa' | 'en';
  onChange: (c: PrefsChange) => void;
  /** Builders only: saves the order for everyone; resolves to an error sentence, or null. */
  onOrder?: (ids: string[]) => Promise<string | null>;
};

const EDGE = 32; // px from the list's edge where a drag scrolls it

export const hiddenCount = (fields: ErpField[], prefs: GridPrefs, primaryId: string): number =>
  fields.filter((f) => f.active && f.id !== primaryId && prefs.hidden.includes(f.id)).length;

export function FieldsMenu(p: PanelProps) {
  const t = useTranslations('erp.grid');
  const n = hiddenCount(p.fields, p.prefs, p.primaryId);
  return (
    <MenuPopover icon={<EyeOff aria-hidden="true" />} label={n > 0 ? t('hiddenN', { n: p.locale === 'fa' ? (formatNumber(n, 0, 'fa') as unknown as number) : n }) : t('hide')} active={n > 0} count={0}
      className="flex w-[min(92vw,22rem)] flex-col overflow-hidden">
      <FieldsPanel {...p} />
    </MenuPopover>
  );
}

/** Show / hide (at once, only for this person) and, for builders, the column order (on Apply, for everyone). */
export function FieldsPanel({ fields, primaryId, prefs, locale, onChange, onOrder }: PanelProps) {
  const t = useTranslations('erp.grid');
  const active = fields.filter((f) => f.active);
  const primary = active.find((f) => f.id === primaryId);
  const saved = active.filter((f) => f.id !== primaryId).map((f) => f.id);
  const [draft, setDraft] = useState<string[] | null>(null);
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [said, setSaid] = useState('');
  const listRef = useRef<HTMLUListElement>(null);
  const drag = useRef<{ id: string; pointerId: number; y: number; frame: number } | null>(null);
  const [drop, setDrop] = useState<{ id: string; at: number } | null>(null);

  // Fields added or retired while the menu is open join or leave the draft.
  const order = draft ? [...draft.filter((id) => saved.includes(id)), ...saved.filter((id) => !draft.includes(id))] : saved;
  const changed = order.some((id, i) => id !== saved[i]);
  const rows = order.map((id) => active.find((f) => f.id === id)!);

  useEffect(() => () => { if (drag.current) cancelAnimationFrame(drag.current.frame); }, []);

  const move = (id: string, at: number) => {
    const next = moveInList(order, id, at);
    if (next === order) return;
    setError(null);
    setDraft(next);
    const f = active.find((x) => x.id === id)!;
    setSaid(t('fieldMoved', { name: erpLabel(f, locale), n: formatNumber(next.indexOf(id) + 1, 0, locale), total: formatNumber(next.length, 0, locale) }));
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
  const apply = async () => {
    if (!onOrder) return;
    setSaving(true);
    setError(null);
    const err = await onOrder(order);
    setSaving(false);
    if (err) setError(err);
    else setDraft(null);
  };

  const from = drop ? order.indexOf(drop.id) : -1;
  const line = drop && drop.at !== from && drop.at !== from + 1 ? drop.at : null;

  const check = (f: ErpField) => {
    const isPrimary = f.id === primaryId;
    const auto = isAutomatic(f.type);
    return (
      <label className="flex min-h-9 min-w-0 flex-1 items-center gap-2 text-sm max-md:min-h-11">
        <input
          type="checkbox"
          className="size-4 shrink-0 accent-primary"
          checked={isPrimary || (auto ? (prefs.shown ?? []).includes(f.id) : !prefs.hidden.includes(f.id))}
          disabled={isPrimary}
          onChange={() => onChange({ kind: 'hide_toggle', field: f.id, automatic: auto })}
        />
        <span className="truncate">{erpLabel(f, locale)}</span>
        {isPrimary && <span className="text-xs text-muted-foreground">{t('primaryAlwaysShown')}</span>}
      </label>
    );
  };

  return (
    <div className="flex min-h-0 flex-col">
      <ul ref={listRef} className="flex min-h-0 flex-col overflow-y-auto max-md:max-h-[50dvh]">
        {primary && <li className={cn('flex shrink-0', onOrder && 'ps-9 max-md:ps-12')}>{check(primary)}</li>}
        {rows.map((f, i) => (
          <li key={f.id} data-field={f.id} className={cn('relative flex shrink-0 items-center gap-1', drop?.id === f.id && 'opacity-60')}>
            {line === i && <span aria-hidden="true" className="pointer-events-none absolute inset-x-0 top-0 h-0.5 bg-primary" />}
            {line === rows.length && i === rows.length - 1 && (
              <span aria-hidden="true" className="pointer-events-none absolute inset-x-0 bottom-0 h-0.5 bg-primary" />
            )}
            {onOrder && (
              <button
                type="button"
                disabled={saving}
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
            )}
            {check(f)}
          </li>
        ))}
      </ul>
      <p className="sr-only" aria-live="polite">{said}</p>
      <div className="mt-2 flex shrink-0 flex-col gap-2">
        {onOrder && <p className="text-xs text-muted-foreground">{t('orderNote')}</p>}
        {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
        <div className="flex items-center justify-between gap-2">
          <Button type="button" variant="outline" className="max-md:h-11"
            onClick={() => onChange({ kind: 'show_all', automatic: active.filter((f) => isAutomatic(f.type)).map((f) => f.id) })}>
            {t('showAll')}
          </Button>
          {onOrder && (
            <Button type="button" className="max-md:h-11" disabled={!changed} pending={saving} onClick={() => void apply()}>
              {t('applyOrder')}
            </Button>
          )}
        </div>
      </div>
    </div>
  );
}
