'use client';

import { useEffect, useId, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { erpTable, saveField, setPrimary } from '@/lib/actions/erp';
import { erpErrorText, validateFieldForm } from '@/lib/erp/fieldForm';
import { erpLabel } from '@/lib/erp/format';
import { formulaText } from '@/lib/erp/formula';
import { normaliseDigits } from '@/lib/erp/query';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { nativeSelectClass } from '@/lib/native-select';
import { isAutomatic, type ErpField, type ErpReason, FieldConfig, FieldInput, FieldType, FormulaKind, FormulaNode, ListOption, RollupFn, RowFilter } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';
import { useErpBoot } from '../ErpBootContext';
import type { TableCtx } from '../grid/types';
import { OptionsEditor } from './OptionsEditor';
import { LinkConfig } from './LinkConfig';
import { LookupConfig } from './LookupConfig';
import { FormulaConfig } from './FormulaConfig';
import { RollupConfig } from './RollupConfig';
import { TypePicker } from './TypePicker';

const label = 'text-sm font-medium';
const isList = (t: FieldType) => t === 'single_select' || t === 'multi_select';

/** Decimal places 0–4. */
export function DecimalsSelect({ id, value, onChange }: { id: string; value: number; onChange: (n: number) => void }) {
  const t = useTranslations('erp.build');
  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className={label}>{t('decimals')}</label>
      <select id={id} value={value} onChange={(e) => onChange(Number(e.target.value))} className={`${nativeSelectClass} ${FIELD_W.number} max-md:h-11`}>
        {[0, 1, 2, 3, 4].map((n) => <option key={n} value={n}>{n}</option>)}
      </select>
    </div>
  );
}

/** Percent decimals 0–2. */
export function PercentDecimalsSelect({ id, value, onChange }: { id: string; value: number; onChange: (n: number) => void }) {
  const t = useTranslations('erp.build');
  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className={label}>{t('percentDecimals')}</label>
      <select id={id} value={value} onChange={(e) => onChange(Number(e.target.value))} className={`${nativeSelectClass} ${FIELD_W.number} max-md:h-11`}>
        {[0, 1, 2].map((n) => <option key={n} value={n}>{n}</option>)}
      </select>
    </div>
  );
}

/** Highest rating 3–10. */
export function RatingMaxSelect({ id, value, onChange }: { id: string; value: number; onChange: (n: number) => void }) {
  const t = useTranslations('erp.build');
  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className={label}>{t('ratingMax')}</label>
      <select id={id} value={value} onChange={(e) => onChange(Number(e.target.value))} className={`${nativeSelectClass} ${FIELD_W.number} max-md:h-11`}>
        {[3, 4, 5, 6, 7, 8, 9, 10].map((n) => <option key={n} value={n}>{n}</option>)}
      </select>
    </div>
  );
}

/** Currency-field select for a money field, with a one-click "Add a Currency field". */
export function CurrencyFieldPicker({ id, tableId, fields, value, onChange, error, onCreated }: {
  id: string; tableId: string; fields: ErpField[]; value: string; onChange: (id: string) => void;
  error?: string | null; onCreated?: (f: ErpField) => void;
}) {
  const t = useTranslations('erp');
  const [pending, setPending] = useState(false);
  const [createError, setCreateError] = useState<string | null>(null);
  const options = fields.filter((f) => f.active && f.type === 'currency');
  const shown = createError ?? error ?? null;

  async function create() {
    setPending(true);
    setCreateError(null);
    const r = await saveField({ table_id: tableId, type: 'currency', name_fa: 'ارز', name_en: 'Currency' });
    setPending(false);
    if (!r.ok) return setCreateError(erpErrorText(t, r));
    onCreated?.(r.data);
    onChange(r.data.id);
  }

  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className={label}>{t('build.currencyField')}</label>
      {options.length > 0 ? (
        <select
          id={id}
          value={value}
          onChange={(e) => onChange(e.target.value)}
          aria-invalid={shown ? true : undefined}
          aria-describedby={`${id}-hint${shown ? ` ${id}-err` : ''}`}
          className={`${nativeSelectClass} ${FIELD_W.name} max-md:h-11`}
        >
          <option value="">—</option>
          {options.map((f) => <option key={f.id} value={f.id}>{f.name_fa ? `${f.name_fa} / ${f.name_en}` : f.name_en}</option>)}
        </select>
      ) : (
        <div className="grid gap-2">
          <p id={`${id}-hint`} className="text-sm text-muted-foreground">{t('build.needCurrencyField')}</p>
          <Button type="button" variant="outline" pending={pending} onClick={create} className="max-md:h-11 max-md:w-full md:w-fit">
            <Plus aria-hidden="true" />
            {t('build.createCurrencyField')}
          </Button>
        </div>
      )}
      {options.length > 0 && <p id={`${id}-hint`} className="text-sm text-muted-foreground">{t('build.currencyFieldHint')}</p>}
      {shown && <p id={`${id}-err`} className="text-sm text-destructive">{shown}</p>}
    </div>
  );
}

