'use client';

import { useId, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { saveTableWork } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import type { TableWork } from '@/lib/erp/types';
import { MAX_REMINDERS, NUMBER_TYPES, validateWork } from '@/lib/erp/work';
import { nativeSelectClass } from '@/lib/native-select';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import type { TableCtx } from '../grid/types';
import { SidePanel } from '../ui/SidePanel';

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx };

const select = `${nativeSelectClass} ${FIELD_W.name} max-md:h-11`;
const DEFAULT_DAYS = 3;

/** Table menu › Assigned work, as a side panel (ERP-UI §8): when a row counts as finished, up to three date reminders and the number shown first (FR-105 §6). */
export function TableWorkDialog({ open, onOpenChange, ctx }: Props) {
  return <WorkForm open={open} ctx={ctx} onClose={() => onOpenChange(false)} />;
}

function WorkForm({ open, ctx, onClose }: { open: boolean; ctx: TableCtx; onClose: () => void }) {
  const t = useTranslations('erp');
  const id = useId();
  const locale = ctx.locale;
  const fields = ctx.table.fields;
  const saved = ctx.table.work ?? null;
  const [finishedField, setFinishedField] = useState(saved?.finished?.field_id ?? '');
  const [options, setOptions] = useState<string[]>(saved?.finished?.options ?? []);
  const [reminders, setReminders] = useState<{ field_id: string; days: string }[]>(
    (saved?.reminders ?? []).map((r) => ({ field_id: r.field_id, days: String(r.days) })));
  const [number, setNumber] = useState(saved?.number ?? '');
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);

  const lists = fields.filter((f) => f.active && f.type === 'single_select');
  const numbers = fields.filter((f) => f.active && NUMBER_TYPES.includes(f.type));
  const dates = fields.filter((f) => f.active && f.type === 'date');
  const finished = lists.find((f) => f.id === finishedField);
  const optName = (o: { name_fa: string; name_en: string | null }) => (locale === 'en' ? o.name_en || o.name_fa : o.name_fa);
  const digits = (s: string) => s.replace(/[۰-۹]/g, (d) => String('۰۱۲۳۴۵۶۷۸۹'.indexOf(d)));

  const build = (): TableWork => ({
    finished: finishedField ? { field_id: finishedField, options } : null,
    number: number || null,
    reminders: reminders.map((r) => ({ field_id: r.field_id, days: /^\d+$/.test(digits(r.days.trim())) ? Number(digits(r.days.trim())) : -1 })),
  });

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    setAlert(null);
    const work = build();
    const bad = validateWork(work, fields);
    if (bad) return setAlert(t('errors.bad_work'));
    setPending(true);
    const r = await saveTableWork(ctx.table.id, work);
    if (r.ok) await ctx.reloadTable();
    setPending(false);
    if (r.ok) return onClose();
    setAlert(erpErrorText(t, r, fields, locale));
  }

  const h = 'text-sm font-semibold text-primary';
  return (
    <SidePanel
      open={open}
      onOpenChange={(o) => { if (!o) onClose(); }}
      context={`${erpLabel(ctx.table, locale)} · ${t('work.tag')}`}
      title={t('work.settingsTitle', { name: erpLabel(ctx.table, locale) })}
      description={t('work.settingsNote')}
      footer={(
        <>
          <Button type="button" variant="outline" className="max-md:h-11 max-md:flex-1" onClick={onClose}>{t('common.cancel')}</Button>
          <Button type="submit" form={`${id}-form`} pending={pending} className="max-md:h-11 max-md:flex-1">{t('common.save')}</Button>
        </>
      )}
    >
      <form id={`${id}-form`} onSubmit={submit} noValidate className="grid gap-6">
        <p className="max-w-prose text-sm text-muted-foreground">{t('work.settingsNote')}</p>

        <section className="grid gap-2">
          <label htmlFor={`${id}-fin`} className={h}>{t('work.finishedField')}</label>
          <select id={`${id}-fin`} value={finishedField} aria-describedby={`${id}-fin-hint`} className={select}
            onChange={(e) => { setFinishedField(e.target.value); setOptions([]); }}>
            <option value="">{t('work.finishedNone')}</option>
            {lists.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
          </select>
          <p id={`${id}-fin-hint`} className="max-w-prose text-xs text-muted-foreground">{t('work.finishedHint')}</p>
          {finished && (
            <div role="group" aria-label={t('work.finishedOptions')} className="grid gap-1.5">
              <span className="text-xs text-muted-foreground">{t('work.finishedOptions')}</span>
              <div className="flex flex-wrap gap-2">
                {(finished.config?.options ?? []).filter((o) => o.active).map((o) => {
                  const on = options.includes(o.id);
                  return (
                    <label key={o.id} className={`inline-flex min-h-8 cursor-pointer items-center gap-2 rounded-sm border px-2.5 text-sm max-md:min-h-11 ${on ? 'border-primary bg-secondary text-primary' : 'border-input'}`}>
                      <input type="checkbox" className="size-4 accent-primary" checked={on}
                        onChange={() => setOptions((cur) => (cur.includes(o.id) ? cur.filter((x) => x !== o.id) : [...cur, o.id]))} />
                      {optName(o)}
                    </label>
                  );
                })}
              </div>
            </div>
          )}
        </section>

        <fieldset className="grid gap-2">
          <legend className={`${h} mb-2 flex w-full items-center gap-2`}>
            {t('work.reminders')}
            <span className="text-xs font-normal text-muted-foreground">{formatNumber(reminders.length, 0, locale)} / {formatNumber(MAX_REMINDERS, 0, locale)}</span>
          </legend>
          <p className="max-w-prose text-xs text-muted-foreground">{t('work.remindersHint')}</p>
          {dates.length === 0 && <p className="text-sm text-muted-foreground">{t('work.noDateField')}</p>}
          {reminders.map((r, i) => (
            <div key={i} className="flex flex-wrap items-end gap-2 rounded-md border border-border bg-band p-2.5">
              <div className="grid min-w-0 flex-1 gap-1">
                <label htmlFor={`${id}-rf${i}`} className="text-xs text-muted-foreground">{t('work.reminderField')}</label>
                <select id={`${id}-rf${i}`} value={r.field_id} className={`${nativeSelectClass} w-full bg-background max-md:h-11`}
                  onChange={(e) => setReminders((cur) => cur.map((x, j) => (j === i ? { ...x, field_id: e.target.value } : x)))}>
                  <option value="">{t('auto.pickField')}</option>
                  {dates.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
                </select>
              </div>
              <div className="grid gap-1">
                <label htmlFor={`${id}-rd${i}`} className="text-xs text-muted-foreground">{t('work.reminderDays')}</label>
                <Input id={`${id}-rd${i}`} dir="ltr" inputMode="numeric" value={r.days}
                  onChange={(e) => setReminders((cur) => cur.map((x, j) => (j === i ? { ...x, days: e.target.value } : x)))}
                  className={`${FIELD_W.number} bg-background max-md:h-11`} />
              </div>
              <Button type="button" variant="ghost" size="icon" className="max-md:size-11"
                aria-label={t('work.removeReminder', { n: formatNumber(i + 1, 0, locale) })}
                onClick={() => setReminders((cur) => cur.filter((_, j) => j !== i))}>
                <X aria-hidden="true" />
              </Button>
            </div>
          ))}
          <p className="text-xs text-muted-foreground">{t('work.remindersMax')}</p>
          {reminders.length < MAX_REMINDERS && dates.length > 0 && (
            <Button type="button" variant="outline" size="sm" className="max-md:h-11 max-md:w-full md:w-fit"
              onClick={() => setReminders((cur) => [...cur, { field_id: dates.find((d) => !cur.some((c) => c.field_id === d.id))?.id ?? '', days: String(DEFAULT_DAYS) }])}>
              <Plus aria-hidden="true" />
              {t('work.addReminder')}
            </Button>
          )}
        </fieldset>

        <section className="grid gap-2">
          <label htmlFor={`${id}-no`} className={h}>{t('work.numberField')}</label>
          <select id={`${id}-no`} value={number} aria-describedby={`${id}-no-hint`} className={select} onChange={(e) => setNumber(e.target.value)}>
            <option value="">{t('work.numberAuto')}</option>
            {numbers.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
          </select>
          <p id={`${id}-no-hint`} className="max-w-prose text-xs text-muted-foreground">{t('work.numberHint')}</p>
        </section>

        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      </form>
    </SidePanel>
  );
}
