'use client';

import Link from 'next/link';
import { useEffect, useId, useRef } from 'react';
import { Lock, Plus, X } from 'lucide-react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { newId } from '@/lib/erp/uuid';
import { formatNumber } from '@/lib/erp/format';
import { MAX_NAMES, nameLock } from '@/lib/erp/names';
import type { NameItem, NameStatus } from '@/lib/erp/types';
import { useErpBoot } from '../../ErpBootContext';

/**
 * Name list editor (FR-105 §4): one box per name, Enter adds the next, Add stops at 20.
 * A name that created a row is read-only with a lock and, when the person can open its table, a link to the row; a name whose row was deleted is marked,
 * not editable, and can be removed. `status` = the row's `computed` value of this field.
 */
export function NamesEditor({ value, status, onChange, label, locale, invalid, describedBy, autoFocus }: {
  value: NameItem[]; status?: NameStatus; onChange: (v: NameItem[]) => void; label: string; locale: string;
  invalid?: boolean; describedBy?: string; autoFocus?: boolean;
}) {
  const t = useTranslations('erp');
  const boot = useErpBoot();
  const hintId = useId();
  const refs = useRef(new Map<string, HTMLInputElement>());
  const focusNext = useRef<string | null>(null);
  const full = value.length >= MAX_NAMES;

  useEffect(() => {
    if (!focusNext.current) return;
    refs.current.get(focusNext.current)?.focus();
    focusNext.current = null;
  });

  const add = () => {
    if (full) return;
    const id = newId();
    focusNext.current = id;
    onChange([...value, { id, text: '' }]);
  };
  const edit = (id: string, text: string) => onChange(value.map((n) => (n.id === id ? { ...n, text } : n)));

  return (
    <div className="grid gap-1.5" role="group" aria-label={label} aria-describedby={describedBy}>
      {value.map((n, i) => {
        const lock = nameLock(status, n.id);
        const locked = lock !== 'open';
        const created = status?.[n.id]?.find((e) => !e.deleted && boot.tables.some((x) => x.id === e.table_id));
        const name = n.text.trim() || t('names.nameN', { n: formatNumber(i + 1, 0, locale === 'fa' ? 'fa' : 'en') });
        return (
          <div key={n.id} className="flex items-center gap-1.5">
            <div className="relative min-w-0 flex-1">
              <Input
                ref={(el) => { if (el) refs.current.set(n.id, el); else refs.current.delete(n.id); }}
                value={n.text}
                readOnly={locked}
                onChange={(e) => edit(n.id, e.target.value)}
                onKeyDown={(e) => {
                  if (e.key !== 'Enter' || e.nativeEvent.isComposing) return;
                  e.preventDefault();
                  if (n.text.trim()) add();
                }}
                aria-label={t('names.nameN', { n: formatNumber(i + 1, 0, locale === 'fa' ? 'fa' : 'en') })}
                aria-invalid={invalid || undefined}
                aria-describedby={locked ? `${hintId}-${lock}` : undefined}
                placeholder={i === 0 ? t('names.example') : undefined}
                autoFocus={autoFocus && i === 0}
                className={locked ? 'h-9 bg-muted/50 pe-8' : 'h-9'}
              />
              {lock === 'created' && (
                <Lock className="pointer-events-none absolute end-2.5 top-1/2 size-3.5 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
              )}
            </div>
            {lock === 'created' && created && (
              <Link
                href={`/${locale}/erp/t/${created.table_id}?row=${created.row}`}
                className="shrink-0 rounded-sm px-1 text-sm underline underline-offset-4 outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:py-2"
                aria-label={t('names.open', { name })}
              >
                {t('names.created')}
              </Link>
            )}
            {lock === 'deleted' && <span className="shrink-0 text-sm text-muted-foreground">{t('names.deleted')}</span>}
            {lock !== 'created' && (
              <button
                type="button"
                aria-label={n.text.trim() ? t('names.remove', { name }) : t('names.removeEmpty')}
                onClick={() => onChange(value.filter((x) => x.id !== n.id))}
                className="inline-flex size-9 shrink-0 items-center justify-center rounded-sm outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-11"
              >
                <X className="size-4" aria-hidden="true" />
              </button>
            )}
          </div>
        );
      })}
      {value.some((n) => nameLock(status, n.id) === 'created') && (
        <p id={`${hintId}-created`} className="text-xs text-muted-foreground">{t('names.createdHint')}</p>
      )}
      {value.some((n) => nameLock(status, n.id) === 'deleted') && (
        <p id={`${hintId}-deleted`} className="text-xs text-muted-foreground">{t('names.deletedHint')}</p>
      )}
      <div className="flex items-center gap-2">
        <Button type="button" variant="outline" size="sm" className="max-md:h-11" disabled={full} aria-describedby={full ? `${hintId}-max` : undefined} onClick={add}>
          <Plus className="size-4" aria-hidden="true" />
          {t('names.add')}
        </Button>
        {full && <span id={`${hintId}-max`} className="text-xs text-muted-foreground">{t('names.max')}</span>}
      </div>
    </div>
  );
}