/** Province-field select for a city field, with a one-click "Add a Province field". */
function ProvinceFieldPicker({ id, tableId, fields, value, onChange, error, onCreated }: {
  id: string; tableId: string; fields: ErpField[]; value: string; onChange: (id: string) => void;
  error?: string | null; onCreated?: (f: ErpField) => void;
}) {
  const t = useTranslations('erp');
  const [pending, setPending] = useState(false);
  const [createError, setCreateError] = useState<string | null>(null);
  const options = fields.filter((f) => f.active && f.type === 'province');
  const shown = createError ?? error ?? null;

  async function create() {
    setPending(true);
    setCreateError(null);
    const r = await saveField({ table_id: tableId, type: 'province', name_fa: 'استان', name_en: 'Province' });
    setPending(false);
    if (!r.ok) return setCreateError(erpErrorText(t, r));
    onCreated?.(r.data);
    onChange(r.data.id);
  }

  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className={label}>{t('build.provinceField')}</label>
      {options.length > 0 ? (
        <select
          id={id}
          value={value}
          onChange={(e) => onChange(e.target.value)}
          aria-invalid={shown ? true : undefined}
          aria-describedby={`${id}-hint${shown ? ` ${id}-err` : ''}`}
          className={`${nativeSelectClass} ${FIELD_W.name} max-md:h-11`}
        >
          <option value="">—</option>
          {options.map((f) => <option key={f.id} value={f.id}>{f.name_fa ? `${f.name_fa} / ${f.name_en}` : f.name_en}</option>)}
        </select>
      ) : (
        <div className="grid gap-2">
          <p id={`${id}-hint`} className="text-sm text-muted-foreground">{t('build.needProvinceField')}</p>
          <Button type="button" variant="outline" pending={pending} onClick={create} className="max-md:h-11 max-md:w-full md:w-fit">
            <Plus aria-hidden="true" />
            {t('build.createProvinceField')}
          </Button>
        </div>
      )}
      {options.length > 0 && <p id={`${id}-hint`} className="text-sm text-muted-foreground">{t('build.provinceFieldHint')}</p>}
      {shown && <p id={`${id}-err`} className="text-sm text-destructive">{shown}</p>}
    </div>
  );
}

function NumberBox({ id, label: text, help, value, onChange, error }: {
  id: string; label: string; help: string; value: string; onChange: (v: string) => void; error: string | null;
}) {
  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className={label}>{text}</label>
      <Input id={id} dir="ltr" inputMode="numeric" value={value} onChange={(e) => onChange(e.target.value)}
        aria-invalid={error ? true : undefined} aria-describedby={`${id}-help${error ? ` ${id}-err` : ''}`}
        className={`${FIELD_W.number} max-md:h-11`} />
      <p id={`${id}-help`} className="max-w-prose text-sm text-muted-foreground">{help}</p>
      {error && <p id={`${id}-err`} className="text-sm text-destructive">{error}</p>}
    </div>
  );
}

/** Field types that can be the primary column (SQL `app_erp_set_primary`). */
const PRIMARY_TYPES: FieldType[] = ['text', 'number', 'date', 'auto_number'];

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx; field?: ErpField };

/** Add field (no `field`) or rename and settings (`field`: the type is shown, never sent). */
export function FieldDialog({ open, onOpenChange, ...rest }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-[600px]">
        <FieldForm onClose={() => onOpenChange(false)} {...rest} />
      </ModalContent>
    </Dialog>
  );
}

