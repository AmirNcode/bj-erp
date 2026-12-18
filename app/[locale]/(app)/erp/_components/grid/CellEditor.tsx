'use client';

import { useEffect, useId, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { applyTodayRate } from '@/lib/actions/erp';
import { parseCellInput, type CellParse } from '@/lib/erp/cellInput';
import { cellErrorText, erpErrorText } from '@/lib/erp/fieldForm';
import { displayCell, erpLabel } from '@/lib/erp/format';
import { formatPhone } from '@/lib/erp/phone';
import { isAutomatic, type CellValue, type CurrencyCell, type ErpField, type ErpRow, type NameItem, type NameStatus } from '@/lib/erp/types';
import { Button } from '@/components/ui/button';
import { cn } from '@/lib/utils';
import type { TableCtx } from './types';
import { initDraft, toRaw, type Draft } from './cellDraft';
import { CurrencyEditor, type CurrencyDraft } from './editors/CurrencyEditor';
import { DateEditor } from './editors/DateEditor';
import { ListEditor } from './editors/ListEditor';
import { NamesEditor } from './editors/NamesEditor';
import { LongTextEditor } from './editors/LongTextEditor';
import { MoneyEditor } from './editors/MoneyEditor';
import { NumberEditor } from './editors/NumberEditor';
import { PersonEditor } from './editors/PersonEditor';
import { PlacePicker } from './pickers';
import { RatingEditor } from './editors/RatingEditor';
import { TextEditor } from './editors/TextEditor';

type Move = 'next' | 'prev' | null;

const same = (a: unknown, b: unknown) => JSON.stringify(a ?? null) === JSON.stringify(b ?? null);

const OUTSIDE_OK = '.rmdp-portal, [data-radix-popper-content-wrapper], [role="listbox"]';

/**
 * One cell's editor. `grid`: opens in the cell, saves on Enter / Tab / blur, Escape cancels.
 * `form`: always shown with a visible label, saves on blur / Enter (Ctrl/Cmd+Enter for long text).
 */
export function CellEditor({ row, field, ctx, variant, save, onRow, onDone }: {
  row: ErpRow; field: ErpField; ctx: TableCtx; variant: 'grid' | 'form';
  save: (value: CellValue | null) => void; onRow: (row: ErpRow) => void; onDone: (move: Move) => void;
}) {
  const t = useTranslations('erp');
  const uid = useId();
  const errId = `${uid}-err`;
  const name = erpLabel(field, ctx.locale);
  const cur = row.cells[field.id];
  const curKey = JSON.stringify(cur ?? null);
  const grid = variant === 'grid';

  const [draft, setDraft] = useState<Draft>(() => initDraft(field, cur));
  const [error, setError] = useState<string | null>(null);
  const [rateBusy, setRateBusy] = useState(false);
  const [seen, setSeen] = useState(curKey);
  // The stored value changed under an open form (a refetch, a reverted save): show it.
  if (seen !== curKey) {
    setSeen(curKey);
    setDraft(initDraft(field, cur));
    setError(null);
  }

  const box = useRef<HTMLDivElement>(null);
  const finished = useRef(false);
  // Radix closes an open list on Escape before React's handler runs; remember it was open so the same press does not cancel the editor too.
  const listWasOpen = useRef(false);
  useEffect(() => {
    const onEsc = (e: KeyboardEvent) => {
      if (e.key === 'Escape') listWasOpen.current = document.querySelector('[role="combobox"][aria-expanded="true"]') !== null;
    };
    document.addEventListener('keydown', onEsc, true);
    return () => document.removeEventListener('keydown', onEsc, true);
  }, []);

  const commit = (override?: Draft, move: Move = null): boolean => {
    if (grid && finished.current) return true;
    const raw = toRaw(field, override ?? draft);
    const parsed: CellParse = raw === 'bad' ? { error: 'bad_value' } : parseCellInput(field, raw);
    if ('error' in parsed) {
      setError(cellErrorText(t, parsed.error, field, ctx.locale));
      return false;
    }
    setError(null);
    // A phone already stored in another spelling is not rewritten when it only gains its dashes.
    const unchangedPhone = field.type === 'phone' && typeof cur === 'string' && parsed.value === formatPhone(cur);
    if (!same(parsed.value, cur) && !unchangedPhone) save(parsed.value);
    if (field.type === 'phone' && typeof parsed.value === 'string') setDraft(parsed.value);
    if (grid) finished.current = true;
    onDone(move);
    return true;
  };
  const commitRef = useRef(commit);
  useEffect(() => { commitRef.current = commit; });

  const cancel = () => {
    if (grid) finished.current = true;
    else {
      setDraft(initDraft(field, cur));
      setError(null);
    }
    onDone(null);
  };

  // Grid: focus the control on open. A press elsewhere (not on a list or calendar drawn in a portal) commits.
  useEffect(() => {
    if (!grid) return;
    // The date picker pre-selects today when its input is focused by code, so a date editor starts on its
    // Clear button (Tab reaches the input; a click opens the calendar).
    const el = box.current?.querySelector<HTMLElement>(field.type === 'date' ? 'button' : 'input, textarea, button');
    el?.focus();
    if (el instanceof HTMLInputElement) el.select();
    const onDown = (e: PointerEvent) => {
      const target = e.target instanceof Element ? e.target : null;
      if (!target || box.current?.contains(target) || target.closest(OUTSIDE_OK)) return;
      commitRef.current();
    };
    document.addEventListener('pointerdown', onDown, true);
    return () => {
      document.removeEventListener('pointerdown', onDown, true);
    };
  }, [grid, field.type]);

  const onKeyDown = (e: React.KeyboardEvent) => {
    if (e.key === 'Escape') {
      e.stopPropagation();
      if (!listWasOpen.current) cancel();
      return;
    }
    if (e.defaultPrevented) return; // a picker used the key
    const onButton = e.target instanceof HTMLElement && e.target.closest('button') !== null;
    if (e.key === 'Enter') {
      if (field.type === 'date' || onButton) return;
      if (field.type === 'long_text' && !(e.ctrlKey || e.metaKey)) return;
      e.preventDefault();
      commit();
    } else if (e.key === 'Tab' && grid && field.type !== 'date' && field.type !== 'names') {
      e.preventDefault();
      commit(undefined, e.shiftKey ? 'prev' : 'next');
    }
  };

  const onBlur = (e: React.FocusEvent) => {
    const next = e.relatedTarget;
    if (!(next instanceof Element) || box.current?.contains(next) || next.closest(OUTSIDE_OK)) return;
    commit();
  };

  const useToday = async () => {
    setRateBusy(true);
    const r = await applyTodayRate(row.id, field.id, row.version);
    setRateBusy(false);
    if (r.ok) {
      onRow(r.data);
      if (grid) { finished.current = true; onDone(null); }
      else setError(null);
      return;
    }
    if (r.code === 'conflict') setError(t('errors.conflict_cell'));
    else setError(erpErrorText(t, r, ctx.table.fields, ctx.locale));
  };

  if (field.type === 'auto_number') {
    return grid ? null : (
      <div className="grid gap-1.5">
        <span className="text-sm font-medium">{name}</span>
        <p className="text-sm tabular-nums">{row.auto_no ?? '—'}</p>
      </div>
    );
  }

  if (isAutomatic(field.type)) {
    if (grid) return null;
    const text = displayCell(field, field.type === 'created_at' ? row.created_at : field.type === 'updated_at' ? row.updated_at
      : field.type === 'created_by' ? row.created_by ?? undefined : row.updated_by ?? undefined,
      { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places, cells: row.cells });
    return (
      <div className="grid gap-1.5">
        <span className="text-sm font-medium">{name}</span>
        <p className="text-sm tabular-nums">{text || '—'}</p>
        <p className="text-xs text-muted-foreground">{t('build.automaticNote')}</p>
      </div>
    );
  }

  if (field.type === 'checkbox') {
    return (
      <label className="flex min-h-9 items-center gap-2 text-sm font-medium">
        <input
          type="checkbox"
          className="size-4 accent-primary"
          checked={draft === true}
          onChange={(e) => { setDraft(e.target.checked); save(e.target.checked ? true : null); }}
        />
        {name}
      </label>
    );
  }

  const invalid = !!error;
  const describedBy = error ? errId : undefined;
  const ariaName = grid ? t('edit.editCell', { field: name }) : name;
  const inputId = `${uid}-in`;
  const common = { id: inputId, label: ariaName, invalid, describedBy };

  const money = field.type === 'money'
    ? (() => {
        const link = field.config?.currency_field_id ? row.cells[field.config.currency_field_id] : undefined;
        const entry = link && typeof link === 'object' && !Array.isArray(link) ? ctx.currencies.find((c) => c.id === (link as CurrencyCell).c) : undefined;
        return entry ? entry.symbol || entry.iso_code : '';
      })()
    : '';

  let control: React.ReactNode = null;
  switch (field.type) {
    case 'text':
      control = <TextEditor {...common} value={draft as string} onChange={setDraft} />;
      break;
    case 'long_text':
      control = <LongTextEditor {...common} value={draft as string} onChange={setDraft} />;
      break;
    case 'number':
      control = <NumberEditor {...common} value={draft as string} onChange={setDraft} />;
      break;
    case 'email':
    case 'url':
    case 'phone':
      control = <TextEditor {...common} value={draft as string} onChange={setDraft} ltr inputMode={field.type === 'phone' ? 'tel' : field.type === 'email' ? 'email' : 'url'} />;
      break;
    case 'percent':
      control = <TextEditor {...common} value={draft as string} onChange={setDraft} ltr inputMode="decimal" suffix={ctx.locale === 'fa' ? '٪' : '%'} />;
      break;
    case 'duration':
      control = <TextEditor {...common} value={draft as string} onChange={setDraft} ltr inputMode="numeric" suffix="h:mm" />;
      break;
    case 'rating':
      control = (
        <RatingEditor
          value={draft as string}
          saved={cur === undefined || cur === null ? '' : String(cur)}
          max={field.config?.max ?? 5}
          label={ariaName}
          onChange={setDraft}
          onPick={(v) => { setDraft(v); commit(v); }}
          onClear={() => { setDraft(''); commit(''); }}
          invalid={invalid}
          describedBy={describedBy}
        />
      );
      break;
    case 'money':
      control = <MoneyEditor {...common} value={draft as string} onChange={setDraft} currencyLabel={money} />;
      break;
    case 'date':
      control = (
        <DateEditor
          id={inputId}
          locale={ctx.locale}
          value={draft as string}
          onChange={(iso) => { setDraft(iso); commit(iso); }}
          onClear={() => { setDraft(''); commit(''); }}
        />
      );
      break;
    case 'single_select':
    case 'multi_select': {
      const multiple = field.type === 'multi_select';
      control = (
        <ListEditor
          options={field.config?.options ?? []}
          value={draft as string[]}
          multiple={multiple}
          label={ariaName}
          locale={ctx.locale}
          onChange={(v) => { setDraft(v); if (!multiple) commit(v); }}
        />
      );
      break;
    }
    case 'province':
    case 'city': {
      const pf = field.type === 'city' ? row.cells[field.config?.province_field_id ?? ''] : undefined;
      const one = (draft as string[] | string);
      const value = Array.isArray(one) ? one[0] ?? '' : one;
      control = (
        <PlacePicker
          field={field}
          places={ctx.places}
          province={typeof pf === 'string' && pf ? pf : null}
          value={value || null}
          label={ariaName}
          locale={ctx.locale}
          invalid={invalid}
          describedBy={describedBy}
          onChange={(v) => { setDraft(v ?? ''); commit(v ?? ''); }}
        />
      );
      break;
    }
    case 'names':
      // Saved on Done or when the editor closes (a press elsewhere, blur), never per key; Escape discards.
      control = (
        <div className="grid gap-2">
          <NamesEditor
            value={draft as NameItem[]}
            status={row.computed?.[field.id] as NameStatus | undefined}
            onChange={setDraft}
            label={ariaName}
            locale={ctx.locale}
            invalid={invalid}
            describedBy={describedBy}
            autoFocus={grid}
          />
          <Button type="button" size="sm" className="justify-self-start max-md:h-11" onClick={() => commit()}>
            {t('links.done')}
          </Button>
        </div>
      );
      break;
    case 'person': {
      const multiple = !!field.config?.multiple;
      control = (
        <PersonEditor
          table={field.table_id}
          value={draft as string[]}
          multiple={multiple}
          label={ariaName}
          people={ctx.people}
          onPeople={ctx.addPeople}
          onChange={(v) => { setDraft(v); if (!multiple) commit(v); }}
        />
      );
      break;
    }
    case 'currency': {
      const saved = cur && typeof cur === 'object' && !Array.isArray(cur) ? (cur as CurrencyCell).c : null;
      control = (
        <CurrencyEditor
          draft={draft as CurrencyDraft}
          onChange={setDraft}
          currencies={ctx.currencies}
          locale={ctx.locale}
          label={ariaName}
          savedEntry={saved}
          pendingRate={rateBusy}
          onUseToday={useToday}
          invalid={invalid}
          describedBy={describedBy}
        />
      );
      break;
    }
  }

  return (
    <div
      ref={box}
      role="group"
      aria-label={ariaName}
      onKeyDown={onKeyDown}
      onBlur={onBlur}
      className={cn('grid gap-1 whitespace-normal', grid ? 'min-w-0' : 'gap-1.5')}
    >
      {!grid && <label htmlFor={inputId} className="text-sm font-medium">{name}</label>}
      {control}
      {error && <p id={errId} role="alert" className="text-xs text-destructive">{error}</p>}
    </div>
  );
}
