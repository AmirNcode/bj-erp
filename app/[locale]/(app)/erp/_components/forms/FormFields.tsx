'use client';

import { useId, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { parseCellInput } from '@/lib/erp/cellInput';
import { isInputItem, itemHelp, itemLabel, visibleItems, type FormValues } from '@/lib/erp/forms';
import { linkRefLabel } from '@/lib/erp/links';
import type {
  CellValue, ConflictItem, CurrencyCell, ErpField, ErpForm, ErpReason, ErpRow, LinkRef, LinkValue, Person,
} from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { useErpBoot } from '../ErpBootContext';
import { initDraft, toRaw, type Draft } from '../grid/cellDraft';
import { CellView } from '../grid/CellView';
import { ConflictNote } from '../grid/ConflictNote';
import { CurrencyEditor, type CurrencyDraft } from '../grid/editors/CurrencyEditor';
import { DateEditor } from '../grid/editors/DateEditor';
import { LinkPicker } from '../grid/editors/LinkPicker';
import { ListEditor } from '../grid/editors/ListEditor';
import { LongTextEditor } from '../grid/editors/LongTextEditor';
import { MoneyEditor } from '../grid/editors/MoneyEditor';
import { NumberEditor } from '../grid/editors/NumberEditor';
import { PersonEditor } from '../grid/editors/PersonEditor';
import { TextEditor } from '../grid/editors/TextEditor';

export type FormFieldsProps = {
  form: ErpForm; values: FormValues; row?: ErpRow | null; // row: update forms (current cells, auto_no, computed)
  onChange: (fieldId: string, value: CellValue | null, parseError: ErpReason | null) => void;
  errors: Record<string, string>; // field id -> message under the field
  conflicts?: Record<string, ConflictItem>;
  onKeepTheirs?: (fieldId: string) => void;
  onUseMine?: (fieldId: string) => void;
  canAssign: boolean; people: Record<string, Person>; onPeople: (p: Record<string, Person>) => void;
  preview?: boolean; readOnly?: boolean; // both: every input disabled, nothing calls onChange
};

type Locale = 'fa' | 'en';

/** The fields of a form, one column: the renderer behind the fill page and the builder's preview. */
export function FormFields(props: FormFieldsProps) {
  const { form, values, row, errors, conflicts, canAssign, people, preview, readOnly } = props;
  const t = useTranslations('erp');
  const locale: Locale = useLocale() === 'en' ? 'en' : 'fa';
  const boot = useErpBoot();
  const uid = useId();
  const disabled = !!(preview || readOnly);
  // Names of the rows picked in this session, by id (a link value is ids only).
  const [labels, setLabels] = useState<Record<string, string>>({});
  const items = visibleItems(form);

  if (items.length === 0) return <p className="max-w-prose text-sm text-muted-foreground">{t('forms.noItems')}</p>;

  return (
    <div className="grid gap-5">
      {items.map((it) => {
        if (it.t === 'heading') {
          return (
            <h2 key={it.id} className="border-b border-border pb-1 pt-2 text-base font-semibold">
              {locale === 'en' ? it.text_en || it.text_fa : it.text_fa}
            </h2>
          );
        }
        const field = form.fields.find((f) => f.id === it.field_id);
        if (!field) return null;
        const label = itemLabel(it, field, locale);
        const help = itemHelp(it, locale);
        const id = `${uid}-${field.id}`;
        const error = errors[field.id];
        const conflict = conflicts?.[field.id];
        const readOnlyItem = !isInputItem(field, canAssign);
        const describedBy = [help ? `${id}-help` : '', error ? `${id}-err` : ''].filter(Boolean).join(' ') || undefined;
        const star = it.required && !readOnlyItem;

        if (readOnlyItem) {
          return (
            <div key={field.id} className="grid gap-1.5">
              <span className="text-sm font-medium">{label}</span>
              <div className="text-sm text-muted-foreground">
                {row ? (
                  field.type === 'auto_number' ? (
                    <span className="tabular-nums">{row.auto_no ?? '—'}</span>
                  ) : (
                    <CellView row={row} field={field} locale={locale} people={people} currencies={boot.currencies}
                      fields={form.fields} linked={form.linked} />
                  )
                ) : field.type === 'auto_number' ? t('forms.autoOnSave') : '—'}
              </div>
              {help && <p className="text-xs text-muted-foreground">{help}</p>}
            </div>
          );
        }

        return (
          <div key={field.id} className="grid gap-1.5" role="group" aria-label={label}>
            {field.type !== 'checkbox' && (
              <label htmlFor={id} className="text-sm font-medium">
                {label}{star && <span aria-hidden="true"> *</span>}
              </label>
            )}
            <fieldset disabled={disabled} className="m-0 grid min-w-0 gap-1.5 border-0 p-0">
              {field.type === 'link' ? (
                <LinkInput
                  field={field} form={form} row={row ?? null} value={asIds(values[field.id])} label={label} id={id}
                  locale={locale} people={people} labels={labels}
                  onLabels={(l) => setLabels((x) => ({ ...x, ...l }))}
                  onPick={(ids) => props.onChange(field.id, ids, null)}
                />
              ) : (
                <FieldInput
                  field={field} value={values[field.id] ?? null} row={row ?? null} values={values} id={id}
                  label={label} invalid={!!error} describedBy={describedBy}
                  locale={locale} people={people} onPeople={props.onPeople}
                  onChange={(v, reason) => props.onChange(field.id, v, reason)}
                />
              )}
            </fieldset>
            {help && <p id={`${id}-help`} className="text-xs text-muted-foreground">{help}</p>}
            {error && <p id={`${id}-err`} role="alert" className="text-sm text-destructive">{error}</p>}
            {conflict && props.onKeepTheirs && props.onUseMine && (
              <ConflictNote
                item={conflict} field={field} ctx={{ locale, people, currencies: boot.currencies }}
                onKeepTheirs={() => props.onKeepTheirs?.(field.id)} onUseMine={() => props.onUseMine?.(field.id)}
              />
            )}
          </div>
        );
      })}
    </div>
  );
}

const asIds = (v: CellValue | null | undefined): string[] => (Array.isArray(v) ? (v as string[]) : []);

/** One non-link input with its own draft; a changed outside value (keep theirs, reload) replaces the draft. */
function FieldInput({ field, value, row, values, id, label, invalid, describedBy, locale, people, onPeople, onChange }: {
  field: ErpField; value: CellValue | null; row: ErpRow | null; values: FormValues; id: string; label: string;
  invalid: boolean; describedBy?: string; locale: Locale;
  people: Record<string, Person>; onPeople: (p: Record<string, Person>) => void;
  onChange: (v: CellValue | null, reason: ErpReason | null) => void;
}) {
  const boot = useErpBoot();
  const [draft, setDraft] = useState<Draft>(() => initDraft(field, value ?? undefined));
  const key = JSON.stringify(value ?? null);
  const [seen, setSeen] = useState(key);
  if (seen !== key) {
    setSeen(key);
    setDraft(initDraft(field, value ?? undefined));
  }

  // Every change is parsed at once: a good value goes up, a bad one keeps the last good value and reports why.
  const edit = (next: Draft) => {
    setDraft(next);
    const raw = toRaw(field, next);
    const parsed = raw === 'bad' ? { error: 'bad_value' as ErpReason } : parseCellInput(field, raw);
    if ('error' in parsed) { onChange(value, parsed.error); return; }
    setSeen(JSON.stringify(parsed.value ?? null));
    onChange(parsed.value, null);
  };

  if (field.type === 'checkbox') {
    return (
      <label className="flex min-h-9 items-center gap-2 text-sm font-medium">
        <input
          id={id}
          type="checkbox"
          className="size-4 accent-primary"
          checked={draft === true}
          aria-describedby={describedBy}
          aria-invalid={invalid || undefined}
          onChange={(e) => edit(e.target.checked)}
        />
        {label}
      </label>
    );
  }

  const common = { id, label, invalid, describedBy };
  switch (field.type) {
    case 'text':
      return <TextEditor {...common} value={draft as string} onChange={edit} />;
    case 'long_text':
      return <LongTextEditor {...common} value={draft as string} onChange={edit} />;
    case 'number':
      return <NumberEditor {...common} value={draft as string} onChange={edit} />;
    case 'money': {
      const link = field.config?.currency_field_id
        ? (values[field.config.currency_field_id] ?? row?.cells[field.config.currency_field_id])
        : undefined;
      const entry = link && typeof link === 'object' && !Array.isArray(link)
        ? boot.currencies.find((c) => c.id === (link as CurrencyCell).c) : undefined;
      return <MoneyEditor {...common} value={draft as string} onChange={edit} currencyLabel={entry ? entry.symbol || entry.iso_code : ''} />;
    }
    case 'date':
      return <DateEditor id={id} locale={locale} value={draft as string} onChange={edit} onClear={() => edit('')} />;
    case 'single_select':
    case 'multi_select':
      return (
        <ListEditor options={field.config?.options ?? []} value={draft as string[]} multiple={field.type === 'multi_select'}
          label={label} locale={locale} invalid={invalid} describedBy={describedBy} onChange={edit} />
      );
    case 'person':
      return (
        <PersonEditor value={draft as string[]} multiple={!!field.config?.multiple} label={label} people={people}
          onPeople={onPeople} invalid={invalid} describedBy={describedBy} onChange={edit} />
      );
    case 'currency': {
      const d = draft as CurrencyDraft;
      return (
        <CurrencyEditor
          draft={d}
          onChange={edit}
          currencies={boot.currencies}
          locale={locale}
          label={label}
          savedEntry={d.c || null}
          pendingRate={false}
          onUseToday={() => {
            const rate = boot.currencies.find((c) => c.id === d.c)?.general_rate;
            if (rate) edit({ ...d, r: String(rate) });
          }}
          invalid={invalid}
          describedBy={describedBy}
        />
      );
    }
    default:
      return null;
  }
}

/** Chips of the chosen rows + a button that opens the row picker. */
function LinkInput({ field, form, row, value, label, id, locale, people, labels, onLabels, onPick }: {
  field: ErpField; form: ErpForm; row: ErpRow | null; value: string[]; label: string; id: string; locale: Locale;
  people: Record<string, Person>; labels: Record<string, string>; onLabels: (l: Record<string, string>) => void;
  onPick: (ids: string[]) => void;
}) {
  const t = useTranslations('erp');
  const boot = useErpBoot();
  const [adding, setAdding] = useState(false);
  const target = field.config.target_table_id ? form.linked[field.config.target_table_id] : undefined;
  const primary = target?.fields.find((f) => f.id === target.primary_field_id);
  const lctx = { locale, people, currencies: boot.currencies };
  const raw = row?.computed?.[field.id];
  const held: LinkRef[] = raw && typeof raw === 'object' && !Array.isArray(raw) && 'rows' in raw ? (raw as LinkValue).rows : [];
  const nameOf = (rid: string): string => {
    const ref = held.find((r) => r.id === rid);
    return labels[rid] ?? (ref ? linkRefLabel(ref, primary, lctx) : '—');
  };
  const known = Object.fromEntries(value.map((rid) => [rid, nameOf(rid)]));

  return (
    <div className="grid gap-1.5">
      {value.length === 0 ? (
        <p className="text-sm text-muted-foreground">—</p>
      ) : (
        <ul className="flex flex-wrap gap-1.5">
          {value.map((rid) => (
            <li key={rid} className={cn('inline-flex items-center rounded-sm bg-secondary ps-2 text-sm', target?.retired && 'text-muted-foreground')}>
              <span className="max-w-[16rem] truncate">{nameOf(rid)}</span>
              <button
                type="button"
                aria-label={t('links.remove', { name: nameOf(rid) })}
                onClick={() => onPick(value.filter((x) => x !== rid))}
                className="inline-flex size-8 items-center justify-center rounded-sm outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-11"
              >
                <X className="size-3.5" aria-hidden="true" />
              </button>
            </li>
          ))}
        </ul>
      )}
      {!adding ? (
        <Button id={id} type="button" variant="outline" size="sm" aria-label={`${label}: ${t('links.add')}`}
          onClick={() => setAdding(true)} className="justify-self-start max-md:h-11">
          {t('links.add')}
        </Button>
      ) : (
        <LinkPicker
          field={field}
          target={target}
          rowId={row?.id ?? null}
          selected={value.map((rid) => ({ id: rid, p: null }))}
          labels={known}
          multiple={field.config.multiple === true}
          locale={locale}
          people={people}
          currencies={boot.currencies}
          onCancel={() => setAdding(false)}
          onDone={(r) => {
            setAdding(false);
            onLabels(r.labels);
            if (r.added.length === 0 && r.removed.length === 0) return;
            onPick(r.ids);
          }}
        />
      )}
    </div>
  );
}
