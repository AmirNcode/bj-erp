'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { PersianDateField } from '@/components/PersianDateField';
import { dateObjectToGregorian, gregorianToPersianDateObject } from '@/lib/leave/dateConvert';
import { nativeSelectClass } from '@/lib/native-select';
import { parseCellInput } from '@/lib/erp/cellInput';
import { erpLabel } from '@/lib/erp/format';
import { normaliseDigits, opNeedsValue, opsForField } from '@/lib/erp/query';
import { isComputed } from '@/lib/erp/links';
import type { ErpCurrency, ErpField, FilterCond, FilterOp, Person, Places, RowFilter } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { CurrencyPicker, OptionPicker, PersonPicker } from '../grid/pickers';
import { useErpBoot } from '../ErpBootContext';
import { placeOptions } from '@/lib/erp/places';

const MAX = 10;
const inputClass =
  'h-9 w-full rounded-md border border-input bg-transparent px-3 py-1 text-base outline-none transition-[color,box-shadow] focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11';
const opsOf = (f: ErpField): FilterOp[] => opsForField(f).filter((o) => o !== 'me');
const withValue = (c: FilterCond, value: FilterCond['value']): FilterCond =>
  value === undefined ? { field: c.field, op: c.op } : { ...c, value };

type Common = { places: Places | null; locale: 'fa' | 'en'; currencies: ErpCurrency[]; people: Record<string, Person>;
  addPeople: (p: Record<string, Person>) => void };

function Value({ field, cond, onCond, label, locale, currencies, people, addPeople, places }:
  { field: ErpField; cond: FilterCond; onCond: (c: FilterCond) => void; label: string } & Common) {
  const list = Array.isArray(cond.value) ? cond.value : [];
  switch (field.type) {
    case 'duration':
      return (
        <input aria-label={label} inputMode="numeric" dir="ltr" className={inputClass}
          defaultValue={typeof cond.value === 'number' ? `${Math.floor(cond.value / 60)}:${String(Math.round(cond.value) % 60).padStart(2, '0')}` : ''}
          onBlur={(e) => {
            const p = parseCellInput(field, e.target.value);
            onCond(withValue(cond, 'value' in p && typeof p.value === 'number' ? p.value : undefined));
          }} />
      );
    case 'number': case 'money': case 'auto_number': case 'percent': case 'rating':
      return (
        <input aria-label={label} inputMode="decimal" className={inputClass}
          defaultValue={cond.value === undefined ? '' : String(cond.value)}
          onBlur={(e) => {
            const s = normaliseDigits(e.target.value).trim();
            const n = Number(s);
            onCond(withValue(cond, s === '' || !Number.isFinite(n) ? undefined : n));
          }} />
      );
    case 'date': case 'created_at': case 'updated_at': {
      const iso = typeof cond.value === 'string' ? cond.value : '';
      return (
        <div aria-label={label} role="group">
          <PersianDateField portal locale={locale} value={iso ? gregorianToPersianDateObject(iso, locale) : null}
            onChange={(d) => onCond(withValue(cond, d ? dateObjectToGregorian(d) : undefined))} />
        </div>
      );
    }
    case 'single_select': case 'multi_select':
      return <OptionPicker multiple label={label} locale={locale} options={field.config?.options ?? []} value={list}
        onChange={(v) => onCond(withValue(cond, v))} />;
    case 'province': case 'city':
      return <OptionPicker multiple searchable dots={false} retiredKey="hiddenOption" label={label} locale={locale} options={placeOptions(field, places)} value={list}
        onChange={(v) => onCond(withValue(cond, v))} />;
    case 'person': case 'created_by': case 'updated_by':
      return <PersonPicker multiple label={label} people={people} onPeople={addPeople} value={list}
        onChange={(v) => onCond(withValue(cond, v))} />;
    case 'currency':
      return <CurrencyPicker multiple label={label} locale={locale} currencies={currencies} value={list}
        onChange={(v) => onCond(withValue(cond, v))} />;
    default:
      return (
        <input aria-label={label} className={inputClass} defaultValue={typeof cond.value === 'string' ? cond.value : ''}
          onBlur={(e) => onCond(withValue(cond, e.target.value === '' ? undefined : e.target.value))} />
      );
  }
}

