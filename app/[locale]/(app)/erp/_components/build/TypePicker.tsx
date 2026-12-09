'use client';

import { useEffect, useId, useMemo, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { ChevronDown, Search } from 'lucide-react';
import { filterTypes, TYPE_ICONS } from '@/lib/erp/fieldTypes';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import type { FieldType } from '@/lib/erp/types';

type Props = {
  id: string; value: FieldType; onChange: (t: FieldType) => void;
  /** A type that cannot be picked, with the reason shown under it. */
  disabled: Partial<Record<FieldType, string>>;
};

/** Searchable, grouped field-type picker (combobox + listbox). Escape closes the panel, never the dialog. */
export function TypePicker({ id, value, onChange, disabled }: Props) {
  const t = useTranslations('erp');
  const uid = useId();
  const listId = `${uid}-list`;
  const [open, setOpen] = useState(false);
  const [q, setQ] = useState('');
  const [active, setActive] = useState<FieldType | null>(null);
  const button = useRef<HTMLButtonElement>(null);
  const search = useRef<HTMLInputElement>(null);
  const root = useRef<HTMLDivElement>(null);

  const groups = useMemo(() => filterTypes(q, (x) => `${t(`types.${x}`)} ${t(`typeDesc.${x}`)}`), [q, t]);
  const enabled = groups.flatMap((g) => g.types).filter((x) => !disabled[x]);
  const Icon = TYPE_ICONS[value];
  const optId = (x: FieldType) => `${uid}-o-${x}`;

  useEffect(() => {
    if (open) search.current?.focus();
  }, [open]);

  useEffect(() => {
    if (!open) return;
    const away = (e: PointerEvent) => { if (!root.current?.contains(e.target as Node)) setOpen(false); };
    document.addEventListener('pointerdown', away);
    return () => document.removeEventListener('pointerdown', away);
  }, [open]);

  const close = (focus: boolean) => {
    setOpen(false);
    setQ('');
    setActive(null);
    if (focus) button.current?.focus();
  };
  const pick = (x: FieldType) => { onChange(x); close(true); };
  const current = active && enabled.includes(active) ? active : enabled[0] ?? null;

  function onKey(e: React.KeyboardEvent) {
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); return close(true); }
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (enabled.length === 0) return;
      const i = current ? enabled.indexOf(current) : -1;
      const n = e.key === 'ArrowDown' ? Math.min(enabled.length - 1, i + 1) : Math.max(0, i - 1);
      setActive(enabled[n]);
      document.getElementById(optId(enabled[n]))?.scrollIntoView({ block: 'nearest' });
    } else if (e.key === 'Enter') {
      e.preventDefault();
      if (current) pick(current);
    }
  }

  return (
    <div ref={root} className={`${FIELD_W.name} relative grid gap-1.5`}>
      <button
        ref={button}
        id={id}
        type="button"
        role="combobox"
        aria-expanded={open}
        aria-controls={listId}
        aria-haspopup="listbox"
        aria-label={t('build.fieldType')}
        onClick={() => setOpen((o) => !o)}
        onKeyDown={(e) => { if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && !open) { e.preventDefault(); setOpen(true); } }}
        className="flex min-h-9 w-full items-center gap-2 rounded-md border border-input bg-background px-3 text-sm max-md:h-11"
      >
        <Icon className="size-4 shrink-0" aria-hidden="true" />
        <span className="flex-1 truncate text-start">{t(`types.${value}`)}</span>
        <ChevronDown className="size-4 shrink-0" aria-hidden="true" />
      </button>
      {open && (
        <div className="z-50 grid gap-2 rounded-lg border bg-popover p-2 text-popover-foreground md:absolute md:start-0 md:top-full md:mt-1 md:w-[min(92vw,26rem)]" onKeyDown={onKey}>
          <div className="relative">
            <Search className="pointer-events-none absolute start-2.5 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
            <input
              ref={search}
              type="text"
              role="searchbox"
              value={q}
              onChange={(e) => { setQ(e.target.value); setActive(null); }}
              placeholder={t('build.searchTypes')}
              aria-label={t('build.searchTypes')}
              aria-controls={listId}
              aria-activedescendant={current ? optId(current) : undefined}
              className="min-h-9 w-full rounded-md border border-input bg-background ps-8 pe-2 text-sm max-md:h-11"
            />
          </div>
          <div id={listId} role="listbox" aria-label={t('build.fieldType')} className="max-h-72 overflow-y-auto">
            {groups.length === 0 && <p className="px-2 py-3 text-sm text-muted-foreground">{t('build.noTypes')}</p>}
            {groups.map((g) => (
              <div key={g.key} role="group" aria-label={t(`typeGroups.${g.key}`)}>
                <p className="px-2 pb-1 pt-2 text-xs font-medium text-muted-foreground">{t(`typeGroups.${g.key}`)}</p>
                {g.types.map((x) => {
                  const Ico = TYPE_ICONS[x];
                  const reason = disabled[x];
                  return (
                    <div
                      key={x}
                      id={optId(x)}
                      role="option"
                      aria-selected={x === value}
                      aria-disabled={reason ? true : undefined}
                      onClick={() => { if (!reason) pick(x); }}
                      onPointerMove={() => { if (!reason) setActive(x); }}
                      className={`flex min-h-10 items-start gap-2 rounded-md px-2 py-1.5 text-sm max-md:min-h-11 ${
                        reason ? 'cursor-not-allowed opacity-60' : 'cursor-pointer'} ${x === current ? 'bg-accent text-accent-foreground' : ''}`}
                    >
                      <Ico className="mt-0.5 size-4 shrink-0" aria-hidden="true" />
                      <span className="grid">
                        <span className="font-medium">{t(`types.${x}`)}</span>
                        <span className="text-xs text-muted-foreground">{t(`typeDesc.${x}`)}</span>
                        {reason && <span className="text-xs text-muted-foreground">{reason}</span>}
                      </span>
                    </div>
                  );
                })}
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}
