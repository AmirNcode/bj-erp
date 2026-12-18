'use client';

import { useId, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { canKeep, compatibleSources, isWritableTarget, setFillLine } from '@/lib/erp/automationForm';
import { erpLabel } from '@/lib/erp/format';
import type { AutoFill, AutoSource, CellValue, ErpField, Person } from '@/lib/erp/types';
import { nativeSelectClass } from '@/lib/native-select';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { FieldInput } from '../forms/FormFields';

type Kind = AutoSource['t'];
type Props = {
  /** The table the rule fires on: where "a field of this row" is read from. */
  source: ErpField[];
  /** The table the rule writes into (this table for a fill rule). */
  target: ErpField[];
  isCreate: boolean;
  /** The link field of a create or update rule: written by the server, never offered. */
  linkFieldId?: string;
  fills: AutoFill[];
  onChange: (fills: AutoFill[]) => void;
  /** Error text by target field id (instant checks and server answers). */
  errors: Record<string, string>;
  locale: 'fa' | 'en';
  /** Names of the people already in fixed values. */
  knownPeople?: Record<string, Person>;
};

const label = 'text-sm font-medium';
const select = `${nativeSelectClass} ${FIELD_W.name} max-md:h-11`;

/** The source kinds that can fill `f`; each is offered only when it can work. */
export function sourceKinds(f: ErpField, source: ErpField[], isCreate: boolean): Kind[] {
  const out: Kind[] = [];
  if (compatibleSources(f, source).length > 0) out.push('field');
  if (f.type !== 'link') out.push('fixed');
  if (f.type === 'person') out.push('actor');
  if (f.type === 'date') out.push('today');
  if (isCreate && f.type === 'text') out.push('name');
  return out;
}

const freshSource = (f: ErpField, kind: Kind, source: ErpField[]): AutoSource => {
  if (kind === 'field') return { t: 'field', field_id: compatibleSources(f, source)[0]?.id ?? '' };
  if (kind === 'fixed') return { t: 'fixed', value: f.type === 'checkbox' ? false : (null as unknown as CellValue) };
  return { t: kind } as AutoSource;
};

/** One line per target field: where its value comes from (§5.2). */
export function FillRows({ source, target, isCreate, linkFieldId, fills, onChange, errors, locale, knownPeople }: Props) {
  const t = useTranslations('erp');
  const id = useId();
  const [people, setPeople] = useState<Record<string, Person>>(knownPeople ?? {});
  const targetOf = (fid: string) => target.find((f) => f.id === fid);
  const taken = new Set(fills.map((f) => f.field_id));
  const addable = target.filter((f) => isWritableTarget(f) && f.id !== linkFieldId && !taken.has(f.id)
    && sourceKinds(f, source, isCreate).length > 0);

  const setFill = (i: number, next: AutoFill) => onChange(setFillLine(fills, i, next, target));
  const add = (fid: string) => {
    const f = targetOf(fid);
    if (!f) return;
    const k = sourceKinds(f, source, isCreate)[0];
    onChange([...fills, { field_id: fid, from: k ? [freshSource(f, k, source)] : [] }]);
  };

  return (
    <div className="grid gap-3">
      {fills.map((fill, i) => {
        const f = targetOf(fill.field_id);
        if (!f) return null;
        const kinds = sourceKinds(f, source, isCreate);
        const many = f.type === 'person' && !!f.config?.multiple;
        const err = errors[fill.field_id];
        const lineId = `${id}-${i}`;
        const fieldName = erpLabel(f, locale);
        const provinceFill = f.type === 'city' && f.config?.province_field_id
          ? fills.find((x) => x.field_id === f.config?.province_field_id)?.from[0] : undefined;
        const province = provinceFill?.t === 'fixed' && typeof provinceFill.value === 'string' ? provinceFill.value : null;
        return (
          <fieldset key={fill.field_id} className="grid gap-2 border-b border-border pb-3" aria-describedby={err ? `${lineId}-err` : undefined}>
            <legend className="sr-only">{t('auto.fillWith', { field: fieldName })}</legend>
            <div className="flex items-center justify-between gap-2">
              <span className={label}>{t('auto.fillWith', { field: fieldName })}</span>
              <Button type="button" variant="ghost" size="icon" className="max-md:size-11"
                aria-label={t('auto.removeFill', { field: fieldName })}
                onClick={() => onChange(fills.filter((_, j) => j !== i))}>
                <X aria-hidden="true" />
              </Button>
            </div>
            {kinds.length === 0 && <p className="text-sm text-muted-foreground">{t('auto.noSource', { field: fieldName })}</p>}
            {fill.from.map((s, k) => {
              const srcId = `${lineId}-${k}`;
              return (
                <div key={k} className="flex flex-wrap items-start gap-2">
                  <select aria-label={t('auto.fillWith', { field: fieldName })} id={srcId} value={s.t}
                    onChange={(e) => setFill(i, { ...fill, from: fill.from.map((x, j) => (j === k ? freshSource(f, e.target.value as Kind, source) : x)) })}
                    className={select}>
                    {kinds.includes(s.t) ? null : <option value={s.t}>—</option>}
                    {kinds.map((kind) => (
                      <option key={kind} value={kind}>
                        {t(kind === 'field' ? 'auto.srcField' : kind === 'fixed' ? 'auto.srcFixed' : kind === 'actor' ? 'auto.srcActor'
                          : kind === 'today' ? 'auto.srcToday' : 'auto.srcName')}
                      </option>
                    ))}
                  </select>
                  {s.t === 'field' && (
                    <select aria-label={t('auto.srcField')} value={s.field_id}
                      onChange={(e) => setFill(i, { ...fill, from: fill.from.map((x, j) => (j === k ? { t: 'field', field_id: e.target.value } : x)) })}
                      className={select}>
                      <option value="">{t('auto.pickField')}</option>
                      {compatibleSources(f, source).map((c) => <option key={c.id} value={c.id}>{erpLabel(c, locale)}</option>)}
                    </select>
                  )}
                  {s.t === 'fixed' && (
                    <div className={FIELD_W.name}>
                      <FieldInput
                        field={f} value={s.value ?? null} row={null} values={{}} id={`${srcId}-fixed`} label={fieldName}
                        invalid={!!err} describedBy={err ? `${lineId}-err` : undefined} locale={locale}
                        people={people} onPeople={(p) => setPeople((x) => ({ ...x, ...p }))} cityProvince={province}
                        onChange={(v) => setFill(i, { ...fill, from: fill.from.map((x, j) => (j === k ? { t: 'fixed', value: v as CellValue } : x)) })}
                      />
                    </div>
                  )}
                  {many && fill.from.length > 1 && (
                    <Button type="button" variant="ghost" size="icon" className="max-md:size-11" aria-label={t('auto.removeSource')}
                      onClick={() => setFill(i, { ...fill, from: fill.from.filter((_, j) => j !== k) })}>
                      <X aria-hidden="true" />
                    </Button>
                  )}
                </div>
              );
            })}
            {many && kinds.length > 0 && (
              <Button type="button" variant="outline" className="max-md:h-11 max-md:w-full md:w-fit"
                onClick={() => setFill(i, { ...fill, from: [...fill.from, freshSource(f, kinds.find((x) => x !== 'fixed') ?? kinds[0], source)] })}>
                <Plus aria-hidden="true" />
                {t('auto.addSource')}
              </Button>
            )}
            {isCreate && canKeep(fill) && (
              <div className="grid gap-0.5">
                <label className="flex min-h-9 w-fit items-center gap-2 text-sm max-md:min-h-11">
                  <input type="checkbox" className="size-4 accent-primary" checked={!!fill.keep} aria-describedby={`${lineId}-keep`}
                    aria-label={t('auto.keepFor', { field: fieldName })} onChange={(e) => setFill(i, { ...fill, keep: e.target.checked })} />
                  {t('auto.keep')}
                </label>
                {fill.keep && <p id={`${lineId}-keep`} className="max-w-prose text-sm text-muted-foreground">{t('auto.keepHint')}</p>}
              </div>
            )}
            {err && <p id={`${lineId}-err`} role="alert" className="text-sm text-destructive">{err}</p>}
          </fieldset>
        );
      })}
      {addable.length > 0 && (
        <select aria-label={t('auto.addFill')} value="" onChange={(e) => { if (e.target.value) add(e.target.value); }} className={select}>
          <option value="">{t('auto.addFill')}</option>
          {addable.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
        </select>
      )}
    </div>
  );
}
