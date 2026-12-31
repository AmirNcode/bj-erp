'use client';

import { erpLabel } from '@/lib/erp/format';
import { showRate } from '@/lib/erp/currencyForm';
import { useId, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { parseCellInput } from '@/lib/erp/cellInput';
import { isInputItem, itemHelp, itemLabel, shownItems, visibleItems, type FormValues } from '@/lib/erp/forms';
import { startFill } from '@/lib/erp/formClear';
import { parseNames } from '@/lib/erp/names';
import { formatPhone } from '@/lib/erp/phone';
import { cityFieldsOf, placeName } from '@/lib/erp/places';
import { linkRefLabel } from '@/lib/erp/links';
import {
  MAX_NEW_ROWS, addDraft, draftLabel, dropUnlinkedDrafts, mergePick, removeDraft, type NewRowDraft,
} from '@/lib/erp/subforms';
import {
  isAutomatic, type NameItem, type NameStatus, type CellValue, type ConflictItem, type CurrencyCell, type ErpField, type ErpForm, type ErpReason, type ErpRow, type LinkRef,
  type LinkValue, type Person,
} from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { cn } from '@/lib/utils';
import { useErpBoot, useRefreshRates } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';
import { initDraft, toRaw, type Draft } from '../grid/cellDraft';
import { CellView } from '../grid/CellView';
import { ConflictNote } from '../grid/ConflictNote';
import { CurrencyPicker, PlacePicker } from '../grid/pickers';
import { CurrencyEditor, type CurrencyDraft } from '../grid/editors/CurrencyEditor';
import { DateEditor } from '../grid/editors/DateEditor';
import { LinkPicker } from '../grid/editors/LinkPicker';
import { ListEditor } from '../grid/editors/ListEditor';
import { LongTextEditor } from '../grid/editors/LongTextEditor';
import { MoneyEditor } from '../grid/editors/MoneyEditor';
import { NumberEditor } from '../grid/editors/NumberEditor';
import { PersonEditor } from '../grid/editors/PersonEditor';
import { RatingEditor } from '../grid/editors/RatingEditor';
import { NamesEditor } from '../grid/editors/NamesEditor';
import { TextEditor } from '../grid/editors/TextEditor';
import { Tag } from '../ui/Tag';
import { SubformPanel } from './SubformPanel';
import { useRuleText } from './ruleText';

export type FormFieldsProps = {
  /** Builder preview: labels, help and headings in this language instead of the page's. */
  locale?: Locale;
  form: ErpForm; values: FormValues; row?: ErpRow | null; // row: update forms (current cells, auto_no, computed)
  onChange: (fieldId: string, value: CellValue | null, parseError: ErpReason | null) => void;
  errors: Record<string, string>; // field id -> message under the field
  conflicts?: Record<string, ConflictItem>;
  onKeepTheirs?: (fieldId: string) => void;
  onUseMine?: (fieldId: string) => void;
  canAssign: boolean; people: Record<string, Person>; onPeople: (p: Record<string, Person>) => void;
  /** Both: every input disabled, nothing calls onChange. Preview also draws every field, with a tag under those that have a rule. */
  preview?: boolean; readOnly?: boolean;
  /** False on forms: a currency is picked without a deal rate box (FR-107). Default true. */
  rateBox?: boolean;
  // Sub-forms (new rows of a link field): drafts live in the fill page; absent = links work as before.
  drafts?: NewRowDraft[];
  onDrafts?: (drafts: NewRowDraft[], values: FormValues) => void;
  onDraftChange?: (draftId: string, fieldId: string, value: CellValue | null, parseError: ErpReason | null) => void;
  /** Runs Done on a draft; false when it stays open (incomplete). */
  onDraftDone?: (draftId: string) => boolean;
  /** Nothing typed or picked in the draft (an entry that does not parse counts as typed). */
  isBlankDraft?: (d: NewRowDraft) => boolean;
  draftErrors?: Record<string, Record<string, string>>; // draft id -> field id -> message
  openDraft?: string | null;
  onOpenDraft?: (id: string | null) => void;
};

type Locale = 'fa' | 'en';

/** The fields of a form, one column: the renderer behind the fill page and the builder's preview. */
export function FormFields(props: FormFieldsProps) {
  const { form, values, row, errors, conflicts, canAssign, people, preview, readOnly } = props;
  const t = useTranslations('erp');
  const pageLocale = useLocale();
  const locale: Locale = props.locale ?? (pageLocale === 'en' ? 'en' : 'fa');
  const boot = useErpBoot();
  const uid = useId();
  const disabled = !!(preview || readOnly);
  // Names of the rows picked in this session, by id (a link value is ids only).
  const [labels, setLabels] = useState<Record<string, string>>({});
  const items = preview ? visibleItems(form) : shownItems(form, values);
  const ruleText = useRuleText(form, locale);

  if (items.length === 0) return <p className="max-w-prose text-sm text-muted-foreground">{t('forms.noItems')}</p>;

  return (
    <div className="grid gap-5">
      {items.map((it) => {
        if (it.t === 'heading') {
          return (
            <h2 key={it.id} className="border-b border-border pb-1 pt-2 text-sm font-semibold text-primary">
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
        // City: the province of this form's Province item, else of the loaded row (update forms).
        const provinceId = field.type === 'city' ? field.config?.province_field_id : undefined;
        const provinceOnForm = !!provinceId && items.some((x) => x.t === 'field' && x.field_id === provinceId);
        const cityProvince = provinceId
          ? (provinceOnForm ? values[provinceId] : row?.cells[provinceId])
          : undefined;
        const cityCode = typeof cityProvince === 'string' ? cityProvince : null;
        const cityHelp = provinceId && !provinceOnForm
          ? (cityCode ? t('forms.cityOf', { name: placeName('province', cityCode, boot.places, locale) }) : t('forms.cityNoProvince'))
          : null;
        const describedByAll = [describedBy, cityHelp ? `${id}-cityhelp` : ''].filter(Boolean).join(' ') || undefined;
        const change = (v: CellValue | null, reason: ErpReason | null) => {
          props.onChange(field.id, v, reason);
          // A new province clears the cities that follow it in this form.
          if (field.type === 'province' && (values[field.id] ?? null) !== (v ?? null)) {
            for (const c of cityFieldsOf(form.fields, field.id)) {
              if (items.some((x) => x.t === 'field' && x.field_id === c.id)) props.onChange(c.id, null, null);
            }
          }
        };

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
                ) : field.type === 'auto_number' || isAutomatic(field.type) ? t('forms.autoOnSave') : '—'}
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
                  newForm={it.new_form} values={values} preview={!!preview} props={props}
                />
              ) : (
                <FieldInput
                  field={field} value={values[field.id] ?? null} row={row ?? null} values={values} id={id}
                  label={label} invalid={!!error} describedBy={describedByAll}
                  locale={locale} people={people} onPeople={props.onPeople} cityProvince={cityCode}
                  onChange={change} rateBox={props.rateBox}
                />
              )}
            </fieldset>
            {preview && ruleText(it) && <Tag className="justify-self-start">{ruleText(it)}</Tag>}
            {cityHelp && <p id={`${id}-cityhelp`} className="text-xs text-muted-foreground">{cityHelp}</p>}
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
export function FieldInput({ field, value, row, values, id, label, invalid, describedBy, locale, people, onPeople, onChange, cityProvince, rateBox = true }: {
  cityProvince: string | null;
  field: ErpField; value: CellValue | null; row: ErpRow | null; values: FormValues; id: string; label: string;
  invalid: boolean; describedBy?: string; locale: Locale;
  people: Record<string, Person>; onPeople: (p: Record<string, Person>) => void;
  onChange: (v: CellValue | null, reason: ErpReason | null) => void;
  /** False: the currency picker alone, with the rate that will apply under it. */
  rateBox?: boolean;
}) {
  const t = useTranslations('erp');
  const boot = useErpBoot();
  const refreshRates = useRefreshRates();
  const [rateLoading, setRateLoading] = useState(false);
  const [rateError, setRateError] = useState(false);
  const edits = useRef(0);
  const [draft, setDraft] = useState<Draft>(() => initDraft(field, value ?? undefined));
  const key = JSON.stringify(value ?? null);
  const [seen, setSeen] = useState(key);
  if (seen !== key) {
    setSeen(key);
    setDraft(initDraft(field, value ?? undefined));
  }

  // Every change is parsed at once: a good value goes up, a bad one keeps the last good value and reports why.
  const edit = (next: Draft) => {
    edits.current += 1;
    setRateError(false);
    setDraft(next);
    const raw = toRaw(field, next);
    const parsed = raw === 'bad' ? { error: 'bad_value' as ErpReason } : parseCellInput(field, raw);
    if ('error' in parsed) { onChange(value, parsed.error); return; }
    setSeen(JSON.stringify(parsed.value ?? null));
    onChange(parsed.value, null);
  };

  if (field.type === 'province' || field.type === 'city') {
    return (
      <PlacePicker field={field} places={boot.places} province={cityProvince} value={typeof value === 'string' ? value : null}
        onChange={(v) => onChange(v, null)} label={label} locale={locale} invalid={invalid} describedBy={describedBy} />
    );
  }

  if (field.type === 'names') {
    // Blank boxes stay in the value so typing is never interrupted; the fill page drops them on submit (`parseNames`).
    const items = Array.isArray(value) ? (value as NameItem[]) : [];
    const status = row?.computed?.[field.id] as NameStatus | undefined;
    return (
      <NamesEditor value={items} status={status} label={label} locale={locale} invalid={invalid} describedBy={describedBy}
        onChange={(v) => { const p = parseNames(v); onChange(v, p.ok ? null : p.reason); }} />
    );
  }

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
        // A currency the form cleared is `null` here: the record's own must not come back in the label.
        ? (field.config.currency_field_id in values ? values : row?.cells ?? {})[field.config.currency_field_id]
        : undefined;
      const entry = link && typeof link === 'object' && !Array.isArray(link)
        ? boot.currencies.find((c) => c.id === (link as CurrencyCell).c) : undefined;
      return <MoneyEditor {...common} value={draft as string} onChange={edit} currencyLabel={entry ? entry.symbol || entry.iso_code : ''} />;
    }
    case 'phone':
      // Dashes appear on leaving the box, never while typing.
      return (
        <div onBlur={() => { const f2 = formatPhone(draft as string); if (f2 !== draft) edit(f2); }}>
          <TextEditor {...common} value={draft as string} onChange={edit} ltr inputMode="tel" />
        </div>
      );
    case 'email':
    case 'url':
      return <TextEditor {...common} value={draft as string} onChange={edit} ltr inputMode={field.type === 'email' ? 'email' : 'url'} />;
    case 'percent':
      return <TextEditor {...common} value={draft as string} onChange={edit} ltr inputMode="decimal" suffix={locale === 'fa' ? '٪' : '%'} />;
    case 'duration':
      return <TextEditor {...common} value={draft as string} onChange={edit} ltr inputMode="numeric" suffix="h:mm" />;
    case 'rating':
      return (
        <RatingEditor value={draft as string} saved={draft as string} max={field.config?.max ?? 5} label={label}
          invalid={invalid} describedBy={describedBy} onChange={edit} onPick={edit} onClear={() => edit('')} />
      );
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
        <PersonEditor table={field.table_id} value={draft as string[]} multiple={!!field.config?.multiple} label={label} people={people}
          onPeople={onPeople} invalid={invalid} describedBy={describedBy} onChange={edit} />
      );
    case 'currency': {
      const d = draft as CurrencyDraft;
      if (!rateBox) {
        const stored = row?.cells[field.id] as CurrencyCell | undefined;
        // The record's own deal rate stays while its currency does; another currency starts without one.
        const pick = (c: string) => edit({ c, r: c && stored?.c === c && stored.r != null ? String(stored.r) : '' });
        const today = boot.currencies.find((c) => c.id === d.c)?.general_rate;
        return (
          <div className="grid gap-1.5">
            <CurrencyPicker currencies={boot.currencies} value={d.c ? [d.c] : []} onChange={(v) => pick(v[0] ?? '')}
              multiple={false} label={label} locale={locale} />
            {d.c && (
              <p className="whitespace-normal text-xs text-muted-foreground">
                {d.r ? t('forms.recordRate', { rate: showRate(d.r, locale) }) : today ? t('forms.todayRate', { rate: showRate(today, locale) }) : t('forms.noRateYet')}
              </p>
            )}
          </div>
        );
      }
      const copyToday = async () => {
        const asked = edits.current;
        setRateLoading(true);
        const rates = await refreshRates();
        setRateLoading(false);
        // The currency or the rate was changed while waiting: the answer is about something else now.
        if (edits.current !== asked) return;
        if (!rates) { setRateError(true); return; }
        const rate = rates[d.c];
        if (rate) edit({ ...d, r: String(rate) });
      };
      return (
        <CurrencyEditor
          draft={d}
          onChange={edit}
          currencies={boot.currencies}
          locale={locale}
          label={label}
          savedEntry={d.c || null}
          pendingRate={rateLoading}
          onUseToday={() => void copyToday()}
          rateError={rateError ? t('edit.rateRefreshFailed') : null}
          invalid={invalid}
          describedBy={describedBy}
        />
      );
    }
    default:
      return null;
  }
}

/** Chips of the chosen rows + a button that opens the row picker (+ new rows typed inline when the item has a sub-form). */
function LinkInput({ field, form, row, value, label, id, locale, people, labels, onLabels, onPick, newForm, values, preview, props }: {
  field: ErpField; form: ErpForm; row: ErpRow | null; value: string[]; label: string; id: string; locale: Locale;
  people: Record<string, Person>; labels: Record<string, string>; onLabels: (l: Record<string, string>) => void;
  onPick: (ids: string[]) => void;
  newForm?: string; values: FormValues; preview: boolean; props: FormFieldsProps;
}) {
  const t = useTranslations('erp');
  const boot = useErpBoot();
  const [adding, setAdding] = useState(false);
  const [discard, setDiscard] = useState<{ name: string; run: () => void } | null>(null);
  const target = field.config.target_table_id ? form.linked[field.config.target_table_id] : undefined;
  const primary = target?.fields.find((f) => f.id === target.primary_field_id);
  const lctx = { locale, people, currencies: boot.currencies, places: boot.places };
  const raw = row?.computed?.[field.id];
  const held: LinkRef[] = raw && typeof raw === 'object' && !Array.isArray(raw) && 'rows' in raw ? (raw as LinkValue).rows : [];
  const multiple = field.config.multiple === true;

  const { drafts, onDrafts, draftErrors, openDraft, onOpenDraft } = props;
  const sub = newForm ? form.subforms?.[newForm] : undefined;
  const live = !!(sub && newForm && onDrafts && drafts);
  const mine = (drafts ?? []).filter((d) => d.fieldId === field.id);
  const draftIds = mine.map((d) => d.id);
  const draftOf = (rid: string) => mine.find((d) => d.id === rid);
  const draftName = (d: NewRowDraft) => (sub && draftLabel(sub, d)) || t('forms.newUnnamed');

  const nameOf = (rid: string): string => {
    const ref = held.find((r) => r.id === rid);
    return labels[rid] ?? (ref ? linkRefLabel(ref, primary, lctx) : '—');
  };
  const known = Object.fromEntries(value.filter((rid) => !draftOf(rid)).map((rid) => [rid, nameOf(rid)]));

  const apply = (next: string[]) => {
    if (live) onDrafts(dropUnlinkedDrafts(drafts, field.id, next), { ...values, [field.id]: next });
    else onPick(next);
  };
  const isBlank = (d: NewRowDraft) => props.isBlankDraft?.(d) ?? false;
  // A draft with entries is never dropped without asking.
  const guarded = (lost: NewRowDraft[], run: () => void) => {
    const worth = lost.find((d) => !isBlank(d));
    if (worth) setDiscard({ name: draftName(worth), run }); else run();
  };
  // One sub-form open at a time: another chip opens once the open one passes Done.
  const openOther = (id: string) => {
    if (openDraft === id || (openDraft && props.onDraftDone?.(openDraft) === false)) return;
    onOpenDraft?.(id);
  };
  const dropDraft = (d: NewRowDraft) => {
    if (openDraft === d.id) onOpenDraft?.(null);
    const r = removeDraft(values, drafts ?? [], d.id);
    onDrafts?.(r.drafts, r.values);
  };

  const addName = (() => {
    if (!newForm) return '';
    const s = sub ?? boot.forms.find((x) => x.id === newForm);
    return s ? erpLabel(s, locale) : '';
  })();
  const open = openDraft ? mine.find((d) => d.id === openDraft) : undefined;
  // A new row gets its chip with Done; until then only its open sub-form shows.
  const chips = value.filter((rid) => !(open && open.id === rid && !open.done));

  return (
    <div className="grid gap-1.5">
      {chips.length === 0 ? (
        <p className="text-sm text-muted-foreground">—</p>
      ) : (
        <ul className="flex flex-wrap gap-1.5">
          {chips.map((rid) => {
            const d = draftOf(rid);
            const text = d ? t('forms.newChip', { name: draftName(d) }) : nameOf(rid);
            return (
              <li key={rid} className={cn('inline-flex items-center rounded-sm bg-secondary ps-2 text-sm', target?.retired && 'text-muted-foreground')}>
                {d ? (
                  <button
                    type="button"
                    aria-label={t('forms.newEdit', { name: draftName(d) })}
                    onClick={() => openOther(d.id)}
                    className="max-w-[16rem] truncate text-start outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:min-h-11"
                  >
                    {text}
                  </button>
                ) : (
                  <span className="max-w-[16rem] truncate">{text}</span>
                )}
                <button
                  type="button"
                  aria-label={t('links.remove', { name: d ? draftName(d) : nameOf(rid) })}
                  onClick={() => (d ? guarded([d], () => dropDraft(d)) : apply(value.filter((x) => x !== rid)))}
                  className="inline-flex size-8 items-center justify-center rounded-sm outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-11"
                >
                  <X className="size-3.5" aria-hidden="true" />
                </button>
              </li>
            );
          })}
        </ul>
      )}
      {!adding ? (
        <div className="flex flex-wrap items-center gap-2">
          <Button id={id} type="button" variant="outline" size="sm" aria-label={`${label}: ${t('links.add')}`}
            onClick={() => setAdding(true)} className="justify-self-start max-md:h-11">
            {t('links.add')}
          </Button>
          {preview && newForm && addName && (
            <Button type="button" variant="outline" size="sm" disabled className="max-md:h-11">
              {t('forms.addNew', { name: addName })}
            </Button>
          )}
          {live && (drafts.length >= MAX_NEW_ROWS ? (
            <p className="text-sm text-muted-foreground">{t('forms.newCap')}</p>
          ) : (
            // aria-disabled, not disabled: the pressed button keeps the keyboard focus while its sub-form is open.
            <Button type="button" variant="outline" size="sm" aria-disabled={!!openDraft}
              className="aria-disabled:cursor-default aria-disabled:opacity-50 aria-disabled:hover:bg-background max-md:h-11"
              onClick={() => {
                if (openDraft) return;
                const nid = newId();
                const start = startFill(sub!, null, boot.caps.build || sub!.table.access === 'edit');
                const r = addDraft(values, drafts, field, newForm!, nid, start.values, [...start.cleared]);
                if (r.drafts === drafts) return;
                // A single link swaps its picked rows / earlier draft for the new one.
                const replaced = drafts.filter((x) => x.fieldId === field.id && !r.drafts.includes(x));
                guarded(replaced, () => { onDrafts(r.drafts, r.values); onOpenDraft?.(nid); });
              }}>
              {t('forms.addNew', { name: addName })}
            </Button>
          ))}
        </div>
      ) : (
        <LinkPicker
          field={field}
          target={target}
          rowId={row?.id ?? null}
          selected={value.filter((rid) => !draftOf(rid)).map((rid) => ({ id: rid, p: null }))}
          labels={known}
          multiple={multiple}
          locale={locale}
          people={people}
          currencies={boot.currencies}
          onCancel={() => setAdding(false)}
          onDone={(r) => {
            setAdding(false);
            onLabels(r.labels);
            if (r.added.length === 0 && r.removed.length === 0) return;
            if (!live) { onPick(r.ids); return; }
            const next = mergePick(value, draftIds, r.ids, multiple);
            const lost = mine.filter((d) => !next.includes(d.id));
            guarded(lost, () => apply(next));
          }}
        />
      )}
      {live && sub && open && (
        <SubformPanel
          key={open.id}
          sub={sub}
          draft={open}
          canAssign={boot.caps.build || sub.table.access === 'edit'}
          people={people}
          onPeople={props.onPeople}
          errors={draftErrors?.[open.id] ?? {}}
          onChange={(fid, v, reason) => props.onDraftChange?.(open.id, fid, v, reason)}
          onDone={() => props.onDraftDone?.(open.id)}
          onRemove={() => guarded([open], () => dropDraft(open))}
        />
      )}
      <Dialog open={discard !== null} onOpenChange={(o) => { if (!o) setDiscard(null); }}>
        <ModalContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{t('forms.newDiscardTitle')}</DialogTitle>
            <DialogDescription>{t('forms.newDiscardBody', { name: discard?.name ?? '' })}</DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setDiscard(null)} className="max-md:h-11">{t('common.cancel')}</Button>
            <Button type="button" onClick={() => { const run = discard?.run; setDiscard(null); run?.(); }} className="max-md:h-11">
              {t('forms.newDiscard')}
            </Button>
          </DialogFooter>
        </ModalContent>
      </Dialog>
    </div>
  );
}
