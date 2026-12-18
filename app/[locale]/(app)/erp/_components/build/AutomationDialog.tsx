'use client';

import { useEffect, useId, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { erpTable, saveAutomation } from '@/lib/actions/erp';
import { emptyAutomation, firstTriggerValues, isMoment, isWatchable, MOMENTS, validateAutomation } from '@/lib/erp/automationForm';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel } from '@/lib/erp/format';
import type { AutoFill, AutoMoment, Automation, AutomationInput, ErpField, ErpReason } from '@/lib/erp/types';
import { nativeSelectClass } from '@/lib/native-select';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { useErpBoot } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';
import type { TableCtx } from '../grid/types';
import { FillRows } from './FillRows';

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx; rule?: Automation; onSaved: () => void };

const label = 'text-sm font-medium';
const select = `${nativeSelectClass} ${FIELD_W.name} max-md:h-11`;

/** New or edit one rule of the table's Automations (FR-105 §5.1, §5.2). Hidden controls under View as: the caller only opens it for builders. */
export function AutomationDialog({ open, onOpenChange, ...rest }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-3xl">
        <RuleForm onClose={() => onOpenChange(false)} {...rest} />
      </ModalContent>
    </Dialog>
  );
}

function RuleForm({ ctx, rule, onSaved, onClose }: Omit<Props, 'open' | 'onOpenChange'> & { onClose: () => void }) {
  const t = useTranslations('erp');
  const boot = useErpBoot();
  const id = useId();
  const locale = ctx.locale;
  const [a, setA] = useState<AutomationInput>(() => (rule
    ? { id: rule.id, table_id: rule.table_id, kind: rule.kind, name_fa: rule.name_fa, name_en: rule.name_en, trigger: rule.trigger, action: rule.action, ask: rule.ask }
    : emptyAutomation(ctx.table.id, 'create')));
  const [targetFields, setTargetFields] = useState<ErpField[] | null>(null);
  const [loadFailed, setLoadFailed] = useState(false);
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);
  const [shown, setShown] = useState(false);
  const [serverErr, setServerErr] = useState<{ key: string; text: string } | null>(null);

  const isCreate = a.kind === 'create';
  const toTarget = a.kind !== 'fill';
  const source = ctx.table.fields;
  const targetId = toTarget ? a.action.target_table_id ?? '' : '';

  useEffect(() => {
    if (!targetId) return;
    let live = true;
    void erpTable(targetId).then((r) => {
      if (!live) return;
      if (r.ok) { setTargetFields(r.data.fields); setLoadFailed(false); } else setLoadFailed(true);
    });
    return () => { live = false; };
  }, [targetId]);

  const loaded = toTarget ? (targetId ? targetFields : null) : source;
  const set = (patch: Partial<AutomationInput>) => { setA((x) => ({ ...x, ...patch })); setServerErr(null); };
  const setAction = (patch: Partial<AutomationInput['action']>) => set({ action: { ...a.action, ...patch } });

  const triggerFields = source.filter(isWatchable);
  const trigger = source.find((f) => f.id === a.trigger.field_id);
  const namesFields = source.filter((f) => f.active && f.type === 'names');
  const optName = (o: { name_fa: string; name_en: string | null }) => (locale === 'en' ? o.name_en || o.name_fa : o.name_fa);
  const tables = boot.tables.filter((x) => !x.retired && x.id !== ctx.table.id);

  // Links on the target that point back here and have a reverse field on this table.
  const links = (targetFields ?? []).filter((f) => f.active && f.type === 'link' && f.config?.target_table_id === ctx.table.id
    && source.some((s) => s.id === f.config?.reverse_field_id && s.active));
  // The one possible link is taken without the owner choosing it.
  const linkId = a.action.link_field_id ?? (toTarget && links.length === 1 ? links[0].id : undefined);
  const full: AutomationInput = toTarget && linkId && !a.action.link_field_id ? { ...a, action: { ...a.action, link_field_id: linkId } } : a;

  const checks = validateAutomation(full, source, toTarget ? targetFields : null);
  const fieldsForText = [...source, ...(targetFields ?? [])];
  const text = (reason: ErpReason, fieldId?: string) =>
    erpErrorText(t, { code: 'invalid', reason, ...(fieldId ? { field_id: fieldId } : {}) }, fieldsForText, locale);
  const errs: Record<string, string> = {};
  if (shown) {
    for (const [k, r] of Object.entries(checks)) {
      if (!r) continue;
      errs[k] = k.startsWith('fill.') ? text(r, k.slice(5)) : k === 'trigger' ? text(r, a.trigger.field_id) : k === 'name_en' && r === 'name_required' ? t('common.nameEnRequired') : text(r);
    }
  }
  if (serverErr) errs[serverErr.key] = serverErr.text;
  const fillErrors: Record<string, string> = {};
  for (const [k, v] of Object.entries(errs)) if (k.startsWith('fill.')) fillErrors[k.slice(5)] = v;

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    setShown(true);
    setAlert(null);
    if (Object.values(checks).some(Boolean)) return;
    setPending(true);
    const r = await saveAutomation(full);
    setPending(false);
    if (r.ok) { onSaved(); onClose(); return; }
    const msg = erpErrorText(t, r, fieldsForText, locale);
    if (r.reason === 'rule_fill' || r.reason === 'rule_money' || r.reason === 'rule_keep') {
      const fid = r.field_id ?? r.cause?.field_id;
      if (fid && (a.action.fills.some((f) => f.field_id === fid))) return setServerErr({ key: `fill.${fid}`, text: msg });
    }
    if (r.reason === 'rule_trigger' || r.reason === 'rule_default') return setServerErr({ key: 'trigger', text: msg });
    if (r.reason === 'rule_link' || r.reason === 'rule_link_single') return setServerErr({ key: 'link', text: msg });
    if (r.reason === 'rule_chain') {
      const names = (r.names ?? []).join(locale === 'fa' ? '، ' : ', ');
      return setAlert(t('errors.rule_chain', { names }));
    }
    if (r.reason === 'name_taken' || r.reason === 'too_long' || r.reason === 'name_required') return setServerErr({ key: 'name_en', text: msg });
    setAlert(msg);
  }

  const err = (k: string) => (errs[k] ? <p id={`${id}-${k}-err`} role="alert" className="text-sm text-destructive">{errs[k]}</p> : null);
  const toggleValue = (v: string) => {
    const cur = Array.isArray(a.trigger.values) ? a.trigger.values : [];
    set({ trigger: { ...a.trigger, values: cur.includes(v) ? cur.filter((x) => x !== v) : [...cur, v] } });
  };
  const fills = a.action.fills;

  return (
    <form onSubmit={submit} noValidate className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{rule ? t('auto.edit') : t('auto.new')}</DialogTitle>
        <DialogDescription className="sr-only">{t('auto.title', { name: erpLabel(ctx.table, locale) })}</DialogDescription>
      </DialogHeader>

      <div className="grid gap-4 sm:grid-cols-2">
        <div className="grid gap-1.5">
          <label htmlFor={`${id}-fa`} className={label}>{t('common.nameFa')}</label>
          <Input id={`${id}-fa`} value={a.name_fa ?? ''} onChange={(e) => set({ name_fa: e.target.value || null })} className="max-md:h-11" />
        </div>
        <div className="grid gap-1.5">
          <label htmlFor={`${id}-en`} className={label}>{t('common.nameEn')}</label>
          <Input id={`${id}-en`} dir="ltr" value={a.name_en} placeholder={t('auto.nameExample')} onChange={(e) => set({ name_en: e.target.value })}
            aria-invalid={errs.name_en ? true : undefined} aria-describedby={errs.name_en ? `${id}-name_en-err` : undefined} className="max-md:h-11" />
          {err('name_en')}
        </div>
      </div>

      <fieldset className="grid gap-2">
        <legend className={label}>{t('auto.when')}</legend>
        {triggerFields.length === 0 ? (
          <p className="text-sm text-muted-foreground">{t('auto.needTrigger')}</p>
        ) : (
          <>
            <select aria-label={t('auto.triggerField')} value={a.trigger.field_id} className={select}
              onChange={(e) => {
                const f = source.find((x) => x.id === e.target.value);
                set({ trigger: { field_id: e.target.value, values: firstTriggerValues(f) } });
              }}>
              <option value="">{t('auto.pickField')}</option>
              {triggerFields.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
            </select>
            {trigger && trigger.type !== 'checkbox' && (
              <select aria-label={t('auto.triggerWhen')} value={isMoment(a.trigger.values) ? a.trigger.values : 'values'} className={select}
                onChange={(e) => set({ trigger: { ...a.trigger, values: e.target.value === 'values' ? [] : e.target.value as AutoMoment } })}>
                {trigger.type === 'single_select' && <option value="values">{t('auto.on_values')}</option>}
                {MOMENTS.map((m) => <option key={m} value={m}>{t(`auto.on_${m}`)}</option>)}
              </select>
            )}
            {trigger?.type === 'link' && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.linkHint')}</p>}
            {isCreate && a.trigger.values === 'changed' && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.onceHint')}</p>}
            {trigger?.type === 'single_select' && !isMoment(a.trigger.values) && (
              <div role="group" aria-label={t('auto.triggerValues')} className="grid gap-1">
                <span className="text-sm text-muted-foreground">{t('auto.triggerValues')}</span>
                {(trigger.config?.options ?? []).filter((o) => o.active).map((o) => (
                  <label key={o.id} className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
                    <input type="checkbox" className="size-4 accent-primary"
                      checked={Array.isArray(a.trigger.values) && a.trigger.values.includes(o.id)} onChange={() => toggleValue(o.id)} />
                    {optName(o)}
                  </label>
                ))}
              </div>
            )}
            {trigger?.type === 'checkbox' && (
              <select aria-label={t('auto.triggerValues')} value={a.trigger.values === false ? 'no' : 'yes'} className={select}
                onChange={(e) => set({ trigger: { ...a.trigger, values: e.target.value === 'yes' } })}>
                <option value="yes">{t('common.yes')}</option>
                <option value="no">{t('common.no')}</option>
              </select>
            )}
          </>
        )}
        {err('trigger')}
      </fieldset>

      <fieldset className="grid gap-2">
        <legend className={label}>{t('auto.do')}</legend>
        {(['create', 'update', 'fill'] as const).map((k) => (
          <label key={k} className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
            <input type="radio" name={`${id}-kind`} className="size-4 accent-primary" checked={a.kind === k}
              disabled={!!rule}
              onChange={() => { setTargetFields(null); set({ kind: k, ask: true, action: emptyAutomation(ctx.table.id, k).action }); }} />
            {t(k === 'create' ? 'auto.kindCreate' : k === 'update' ? 'auto.kindUpdate' : 'auto.kindFill')}
          </label>
        ))}
      </fieldset>

      {toTarget && (
        <div className="grid gap-4">
          <div className="grid gap-1.5">
            <label htmlFor={`${id}-target`} className={label}>{t(isCreate ? 'auto.targetTable' : 'auto.updateTable')}</label>
            <select id={`${id}-target`} value={targetId} className={select}
              onChange={(e) => { setTargetFields(null); set({ action: { ...(isCreate ? { names_field_id: a.action.names_field_id } : {}), ...(a.action.finished ? { finished: true } : {}), target_table_id: e.target.value || undefined, fills: [] } }); }}>
              <option value="">{t('auto.pickTable')}</option>
              {tables.map((x) => <option key={x.id} value={x.id}>{erpLabel(x, locale)}</option>)}
            </select>
            {err('target')}
            {loadFailed && <p role="alert" className="text-sm text-destructive">{t('errors.unknown')}</p>}
          </div>

          {targetId && targetFields && (
            <div className="grid gap-1.5">
              <label htmlFor={`${id}-link`} className={label}>{t('auto.linkField')}</label>
              {links.length === 0 ? (
                <p id={`${id}-link-need`} className="text-sm text-muted-foreground">
                  {t('auto.needLink', { table: erpLabel(boot.tables.find((x) => x.id === targetId) ?? { name_fa: null, name_en: '' }, locale) })}
                </p>
              ) : (
                <select id={`${id}-link`} value={linkId ?? ''} className={select}
                  onChange={(e) => setAction({ link_field_id: e.target.value || undefined, fills: fills.filter((f) => f.field_id !== e.target.value) })}>
                  <option value="">{t('auto.pickField')}</option>
                  {links.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
                </select>
              )}
              {err('link')}
            </div>
          )}

          {isCreate && namesFields.length > 0 && (
            <div className="grid gap-1.5">
              <label htmlFor={`${id}-names`} className={label}>{t('auto.namesField')}</label>
              <select id={`${id}-names`} value={a.action.names_field_id ?? ''} aria-describedby={`${id}-names-hint`} className={select}
                onChange={(e) => setAction({ names_field_id: e.target.value || null })}>
                <option value="">{t('auto.namesNone')}</option>
                {namesFields.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
              </select>
              <p id={`${id}-names-hint`} className="max-w-prose text-sm text-muted-foreground">{t('auto.namesHint')}</p>
              {err('names')}
            </div>
          )}

          {!isCreate && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.updateHint')}</p>}
          {!isCreate && <div className="grid gap-1.5">
            <label className="flex min-h-9 items-center gap-2 text-sm font-medium max-md:min-h-11">
              <input type="checkbox" className="size-4 accent-primary" checked={!!a.action.finished} aria-describedby={`${id}-fin-hint`}
                onChange={(e) => setAction({ finished: e.target.checked })} />
              {t('auto.finished')}
            </label>
            <p id={`${id}-fin-hint`} className="max-w-prose text-sm text-muted-foreground">{t('auto.finishedHint')}</p>
          </div>}
          {isCreate && <div className="grid gap-1.5">
            <label className="flex min-h-9 items-center gap-2 text-sm font-medium max-md:min-h-11">
              <input type="checkbox" className="size-4 accent-primary" checked={a.ask ?? true} aria-describedby={`${id}-ask-hint`}
                onChange={(e) => set({ ask: e.target.checked })} />
              {t('auto.ask')}
            </label>
            <p id={`${id}-ask-hint`} className="max-w-prose text-sm text-muted-foreground">{t((a.ask ?? true) ? 'auto.askHint' : 'auto.askOffHint')}</p>
          </div>}
        </div>
      )}

      {loaded && (!toTarget || linkId) && (
        <div className="grid gap-2">
          <span className={label}>{t('auto.fills')}</span>
          {isCreate && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.fillsHint')}</p>}
          {!isCreate && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.fillsRepeat')}</p>}
          <FillRows source={source} target={loaded} isCreate={isCreate} linkFieldId={linkId} fills={fills}
            onChange={(next: AutoFill[]) => setAction({ fills: next })} errors={fillErrors} locale={locale} knownPeople={rule?.people} />
          {err('fills')}
        </div>
      )}

      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="submit" pending={pending}>{t('common.save')}</Button>
      </DialogFooter>
    </form>
  );
}