function FieldForm({ ctx, field, onClose }: Omit<Props, 'open' | 'onOpenChange'> & { onClose: () => void }) {
  const t = useTranslations('erp');
  const router = useRouter();
  const boot = useErpBoot();
  const id = useId();
  const edit = !!field;
  const wasPrimary = !!field && field.id === ctx.table.primary_field_id;
  const [primary, setPrimaryBox] = useState(wasPrimary);
  const [primaryError, setPrimaryError] = useState<string | null>(null);
  const [fa, setFa] = useState(field?.name_fa ?? '');
  const [en, setEn] = useState(field?.name_en ?? '');
  const [type, setType] = useState<FieldType>(field?.type ?? 'text');
  const [decimals, setDecimals] = useState(field?.config.decimals ?? (field?.type === 'money' ? 2 : 0));
  const [currencyId, setCurrencyId] = useState(field?.config.currency_field_id ?? '');
  const [showRial, setShowRial] = useState(field?.config.show_rial ?? false);
  const [options, setOptions] = useState<ListOption[]>(field?.config.options ?? []);
  const [targetTable, setTargetTable] = useState(field?.config.target_table_id ?? '');
  const [multiple, setMultiple] = useState(field?.config.multiple ?? (field?.type === 'person' ? false : true));
  const [assign, setAssign] = useState(field?.config.assign ?? false);
  const [linkFieldId, setLinkFieldId] = useState(field?.config.link_field_id ?? '');
  const [targetFieldId, setTargetFieldId] = useState(field?.config.target_field_id ?? '');
  const [fn, setFn] = useState<RollupFn | ''>(field?.config.fn ?? '');
  const [condition, setCondition] = useState<RowFilter | undefined>(field?.config.condition);
  const [rollDecimals, setRollDecimals] = useState(field?.config.decimals ?? 0);
  const [formulaTextValue, setFormulaText] = useState(() =>
    field?.type === 'formula' && field.config.ast ? formulaText(field.config.ast, [...ctx.table.fields], ctx.locale) : '');
  const [formulaRes, setFormulaRes] = useState<{ ast: FormulaNode; kind: FormulaKind } | null>(null);
  const [formulaError, setFormulaError] = useState<string | null>(null);
  const [provinceFieldId, setProvinceFieldId] = useState(field?.config.province_field_id ?? '');
  const [defList, setDefList] = useState<string[]>(() => {
    const d = field?.config.default;
    return Array.isArray(d) ? d : typeof d === 'string' && d ? [d] : [];
  });
  const [defCheck, setDefCheck] = useState(field?.config.default === true);
  const [defDropped, setDefDropped] = useState(false);
  const [ratingMax, setRatingMax] = useState(field?.config.max ?? 5);
  const [hasRows, setHasRows] = useState(false);
  const [startNumber, setStartNumber] = useState('1');
  const [nextNumber, setNextNumber] = useState('');
  const [nextTouched, setNextTouched] = useState(false);
  const nextTouchedRef = useRef(false);
  const [numErr, setNumErr] = useState<string | null>(null);
  const [multipleError, setMultipleError] = useState<string | null>(null);
  const [extra, setExtra] = useState<ErpField[]>([]);
  const [errs, setErrs] = useState<Partial<Record<'name_fa' | 'name_en' | 'type' | 'config', string>>>({});
  const [alert, setAlert] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const savedIds = new Set((field?.config.options ?? []).map((o) => o.id));

  const fields = [...ctx.table.fields, ...extra.filter((x) => !ctx.table.fields.some((f) => f.id === x.id))];
  const hasAuto = ctx.table.fields.some((f) => f.active && f.type === 'auto_number');
  const automaticTaken = new Set(ctx.table.fields.filter((f) => f.active && isAutomatic(f.type)).map((f) => f.type));
  const auto = isAutomatic(type);

  // Auto-number: the table's counter and whether it holds rows (start box only then); fetched once.
  useEffect(() => {
    if (type !== 'auto_number') return;
    let live = true;
    void erpTable(ctx.table.id).then((r) => {
      if (!live || !r.ok) return;
      setHasRows(!!r.data.has_rows);
      if (edit && !nextTouchedRef.current) setNextNumber(String((r.data.auto_seq ?? 0) + 1)); // never over what was already typed
    });
    return () => { live = false; };
  }, [type, edit, ctx.table.id]);

  const linkFields = ctx.table.fields.filter((f) => f.active && f.type === 'link');
  // The bootstrap brings the lists only once a Province / City field exists.
  const refreshPlaces = () => { if (!boot.places) router.refresh(); };
  const provinceOptions = fields.filter((f) => f.active && f.type === 'province');
  const effectiveProvince = provinceFieldId || (!edit && type === 'city' && provinceOptions.length === 1 ? provinceOptions[0].id : '');
  const activeOptions = options.filter((o) => o.active && o.name_fa.trim());
  const optName = (o: ListOption) => (ctx.locale === 'en' ? o.name_en || o.name_fa : o.name_fa);

  function changeOptions(next: ListOption[]) {
    setOptions(next);
    const alive = new Set(next.filter((o) => o.active).map((o) => o.id));
    if (defList.some((x) => !alive.has(x))) {
      setDefList(defList.filter((x) => alive.has(x)));
      setDefDropped(true);
    }
  }
  const pickDefault = (id2: string) => {
    setDefDropped(false);
    if (type === 'single_select') return setDefList(id2 ? [id2] : []);
    setDefList(defList.includes(id2) ? defList.filter((x) => x !== id2) : [...defList, id2]);
  };

  const config = (): FieldConfig | undefined => {
    if (type === 'link') return edit ? { multiple } : { target_table_id: targetTable || undefined, multiple };
    if (type === 'person') return { multiple, assign };
    if (type === 'lookup') return { link_field_id: linkFieldId || undefined, target_field_id: targetFieldId || undefined };
    if (type === 'rollup') {
      return {
        link_field_id: linkFieldId || undefined, fn: fn || undefined,
        target_field_id: fn && fn !== 'count' ? targetFieldId || undefined : undefined,
        condition: condition?.conds.length ? condition : undefined,
        decimals: rollDecimals,
      };
    }
    if (type === 'formula') return { ast: formulaRes?.ast, decimals, show_rial: formulaRes?.kind === 'money' ? showRial : false };
    if (type === 'city') return { province_field_id: effectiveProvince || undefined };
    if (type === 'number') return { decimals };
    if (type === 'percent') return { decimals };
    if (type === 'rating') return { max: ratingMax };
    if (type === 'auto_number') {
      if (edit) {
        const n = Number(normaliseDigits(nextNumber).trim());
        return nextTouched && Number.isInteger(n) && n > 0 ? { next_number: n } : undefined;
      }
      const n = Number(normaliseDigits(startNumber).trim());
      return hasRows && Number.isInteger(n) && n > 0 ? { start_number: n } : undefined;
    }
    if (type === 'money') return { decimals, currency_field_id: currencyId || undefined, show_rial: showRial };
    if (type === 'single_select') return { options, default: defList[0] ?? '' };
    if (type === 'multi_select') return { options, default: defList };
    if (type === 'checkbox') return { default: defCheck };
    return undefined;
  };

  const optionText = (r: ErpReason) => {
    if (r === 'too_many_options') return t('errors.too_many_options');
    if (r === 'bad_option') return t(options.some((o) => !o.name_fa.trim()) ? 'build.optionEmpty' : 'build.optionDuplicate');
    if (type === 'city') return t('errors.required');
    return t(type === 'money' ? 'build.needCurrencyField' : 'errors.bad_value');
  };

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    setAlert(null);
    setMultipleError(null);
    setFormulaError(null);
    setNumErr(null);
    if (type === 'auto_number' && (edit ? nextTouched : hasRows)) {
      const raw = normaliseDigits(edit ? nextNumber : startNumber).trim();
      if (!/^[1-9]\d{0,14}$/.test(raw)) return setNumErr(t('errors.bad_value', { field: t(edit ? 'build.nextNumber' : 'build.startNumber'), max: 0, names: '', count: 0 }));
    }
    const input: FieldInput = {
      ...(field ? { id: field.id } : {}), table_id: ctx.table.id, ...(edit ? {} : { type }),
      name_fa: fa.trim() || null, name_en: en.trim(), config: config(),
    };
    const v = validateFieldForm({ ...input, type }, fields);
    if (v.name_fa || v.name_en || v.config) {
      if (v.config === 'bad_formula' && !v.name_fa && !v.name_en) return;
      setErrs({
        name_fa: v.name_fa && t(`errors.${v.name_fa}`),
        name_en: v.name_en && (v.name_en === 'name_required' ? t('common.nameEnRequired') : t(`errors.${v.name_en}`)),
        config: v.config && optionText(v.config),
      });
      return;
    }
    setErrs({});
    setPending(true);
    const r = await saveField(input);
    // "Primary column" uses the existing switch (first column + row title), after the field is saved.
    const p = r.ok && primary && !wasPrimary && PRIMARY_TYPES.includes(type) ? await setPrimary(ctx.table.id, r.data.id) : null;
    if (r.ok) await ctx.reloadTable();
    setPending(false);
    if (p && !p.ok) return setPrimaryError(erpErrorText(t, p, fields, ctx.locale));
    if (r.ok) {
      if (type === 'province' || type === 'city') refreshPlaces();
      return onClose();
    }
    const text = erpErrorText(t, r, fields, ctx.locale);
    const reason = r.reason;
    if (reason === 'link_single') return setMultipleError(text);
    if (reason === 'person_single' && type === 'person') return setErrs({ config: text });
    if (reason === 'bad_formula' && type === 'formula') return setFormulaError(text);
    // F11: a kind / currency change while other fields read this formula (the formula box has no config error slot)
    if (reason === 'in_use' && type === 'formula') {
      return setFormulaError(t('formulas.err_in_use', { names: (r.names ?? []).join(ctx.locale === 'fa' ? '، ' : ', ') }));
    }
    if (type === 'auto_number' && (reason === 'next_number_low' || reason === 'bad_value')) return setNumErr(text);
    if (type === 'rating' && (reason === 'rating_above_max' || reason === 'bad_value')) return setErrs({ config: text });
    if (reason === 'in_use' || reason === 'rule_default' || reason === 'link_target' || reason === 'province_locked' || reason === 'bad_city') return setErrs({ config: text });
    if (reason === 'name_required') setErrs({ name_en: t('common.nameEnRequired') });
    else if (reason === 'name_taken' || reason === 'too_long') setErrs({ name_en: text });
    else if (reason === 'auto_exists' || reason === 'use_change_type') setErrs({ type: text });
    else if (reason === 'bad_option' || reason === 'too_many_options' || reason === 'bad_currency' || reason === 'bad_value'
      || reason === 'currency_in_use') setErrs({ config: text });
    else setAlert(text);
  }

  const err = (k: 'name_fa' | 'name_en' | 'type' | 'config') => errs[k]
    ? <p id={`${id}-${k}-err`} className="text-sm text-destructive">{errs[k]}</p> : null;
  const describe = (k: 'name_fa' | 'name_en' | 'type') => (errs[k] ? `${id}-${k}-err` : undefined);

  // The first RPC has committed. Resubmitting an Add form here would create a second field.
  if (primaryError) return (
    <>
      <DialogHeader>
        <DialogTitle>{t('build.primaryFailed')}</DialogTitle>
        <DialogDescription role="alert">{primaryError}</DialogDescription>
      </DialogHeader>
      <DialogFooter><Button type="button" onClick={onClose}>{t('common.close')}</Button></DialogFooter>
    </>
  );

  return (
    <form onSubmit={submit} noValidate className="grid gap-4">
      <DialogHeader>
        <span className="text-xs text-muted-foreground">{erpLabel(ctx.table, ctx.locale)}</span>
        <DialogTitle className="flex flex-wrap items-center gap-2">
          {t(edit ? 'build.editField' : 'build.addField')}
          {edit && <span className="rounded-sm bg-neutral-tag px-1.5 py-0.5 text-xs font-medium text-neutral-tag-foreground">{t(`types.${type}`)}</span>}
        </DialogTitle>
        <DialogDescription className="sr-only">{t(edit ? 'build.editField' : 'build.addField')}</DialogDescription>
      </DialogHeader>

      <div className="grid gap-4 sm:grid-cols-2">
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-en`} className={label}>{t('common.nameEn')} <span aria-hidden className="text-destructive">*</span></label>
        <Input id={`${id}-en`} dir="ltr" value={en} onChange={(e) => setEn(e.target.value)} autoFocus required aria-required className="w-full max-md:h-11"
          aria-invalid={errs.name_en ? true : undefined} aria-describedby={describe('name_en')} />
        {err('name_en')}
      </div>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-fa`} className={label}>{t('common.nameFa')}</label>
        <Input id={`${id}-fa`} value={fa} onChange={(e) => setFa(e.target.value)} className="w-full max-md:h-11"
          aria-invalid={errs.name_fa ? true : undefined} aria-describedby={describe('name_fa')} />
        {err('name_fa')}
      </div>
      </div>

      <div className="grid gap-1.5">
        <label htmlFor={`${id}-type`} className={label}>{t('build.fieldType')}</label>
        {edit ? (
          <>
            <p id={`${id}-type`} className="text-sm">{t(`types.${type}`)}</p>
            <p className="text-sm text-muted-foreground">{t('build.typeLocked')}</p>
          </>
        ) : (
          <>
            <TypePicker id={`${id}-type`} value={type} onChange={(x) => { setType(x); setErrs({}); }} disabled={{
              ...(hasAuto ? { auto_number: t('build.autoExistsReason') } : {}),
              ...Object.fromEntries([...automaticTaken].map((x) => [x, t('build.automaticExists')])),
            }} />
            {(type === 'link' || type === 'lookup' || type === 'rollup') && (
              <p className="text-sm text-muted-foreground">{t(`build.${type}Hint`)}</p>
            )}
            {err('type')}
          </>
        )}
      </div>

      {type === 'link' && (
        <LinkConfig id={id} hostId={ctx.table.id} edit={edit} target={targetTable} onTarget={setTargetTable} multiple={multiple}
          onMultiple={setMultiple} error={errs.config} multipleError={multipleError} locale={ctx.locale}
          hostName={erpLabel(ctx.table, ctx.locale)} />
      )}
      {type === 'lookup' && (
        <LookupConfig id={id} links={linkFields} linkId={linkFieldId} onLink={setLinkFieldId} targetId={targetFieldId}
          onTarget={setTargetFieldId} locale={ctx.locale} error={errs.config} />
      )}
      {type === 'rollup' && (
        <RollupConfig id={id} links={linkFields} linkId={linkFieldId} onLink={setLinkFieldId} fn={fn} onFn={setFn}
          targetId={targetFieldId} onTarget={setTargetFieldId} decimals={rollDecimals} onDecimals={setRollDecimals}
          condition={condition} onCondition={setCondition} locale={ctx.locale} currencies={ctx.currencies}
          people={ctx.people} error={errs.config} />
      )}
      {type === 'formula' && (
        <FormulaConfig id={id} ctx={ctx} field={field} text={formulaTextValue}
          onText={(s) => { setFormulaText(s); setFormulaError(null); }}
          decimals={decimals} onDecimals={setDecimals} showRial={showRial} onShowRial={setShowRial}
          onResult={setFormulaRes} serverError={formulaError} />
      )}
      {type === 'percent' && <PercentDecimalsSelect id={`${id}-pdec`} value={decimals} onChange={setDecimals} />}
      {type === 'rating' && <RatingMaxSelect id={`${id}-rmax`} value={ratingMax} onChange={setRatingMax} />}
      {type === 'auto_number' && edit && (
        <NumberBox id={`${id}-next`} label={t('build.nextNumber')} help={t('build.nextNumberHelp')} value={nextNumber}
          onChange={(v) => { setNextNumber(v); setNextTouched(true); nextTouchedRef.current = true; setNumErr(null); }} error={numErr} />
      )}
      {type === 'auto_number' && !edit && hasRows && (
        <NumberBox id={`${id}-start`} label={t('build.startNumber')} help={t('build.startNumberHelp')} value={startNumber}
          onChange={(v) => { setStartNumber(v); setNumErr(null); }} error={numErr} />
      )}
      {auto && edit && <p className="text-sm text-muted-foreground">{t('build.automaticNote')}</p>}
      {(type === 'number' || type === 'money') && <DecimalsSelect id={`${id}-dec`} value={decimals} onChange={setDecimals} />}
      {type === 'money' && (
        <>
          <CurrencyFieldPicker id={`${id}-cur`} tableId={ctx.table.id} fields={fields} value={currencyId} onChange={setCurrencyId}
            error={errs.config} onCreated={(f) => setExtra((x) => [...x, f])} />
          <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
            <input type="checkbox" className="size-4 accent-primary" checked={showRial} onChange={(e) => setShowRial(e.target.checked)} />
            {t('build.showRial')}
          </label>
        </>
      )}
      {type === 'city' && (
        <ProvinceFieldPicker id={`${id}-prov`} tableId={ctx.table.id} fields={fields} value={effectiveProvince} onChange={setProvinceFieldId}
          error={errs.config} onCreated={(f) => { setExtra((x) => [...x, f]); refreshPlaces(); }} />
      )}
      {isList(type) && (
        <div className="grid gap-1.5">
          <span className={label}>{t('build.options')}</span>
          <OptionsEditor value={options} onChange={changeOptions} savedIds={savedIds} error={errs.config} errorId={`${id}-config-err`} />
        </div>
      )}
      {isList(type) && (
        <fieldset className="grid gap-1.5">
          <legend className={label}>{t('build.defaultValue')}</legend>
          {type === 'single_select' ? (
            <select aria-label={t('build.defaultValue')} aria-describedby={`${id}-def-hint`} value={defList[0] ?? ''}
              onChange={(e) => pickDefault(e.target.value)} className={`${nativeSelectClass} ${FIELD_W.name} max-md:h-11`}>
              <option value="">{t('build.noDefault')}</option>
              {activeOptions.map((o) => <option key={o.id} value={o.id}>{optName(o)}</option>)}
            </select>
          ) : (
            <div className="grid gap-1" aria-describedby={`${id}-def-hint`}>
              {activeOptions.length === 0 && <p className="text-sm text-muted-foreground">{t('build.noDefault')}</p>}
              {activeOptions.map((o) => (
                <label key={o.id} className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
                  <input type="checkbox" className="size-4 accent-primary" checked={defList.includes(o.id)} onChange={() => pickDefault(o.id)} />
                  {optName(o)}
                </label>
              ))}
            </div>
          )}
          <p id={`${id}-def-hint`} className="max-w-prose text-sm text-muted-foreground">{t('build.defaultHint')}</p>
          {defDropped && <p role="status" className="text-sm text-muted-foreground">{t('build.defaultDropped')}</p>}
        </fieldset>
      )}
      {type === 'checkbox' && (
        <div className="grid gap-1.5">
          <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
            <input type="checkbox" className="size-4 accent-primary" checked={defCheck} aria-describedby={`${id}-def-hint`}
              onChange={(e) => setDefCheck(e.target.checked)} />
            {t('build.tickedByDefault')}
          </label>
          <p id={`${id}-def-hint`} className="max-w-prose text-sm text-muted-foreground">{t('build.defaultHint')}</p>
        </div>
      )}
      {type === 'person' && (
        <div className="grid gap-1.5">
          <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
            <input type="checkbox" className="size-4 accent-primary" checked={multiple} onChange={(e) => setMultiple(e.target.checked)} />
            {t('build.personMultiple')}
          </label>
          <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
            <input type="checkbox" className="size-4 accent-primary" checked={assign}
              aria-describedby={`${id}-assign-hint`} onChange={(e) => setAssign(e.target.checked)} />
            {t('build.personAssign')}
          </label>
          <p id={`${id}-assign-hint`} className="max-w-prose text-sm text-muted-foreground">{t('build.personAssignHint')}</p>
        </div>
      )}
      {type !== 'money' && type !== 'city' && type !== 'auto_number' && !isList(type) && type !== 'link' && type !== 'lookup' && type !== 'rollup' && type !== 'formula' && errs.config && err('config')}

      <div className="grid gap-1.5">
        <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
          <input type="checkbox" className="size-4 accent-primary" checked={primary}
            disabled={wasPrimary || !PRIMARY_TYPES.includes(type)} aria-describedby={`${id}-primary-hint`}
            onChange={(e) => setPrimaryBox(e.target.checked)} />
          {t('build.primaryColumn')}
        </label>
        <p id={`${id}-primary-hint`} className="max-w-prose text-sm text-muted-foreground">
          {wasPrimary ? t('build.primaryColumnIs') : PRIMARY_TYPES.includes(type) ? t('build.primaryColumnHint') : t('build.primaryColumnType')}
        </p>
      </div>

      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="submit" pending={pending} disabled={type === 'formula' && !formulaRes}>{t('common.save')}</Button>
      </DialogFooter>
    </form>
  );
}
