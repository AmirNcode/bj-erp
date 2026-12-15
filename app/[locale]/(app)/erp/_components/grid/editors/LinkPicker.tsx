'use client';

import { useErpBoot } from '../../ErpBootContext';
import { erpLabel } from '@/lib/erp/format';
import { useEffect, useId, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Popover } from 'radix-ui';
import { Check, ChevronDown } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { erpLinkOptions } from '@/lib/actions/erp';
import { applyPick, linkRefLabel } from '@/lib/erp/links';
import type { ErpCurrency, ErpField, LinkOption, LinkRef, LinkedTable, Person } from '@/lib/erp/types';
import { cn } from '@/lib/utils';

export type LinkPickResult = { ids: string[]; added: string[]; removed: string[]; labels: Record<string, string> };

const triggerClass =
  'flex h-9 w-full items-center justify-between gap-2 rounded-md border border-input bg-transparent px-3 text-start text-base outline-none transition-[color,box-shadow] focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11';

/**
 * Picks rows of the linked table (grid cell editor, filter value). Opens at once.
 * Changes are measured against server truth: a reverse cell holds only its first 50 rows, so rows the
 * server flags `linked` count as already chosen (spec C10). `onDone` runs once; closing otherwise cancels.
 */
export function LinkPicker({ field, target, rowId, selected, multiple, locale, people, currencies, canClear = true, labels, onDone, onCancel }: {
  field: ErpField; target: LinkedTable | undefined; rowId: string | null; selected: LinkRef[]; multiple: boolean;
  locale: 'fa' | 'en'; people: Record<string, Person>; currencies: ErpCurrency[]; canClear?: boolean;
  /** Names already known for the `selected` ids (a filter value kept as ids only). */
  labels?: Record<string, string>;
  onDone: (r: LinkPickResult) => void; onCancel: () => void;
}) {
  const t = useTranslations('erp');
  const { places } = useErpBoot();
  const uid = useId();
  const listId = `${uid}-list`;
  const optId = (i: number) => `${uid}-opt-${i}`;
  const primary = target?.fields.find((f) => f.id === target.primary_field_id);
  const label = (ref: LinkRef) => linkRefLabel(ref, primary, { locale, people, currencies, places });
  const tableName = target ? erpLabel(target, locale) : '';

  const [query, setQuery] = useState('');
  const [options, setOptions] = useState<LinkOption[]>([]);
  const [more, setMore] = useState(false);
  const [loading, setLoading] = useState(true);
  const [failed, setFailed] = useState(false);
  const [active, setActive] = useState(0);
  const [chosen, setChosen] = useState<string[]>(() => selected.map((r) => r.id));
  const initial = useRef<string[]>(selected.map((r) => r.id));
  const touched = useRef<Set<string>>(new Set());
  // id -> name of every row seen (the state copy renders, the ref copy serves `finish`).
  const [names, setNames] = useState<Record<string, string>>(
    () => Object.fromEntries(selected.map((r) => [r.id, labels?.[r.id] ?? label(r)])),
  );
  const known = useRef<Map<string, string>>(new Map(Object.entries(names)));
  const done = useRef(false);
  const labelRef = useRef(label);
  useEffect(() => { labelRef.current = label; });

  /** Loads one page (offset 0 = a fresh search). Called from timers / clicks only. */
  const load = (q: string, offset: number, isCurrent: () => boolean = () => true) => {
    setLoading(true);
    setFailed(false);
    void erpLinkOptions(field.id, q, offset, rowId ?? undefined).then((r) => {
      if (!isCurrent()) return;
      setLoading(false);
      if (!r.ok) { setFailed(true); return; }
      const flagged = r.data.rows.filter((o) => o.linked).map((o) => o.id);
      for (const o of r.data.rows) known.current.set(o.id, labelRef.current(o));
      setNames(Object.fromEntries(known.current));
      const fresh = flagged.filter((id) => !initial.current.includes(id));
      if (fresh.length) {
        initial.current = [...initial.current, ...fresh];
        setChosen((c) => [...c, ...fresh.filter((id) => !touched.current.has(id) && !c.includes(id))]);
      }
      setOptions((prev) => (offset === 0 ? r.data.rows : [...prev, ...r.data.rows]));
      setMore(r.data.more);
      if (offset === 0) setActive(0);
    });
  };

  useEffect(() => {
    let live = true;
    const h = setTimeout(() => load(query, 0, () => live), query ? 250 : 0);
    return () => { live = false; clearTimeout(h); };
    // `load` only reads refs and stable props.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [query, field.id, rowId]);

  const finish = (ids: string[]) => {
    if (done.current) return;
    done.current = true;
    const labels: Record<string, string> = {};
    for (const id of ids) labels[id] = known.current.get(id) ?? '—';
    onDone({
      ids,
      added: ids.filter((id) => !initial.current.includes(id)),
      removed: initial.current.filter((id) => !ids.includes(id)),
      labels,
    });
  };
  const cancel = () => {
    if (done.current) return;
    done.current = true;
    onCancel();
  };

  const pick = (id: string) => {
    touched.current.add(id);
    const next = applyPick(chosen, id, multiple);
    if (multiple) setChosen(next);
    else finish(next);
  };
  const clear = () => {
    for (const id of chosen) touched.current.add(id);
    if (multiple) setChosen([]);
    else finish([]);
  };

  const at = Math.max(0, Math.min(active, options.length - 1));
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === 'Escape') {
      e.stopPropagation();
      cancel();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      const n = options.length;
      if (n) setActive((e.key === 'ArrowDown' ? at + 1 : at - 1 + n) % n);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      if (options[at]) pick(options[at].id);
    }
  };

  const display = chosen.map((id) => names[id] ?? '—').join(locale === 'fa' ? '، ' : ', ');
  const triggerLabel = t('links.search', { table: tableName });

  return (
    <Popover.Root open onOpenChange={(o) => { if (!o) cancel(); }}>
      <Popover.Trigger asChild>
        <button
          type="button"
          role="combobox"
          aria-expanded
          aria-haspopup="listbox"
          aria-controls={listId}
          aria-label={display ? `${triggerLabel}: ${display}` : triggerLabel}
          className={triggerClass}
          onKeyDown={onKey}
        >
          <span className={cn('truncate', !display && 'text-muted-foreground')}>{display || triggerLabel}</span>
          <ChevronDown className="size-4 shrink-0" aria-hidden="true" />
        </button>
      </Popover.Trigger>
      <Popover.Portal>
        <Popover.Content
          align="start"
          sideOffset={4}
          collisionPadding={8}
          onInteractOutside={(e) => { if (e.target instanceof Element && e.target.closest('.rmdp-portal')) e.preventDefault(); }}
          className="z-[60] w-(--radix-popover-trigger-width) min-w-64 max-md:min-w-[min(92vw,24rem)] rounded-md border border-border bg-popover p-1 text-popover-foreground outline-none"
        >
          <input
            role="combobox"
            aria-expanded
            aria-haspopup="listbox"
            aria-controls={listId}
            aria-activedescendant={options[at] ? optId(at) : undefined}
            aria-label={triggerLabel}
            value={query}
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={onKey}
            className="mb-1 h-9 w-full rounded-md border border-input bg-transparent px-3 text-base outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11"
          />
          <div
            id={listId}
            role="listbox"
            aria-label={triggerLabel}
            aria-multiselectable={multiple}
            aria-busy={loading}
            className="max-h-60 overflow-auto max-md:max-h-[55dvh]"
          >
            {!loading && !failed && options.length === 0 && (
              <p className="px-3 py-2 text-sm text-muted-foreground">{t('grid.noMatches')}</p>
            )}
            {options.map((o, i) => {
              const on = chosen.includes(o.id);
              return (
                <div
                  key={o.id}
                  id={optId(i)}
                  role="option"
                  aria-selected={on}
                  onMouseDown={(e) => e.preventDefault()}
                  onMouseEnter={() => setActive(i)}
                  onClick={() => pick(o.id)}
                  className={cn(
                    'flex min-h-9 cursor-pointer items-center gap-2 rounded-sm px-2 text-sm max-md:min-h-11',
                    i === at && 'bg-accent text-accent-foreground',
                    on && 'font-semibold',
                    target?.retired && 'text-muted-foreground',
                  )}
                >
                  <Check className={cn('size-4 shrink-0', !on && 'invisible')} aria-hidden="true" />
                  <span className="truncate">{names[o.id] ?? label(o)}</span>
                </div>
              );
            })}
          </div>
          {failed && (
            <p role="alert" className="px-3 py-2 text-sm text-destructive">{t('grid.loadError')}</p>
          )}
          <div className="mt-1 flex flex-wrap items-center gap-2 border-t border-border pt-1">
            {more && (
              <Button type="button" variant="outline" size="sm" className="max-md:h-11"
                onClick={() => load(query, options.length)} disabled={loading}>
                {t('links.loadMore')}
              </Button>
            )}
            {canClear && chosen.length > 0 && (
              <Button type="button" variant="ghost" size="sm" className="max-md:h-11" onClick={clear}>
                {t('edit.clear')}
              </Button>
            )}
            {multiple && (
              <Button type="button" size="sm" className="ms-auto max-md:h-11" onClick={() => finish(chosen)}>
                {t('links.done')}
              </Button>
            )}
          </div>
        </Popover.Content>
      </Popover.Portal>
    </Popover.Root>
  );
}
