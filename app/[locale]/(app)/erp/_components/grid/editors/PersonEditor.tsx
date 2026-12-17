'use client';

import { X } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { PersonPicker } from '../pickers';
import type { Person } from '@/lib/erp/types';
import { cn } from '@/lib/utils';

export function PersonEditor({ value, onChange, label, people, onPeople, multiple = false, invalid, describedBy, table }: {
  invalid?: boolean; describedBy?: string;
  /** The field's table: only people who can open it are offered. */
  table: string;
  value: string[]; onChange: (v: string[]) => void; label: string; people: Record<string, Person>;
  onPeople: (p: Record<string, Person>) => void; multiple?: boolean;
}) {
  const t = useTranslations('erp');
  return (
    <div className="grid gap-1.5">
      <PersonPicker value={value} onChange={onChange} multiple={multiple} label={label} people={people} onPeople={onPeople} invalid={invalid} describedBy={describedBy} table={table} />
      {multiple && value.length > 0 && (
        <ul className="flex flex-wrap gap-1">
          {value.map((id) => {
            const p = people[id];
            const name = p ? (p.active ? p.full_name : t('grid.inactivePerson', { name: p.full_name })) : '…';
            return (
              <li
                key={id}
                className={cn('inline-flex items-center gap-1 rounded-sm bg-secondary ps-1.5 text-xs', !p?.active && 'text-muted-foreground')}
              >
                <span className="max-w-40 truncate">{name}</span>
                <button
                  type="button"
                  aria-label={t('links.remove', { name })}
                  onClick={() => onChange(value.filter((x) => x !== id))}
                  className="inline-flex size-6 items-center justify-center rounded-sm outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-8"
                >
                  <X className="size-3" aria-hidden="true" />
                </button>
              </li>
            );
          })}
        </ul>
      )}
    </div>
  );
}