/** Rollup "only rows where" conditions on the linked table's fields (up to 10). */
export function ConditionEditor({ fields, value, onChange, people, currencies, locale }: {
  fields: ErpField[]; value: RowFilter | undefined; onChange: (f: RowFilter | undefined) => void;
  people: Record<string, Person>; currencies: ErpCurrency[]; locale: 'fa' | 'en';
}) {
  const t = useTranslations('erp.grid');
  const tOps = useTranslations('erp.ops');
  const tb = useTranslations('erp.build');
  const { places } = useErpBoot();
  const [known, setKnown] = useState(people);
  const addPeople = (p: Record<string, Person>) => setKnown((k) => ({ ...k, ...p }));
  const usable = fields.filter((f) => f.active && !isComputed(f.type));
  const conds = value?.conds ?? [];
  const mode = value?.mode ?? 'and';
  const emit = (next: FilterCond[], m = mode) => onChange(next.length ? { mode: m, conds: next } : undefined);
  const first = usable[0];

  return (
    <div className="flex flex-col gap-3">
      {conds.length > 1 && (
        <select aria-label={t('modeLabel')} value={mode} onChange={(e) => emit(conds, e.target.value === 'or' ? 'or' : 'and')}
          className={cn(nativeSelectClass, 'w-auto min-w-48 self-start max-md:h-11')}>
          <option value="and">{t('modeAnd')}</option>
          <option value="or">{t('modeOr')}</option>
        </select>
      )}
      {conds.map((c, i) => {
        const field = usable.find((f) => f.id === c.field);
        const set = (n: FilterCond) => emit(conds.map((x, j) => (j === i ? n : x)));
        return (
          <div key={`${i}-${c.field}-${c.op}`} className="flex flex-col gap-2 md:flex-row md:items-start">
            <select aria-label={t('condField')} value={c.field} className={cn(nativeSelectClass, 'md:w-44 md:shrink-0 max-md:h-11')}
              onChange={(e) => {
                const f = usable.find((x) => x.id === e.target.value);
                if (f) set({ field: f.id, op: opsOf(f)[0] });
              }}>
              {!field && <option value={c.field}>—</option>}
              {usable.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
            </select>
            {field && (
              <>
                <select aria-label={t('condOp')} value={c.op} className={cn(nativeSelectClass, 'md:w-44 md:shrink-0 max-md:h-11')}
                  onChange={(e) => {
                    const op = e.target.value as FilterOp;
                    set(opNeedsValue(op) ? { ...c, op } : { field: c.field, op });
                  }}>
                  {opsOf(field).map((op) => <option key={op} value={op}>{tOps(op)}</option>)}
                </select>
                <div className="min-w-0 md:flex-1">
                  {opNeedsValue(c.op) && (
                    <Value field={field} cond={c} label={t('condValue')} onCond={set} locale={locale}
                      currencies={currencies} places={places} people={known} addPeople={addPeople} />
                  )}
                </div>
              </>
            )}
            <Button type="button" variant="ghost" size="icon" className="shrink-0 max-md:size-11 max-md:self-end"
              aria-label={t('remove')} onClick={() => emit(conds.filter((_, j) => j !== i))}>
              <X aria-hidden="true" />
            </Button>
          </div>
        );
      })}
      {conds.length < MAX && first && (
        <Button type="button" variant="outline" className="self-start max-md:h-11"
          onClick={() => emit([...conds, { field: first.id, op: opsOf(first)[0] }])}>
          <Plus aria-hidden="true" />
          {tb('addCondition')}
        </Button>
      )}
    </div>
  );
}
