'use client';

import { useMemo, useState } from 'react';
import { useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { CalendarDays, Lock, MoreHorizontal, Plus, Rows3, Search, Table2 } from 'lucide-react';
import { sortViews } from '@/lib/erp/views';
import type { ErpView, ViewKind } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { menuContent, menuItem } from '../ui/menu';

const ICON: Record<ViewKind, typeof Table2> = { grid: Table2, group: Rows3, calendar: CalendarDays };

type Props = {
  views: ErpView[];
  /** viewLabels of the full list. */
  labels: Map<string, string>;
  current: string | null;
  canBuild: boolean;
  /** Under View as: pick only. */
  readOnly: boolean;
  onPick: (id: string | null) => void;
  onCreate: (shared: boolean) => void;
  onRename: (v: ErpView) => void;
  onDelete: (v: ErpView) => void;
  /** Phone sheet: bigger rows, no search. */
  touch?: boolean;
};

/** Shared views (admins make them) then My views, each with its own create button under the list. */
export function ViewList({ views, labels, current, canBuild, readOnly, onPick, onCreate, onRename, onDelete, touch }: Props) {
  const t = useTranslations('erp.views');
  const [q, setQ] = useState('');
  const { shared, mine } = useMemo(() => {
    const k = q.trim().toLowerCase();
    return sortViews(k ? views.filter((v) => [labels.get(v.id), v.name_en, v.name_fa].some((s) => s?.toLowerCase().includes(k))) : views);
  }, [views, labels, q]);

  const row = (v: ErpView | null) => {
    const active = (v?.id ?? null) === current;
    const Icon = ICON[v?.config.kind ?? 'grid'];
    const name = v ? labels.get(v.id) ?? '' : t('allRecords');
    const editable = v && !readOnly && (v.shared ? canBuild : true);
    return (
      <li key={v?.id ?? 'all'} className="group/view relative flex items-center">
        <button
          type="button"
          aria-current={active ? 'true' : undefined}
          onClick={() => onPick(v?.id ?? null)}
          className={cn(
            'flex w-full min-w-0 items-center gap-2 rounded-sm px-2 text-start outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50',
            touch ? 'min-h-11 text-sm' : 'h-8 text-13',
            editable && 'pe-8',
            active ? 'bg-secondary font-medium text-primary' : 'text-foreground hover:bg-band',
          )}
        >
          <Icon className="size-4 shrink-0 opacity-70" aria-hidden="true" />
          <span className="truncate">{name}</span>
          {v?.shared && !canBuild && <Lock className="ms-auto size-3.5 shrink-0 text-muted-foreground" aria-label={t('locked')} />}
        </button>
        {editable && (
          <DropdownMenu.Root>
            <DropdownMenu.Trigger
              aria-label={t('viewMenu', { name })}
              className={cn(
                'absolute end-1 inline-flex size-6 items-center justify-center rounded-sm text-muted-foreground outline-none hover:bg-background focus-visible:ring-[3px] focus-visible:ring-ring/50 data-[state=open]:opacity-100',
                !touch && 'opacity-0 group-hover/view:opacity-100 focus-visible:opacity-100',
              )}
            >
              <MoreHorizontal className="size-4" aria-hidden="true" />
            </DropdownMenu.Trigger>
            <DropdownMenu.Portal>
              <DropdownMenu.Content align="end" sideOffset={4} className={menuContent}>
                <DropdownMenu.Item className={menuItem} onSelect={() => onRename(v)}>{t('rename')}</DropdownMenu.Item>
                <DropdownMenu.Item className={cn(menuItem, 'text-destructive')} onSelect={() => onDelete(v)}>{t('delete')}</DropdownMenu.Item>
              </DropdownMenu.Content>
            </DropdownMenu.Portal>
          </DropdownMenu.Root>
        )}
      </li>
    );
  };

  const create = (sharedView: boolean) => (
    <button
      type="button"
      onClick={() => onCreate(sharedView)}
      className={cn(
        'mt-1 flex w-full items-center gap-1.5 rounded-sm border border-dashed border-border px-2 text-muted-foreground outline-none hover:border-primary hover:text-primary focus-visible:ring-[3px] focus-visible:ring-ring/50',
        touch ? 'min-h-11 text-sm' : 'h-8 text-13',
      )}
    >
      <Plus className="size-4" aria-hidden="true" />
      {sharedView ? t('createShared') : t('createMine')}
    </button>
  );

  const heading = 'px-2 pb-1 pt-3 text-11 font-semibold uppercase tracking-wide text-muted-foreground';
  return (
    <div className="flex flex-col">
      {!touch && (
        <div className="relative px-1 pt-1">
          <Search className="pointer-events-none absolute start-3.5 top-1/2 mt-0.5 size-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
          <input
            type="search"
            value={q}
            onChange={(e) => setQ(e.target.value)}
            placeholder={t('find')}
            aria-label={t('find')}
            className="h-8 w-full rounded-sm border border-input bg-background ps-8 pe-2 text-13 outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50"
          />
        </div>
      )}
      <h2 className={heading}>{t('shared')}</h2>
      <ul className="flex flex-col gap-px">
        {!q.trim() && row(null)}
        {shared.map(row)}
      </ul>
      {canBuild && !readOnly && create(true)}
      {(mine.length > 0 || !readOnly) && <h2 className={heading}>{t('mine')}</h2>}
      <ul className="flex flex-col gap-px">{mine.map(row)}</ul>
      {!readOnly && create(false)}
    </div>
  );
}
