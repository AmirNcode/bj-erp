'use client';

import { useContext, useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { ListFilter, Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { PersianDateField } from '@/components/PersianDateField';
import { dateObjectToGregorian, gregorianToPersianDateObject } from '@/lib/leave/dateConvert';
import { nativeSelectClass } from '@/lib/native-select';
import { parseCellInput } from '@/lib/erp/cellInput';
import { erpLabel } from '@/lib/erp/format';
import { activeFilter, MAX_CONDS, type PrefsChange } from '@/lib/erp/prefs';
import { filterable, normaliseDigits, opNeedsValue, opsForField } from '@/lib/erp/query';
import type { ErpCurrency, ErpField, FilterCond, FilterOp, GridPrefs, Person } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { placeOptions } from '@/lib/erp/places';
import { useErpBoot } from '../ErpBootContext';
import { LinkPicker } from './editors/LinkPicker';
import { CurrencyPicker, MenuPopover, OptionPicker, PersonPicker } from './pickers';
import { LinkedTablesContext } from './types';

const inputClass =
  'h-9 w-full rounded-md border border-input bg-transparent px-3 py-1 text-base outline-none transition-[color,box-shadow] focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11';

/** Types the value locally and commits 400 ms after the last key (or on blur). */
function DebouncedInput({ value, onCommit, label, inputMode }: {
  value: string; onCommit: (text: string) => void; label: string; inputMode?: 'decimal';
}) {
  const [text, setText] = useState(value);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  useEffect(() => () => { if (timer.current) clearTimeout(timer.current); }, []);
  const flush = (v: string) => {
    if (timer.current) clearTimeout(timer.current);
    timer.current = null;
    onCommit(v);
  };
  return (
    <input
      aria-label={label}
      inputMode={inputMode}
      value={text}
      className={inputClass}
      onChange={(e) => {
        setText(e.target.value);
        const v = e.target.value;
        if (timer.current) clearTimeout(timer.current);
        timer.current = setTimeout(() => flush(v), 400);
      }}
      onBlur={() => { if (timer.current) flush(text); }}
    />
  );
}

const withValue = (c: FilterCond, value: FilterCond['value']): FilterCond =>
  value === undefined ? { field: c.field, op: c.op } : { ...c, value };

type PanelProps = {
  fields: ErpField[]; // active fields
  prefs: GridPrefs;
  locale: 'fa' | 'en';
  currencies: ErpCurrency[];
  people: Record<string, Person>;
  addPeople: (p: Record<string, Person>) => void;
  onChange: (c: PrefsChange) => void;
};

/** `any_of` on a link field: a button that opens the multi row picker (labels are kept while the menu is open). */
function LinkFilterValue({ field, cond, onCond, locale, currencies, people, label }: {
  field: ErpField; cond: FilterCond; onCond: (c: FilterCond) => void; label: string;
} & Pick<PanelProps, 'locale' | 'currencies' | 'people'>) {
  const linked = useContext(LinkedTablesContext);
  const [open, setOpen] = useState(false);
  const [labels, setLabels] = useState<Record<string, string>>({});
  const list = Array.isArray(cond.value) ? cond.value : [];
  const target = field.config.target_table_id ? linked[field.config.target_table_id] : undefined;
  const text = list.map((id) => labels[id] ?? '—').join(locale === 'fa' ? '، ' : ', ');
  if (open) {
    return (
      <LinkPicker
        field={field}
        target={target}
        rowId={null}
        selected={list.map((id) => ({ id, p: null }))}
        labels={labels}
        multiple
        locale={locale}
        people={people}
        currencies={currencies}
        onCancel={() => setOpen(false)}
        onDone={(r) => {
          setLabels(r.labels);
          setOpen(false);
          onCond(withValue(cond, r.ids.length > 0 ? r.ids : undefined));
        }}
      />
    );
  }
  return (
    <button type="button" aria-label={label} onClick={() => setOpen(true)}
      className="flex h-9 w-full items-center rounded-md border border-input bg-transparent px-3 text-start text-base outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11">
      <span className={cn('truncate', !text && 'text-muted-foreground')}>{text || label}</span>
    </button>
  );
}

function CondValue({ field, cond, onCond, locale, currencies, people, addPeople, label }: {
  field: ErpField; cond: FilterCond; onCond: (c: FilterCond) => void; label: string;
} & Pick<PanelProps, 'locale' | 'currencies' | 'people' | 'addPeople'>) {
  const t = useTranslations('erp.grid');
  const { places } = useErpBoot();
  const list = Array.isArray(cond.value) ? cond.value : [];
  switch (field.type) {
    case 'duration':
      return (
        <DebouncedInput
          label={label}
          value={typeof cond.value === 'number' ? `${Math.floor(cond.value / 60)}:${String(Math.round(cond.value) % 60).padStart(2, '0')}` : ''}
          onCommit={(raw) => {
            const p = parseCellInput(field, raw);
            onCond(withValue(cond, 'value' in p && typeof p.value === 'number' ? p.value : undefined));
          }}
        />
      );
    case 'number':
    case 'money':
    case 'auto_number':
    case 'percent':
    case 'rating':
      return (
        <DebouncedInput
          label={label}
          inputMode="decimal"
          value={cond.value === undefined ? '' : String(cond.value)}
          onCommit={(raw) => {
            const s = normaliseDigits(raw).trim();
            const n = Number(s);
            onCond(withValue(cond, s === '' || !Number.isFinite(n) ? undefined : n));
          }}
        />
      );
    case 'date':
    case 'created_at':
    case 'updated_at': {
      const iso = typeof cond.value === 'string' ? cond.value : '';
      return (
        <div aria-label={label} role="group">
          <PersianDateField
            portal
            locale={locale}
            value={iso ? gregorianToPersianDateObject(iso, locale) : null}
            onChange={(d) => onCond(withValue(cond, d ? dateObjectToGregorian(d) : undefined))}
          />
        </div>
      );
    }
    case 'single_select':
    case 'multi_select':
      return (
        <OptionPicker multiple label={label} locale={locale} options={field.config?.options ?? []}
          value={list} onChange={(v) => onCond(withValue(cond, v))} />
      );
    case 'province':
    case 'city':
      return (
        <OptionPicker multiple searchable dots={false} retiredKey="hiddenOption" label={label} locale={locale}
          options={placeOptions(field, places)} value={list} onChange={(v) => onCond(withValue(cond, v))} />
      );
    case 'person':
    case 'created_by':
    case 'updated_by':
      return (
        <PersonPicker multiple label={`${label} (${t('pickPeople')})`} people={people} onPeople={addPeople}
          value={list} onChange={(v) => onCond(withValue(cond, v))} />
      );
    case 'link':
      return <LinkFilterValue {...{ field, cond, onCond, locale, currencies, people, label }} />;
    case 'currency':
      return (
        <CurrencyPicker multiple label={`${label} (${t('pickCurrencies')})`} locale={locale} currencies={currencies}
          value={list} onChange={(v) => onCond(withValue(cond, v))} />
      );
    default:
      return (
        <DebouncedInput
          label={label}
          value={typeof cond.value === 'string' ? cond.value : ''}
          onCommit={(s) => onCond(withValue(cond, s === '' ? undefined : s))}
        />
      );
  }
}

/** Filter conditions (up to 20). Used inside the Filter popover and the phone sheet. */
export function FilterPanel({ fields, prefs, locale, currencies, people, addPeople, onChange }: PanelProps) {
  const t = useTranslations('erp.grid');
  const tOps = useTranslations('erp.ops');
  // Bumped when a condition goes away so every value box re-reads its (shifted) condition.
  const [rev, setRev] = useState(0);
  const { conds, mode } = prefs.filter;
  const usable = fields.filter((f) => f.active && filterable(f.type));
  const first = usable[0];
  const full = conds.length >= MAX_CONDS;

  const add = () => {
    if (!first) return;
    onChange({ kind: 'filter_add', cond: { field: first.id, op: opsForField(first)[0] } });
  };
  const remove = (i: number) => { setRev((r) => r + 1); onChange({ kind: 'filter_remove', index: i }); };

  return (
    <div className="flex flex-col gap-3">
      {conds.length > 1 && (
        <select
          aria-label={t('modeLabel')}
          value={mode}
          onChange={(e) => onChange({ kind: 'filter_mode', mode: e.target.value === 'or' ? 'or' : 'and' })}
          className={cn(nativeSelectClass, 'w-auto min-w-48 self-start max-md:h-11')}
        >
          <option value="and">{t('modeAnd')}</option>
          <option value="or">{t('modeOr')}</option>
        </select>
      )}
      {conds.map((c, i) => {
        const field = usable.find((f) => f.id === c.field);
        return (
          <div key={`${rev}-${i}-${c.field}-${c.op}`} className="flex flex-col gap-2 md:flex-row md:items-start">
            <select
              aria-label={t('condField')}
              value={c.field}
              onChange={(e) => {
                const f = usable.find((x) => x.id === e.target.value);
                if (f) onChange({ kind: 'filter_set', index: i, cond: { field: f.id, op: opsForField(f)[0] } });
              }}
              className={cn(nativeSelectClass, 'md:w-44 md:shrink-0 max-md:h-11')}
            >
              {!field && <option value={c.field}>{c.field}</option>}
              {usable.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
            </select>
            {field && (
              <>
                <select
                  aria-label={t('condOp')}
                  value={c.op}
                  onChange={(e) => {
                    const op = e.target.value as FilterOp;
                    onChange({ kind: 'filter_set', index: i, cond: opNeedsValue(op) ? { ...c, op } : { field: c.field, op } });
                  }}
                  className={cn(nativeSelectClass, 'md:w-44 md:shrink-0 max-md:h-11')}
                >
                  {opsForField(field).map((op) => <option key={op} value={op}>{tOps(op)}</option>)}
                </select>
                <div className="min-w-0 md:flex-1">
                  {opNeedsValue(c.op) && (
                    <CondValue
                      field={field}
                      cond={c}
                      label={t('condValue')}
                      onCond={(next) => onChange({ kind: 'filter_set', index: i, cond: next })}
                      locale={locale}
                      currencies={currencies}
                      people={people}
                      addPeople={addPeople}
                    />
                  )}
                </div>
              </>
            )}
            <Button type="button" variant="ghost" size="icon" className="shrink-0 max-md:size-11 max-md:self-end"
              aria-label={t('remove')} onClick={() => remove(i)}>
              <X aria-hidden="true" />
            </Button>
          </div>
        );
      })}
      {conds.length === 0 && <p className="text-sm text-muted-foreground">{t('filterEmpty')}</p>}
      <div className="flex flex-wrap items-center gap-2">
        {!full && first && (
          <Button type="button" variant="outline" className="max-md:h-11" onClick={add}>
            <Plus aria-hidden="true" />
            {t('filterAdd')}
          </Button>
        )}
        {full && <p className="text-sm text-muted-foreground">{t('filterMax')}</p>}
        {conds.length > 0 && (
          <Button type="button" variant="outline" className="max-md:h-11"
            onClick={() => { setRev((r) => r + 1); onChange({ kind: 'filter_clear' }); }}>
            {t('clearFilters')}
          </Button>
        )}
      </div>
    </div>
  );
}

export function FilterMenu(props: PanelProps) {
  const t = useTranslations('erp.grid');
  return (
    <MenuPopover icon={<ListFilter aria-hidden="true" />} label={t('filter')} count={activeFilter(props.prefs).conds.length} className="w-[min(94vw,52rem)]">
      <FilterPanel {...props} />
    </MenuPopover>
  );
}
