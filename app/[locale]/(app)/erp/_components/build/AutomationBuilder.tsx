'use client';

import { useEffect, useId, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { ChevronLeft } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { LinkPending } from '@/components/LinkPending';
import { automationRuns, erpTable, saveAutomation } from '@/lib/actions/erp';
import { emptyAutomation, firstTriggerValues, isMoment, isWatchable, MOMENTS, validateAutomation } from '@/lib/erp/automationForm';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatJalali } from '@/lib/erp/format';
import type { AutoFill, AutoMoment, Automation, AutomationInput, AutomationRun, ErpField, ErpReason, ErpTable } from '@/lib/erp/types';
import { nativeSelectClass } from '@/lib/native-select';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { useErpBoot } from '../ErpBootContext';
import { useViewAs } from '../../../_components/ViewAsContext';
import { ChoiceButtons } from '../ui/ChoiceButtons';
import { Seg } from '../ui/Seg';
import { Tag } from '../ui/Tag';
import { FillRows } from './FillRows';
import { ruleDoes, ruleWhen } from './automationText';

type Props = { table: ErpTable; rule?: Automation };

const label = 'text-sm font-medium';
const select = `${nativeSelectClass} ${FIELD_W.name} max-md:h-11`;
const h2 = 'text-base font-semibold';

/**
 * An automation's own page under the module's Automations tab (docs/ERP-UI.md §7; FR-105 §5.1, §5.2): settings on the start side,
 * "In plain words" and Last runs on the end side. Builders only: the route refuses anyone else.
 */
export function AutomationBuilder(props: Props) {
  return <RuleForm key={props.rule?.id ?? 'new'} {...props} />;
}

function RuleForm({ table, rule }: Props) {
  const t = useTranslations('erp');
  const tu = useTranslations('erp.autoUi');
  const rawLocale = useLocale();
  const router = useRouter();
  const viewAs = useViewAs();
  const boot = useErpBoot();
  const id = useId();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const ctx = { table };
  const initial = (): AutomationInput => (rule
    ? { id: rule.id, table_id: rule.table_id, kind: rule.kind, name_fa: rule.name_fa, name_en: rule.name_en, trigger: rule.trigger, action: rule.action, ask: rule.ask }
    : emptyAutomation(table.id, 'create'));
  const [a, setA] = useState<AutomationInput>(initial);
  const [base, setBase] = useState(() => JSON.stringify(initial()));
  const [runs, setRuns] = useState<AutomationRun[] | null>(null);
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
    if (!rule) return;
    let live = true;
    void automationRuns(rule.id).then((r) => { if (live) setRuns(r.ok ? r.data : []); });
    return () => { live = false; };
  }, [rule]);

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
    if (viewAs || pending) return;
    setShown(true);
    setAlert(null);
    if (Object.values(checks).some(Boolean)) return;
    setPending(true);
    const r = await saveAutomation(full);
    setPending(false);
    if (r.ok) {
      setBase(JSON.stringify(a));
      if (!rule) router.replace(`/${rawLocale}/erp/t/${table.id}/automations/${r.data.id}`);
      else router.refresh();
      return;
    }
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
  const fills = a.action.fills;

  const kindHelp = { create: tu('exCreate'), fill: tu('exFill'), update: tu('exUpdate') } as const;
  const dirty = !viewAs && JSON.stringify(a) !== base;
  const mod = boot.modules?.find((m) => m.id === boot.tables.find((x) => x.id === table.id)?.module_id);
  const keepCount = fills.filter((f) => f.keep).length;
  const triggerSet = !!trigger && (isMoment(a.trigger.values) || typeof a.trigger.values === 'boolean' || a.trigger.values.length > 0);
  const momentValue = isMoment(a.trigger.values) ? a.trigger.values : 'values';

  return (
    <form onSubmit={submit} noValidate data-rail className="flex min-h-0 flex-1 flex-col bg-background">
      <header className="flex min-h-14 shrink-0 flex-wrap items-center gap-x-3 gap-y-2 border-b border-border px-4 py-2 md:px-5">
        <Link href={`/${rawLocale}/erp/t/${table.id}/automations`}
          className="relative inline-flex items-center gap-1 text-13 text-muted-foreground outline-none hover:text-foreground focus-visible:underline">
          <ChevronLeft className="size-4 rtl:rotate-180" aria-hidden="true" />
          {tu('back', { module: mod ? erpLabel(mod, locale) : '' })}
          <LinkPending />
        </Link>
        <span aria-hidden="true" className="h-5 w-px bg-border max-md:hidden" />
        <h1 className="text-base font-semibold">{rule ? tu('editTitle', { name: erpLabel(rule, locale) }) : tu('newTitle')}</h1>
        <Tag tone="open">{erpLabel(table, locale)}</Tag>
        {rule && <Tag tone={rule.active ? 'success' : 'neutral'}>{t(rule.active ? 'auto.on' : 'auto.off')}</Tag>}
        {dirty && <Tag tone="warn">{tu('unsaved')}</Tag>}
        <span className="ms-auto" />
        {!viewAs && <Button type="submit" size="sm" pending={pending} className="max-md:h-11">{t('common.save')}</Button>}
        {alert && <p role="alert" className="w-full text-sm text-destructive">{alert}</p>}
      </header>

      <div className="grid min-h-0 flex-1 overflow-y-auto md:grid-cols-[minmax(0,1fr)_minmax(280px,360px)] md:overflow-hidden">
        <div className="px-4 py-5 md:min-h-0 md:overflow-y-auto md:px-6">
          <div className="mx-auto grid max-w-2xl gap-8">
            <section aria-labelledby={`${id}-s-name`} className="grid gap-4">
              <h2 id={`${id}-s-name`} className={h2}>{tu('sectionName')}</h2>
              <div className="grid gap-4 sm:grid-cols-2">
                <div className="grid gap-1.5">
                  <label htmlFor={`${id}-en`} className={label}>{t('common.nameEn')} <span aria-hidden className="text-destructive">*</span></label>
                  <Input id={`${id}-en`} dir="ltr" value={a.name_en} placeholder={t('auto.nameExample')} onChange={(e) => set({ name_en: e.target.value })}
                    aria-invalid={errs.name_en ? true : undefined} aria-describedby={errs.name_en ? `${id}-name_en-err` : undefined} className="max-md:h-11" />
                  {err('name_en')}
                </div>
                <div className="grid gap-1.5">
                  <label htmlFor={`${id}-fa`} className={label}>{t('common.nameFa')}</label>
                  <Input id={`${id}-fa`} value={a.name_fa ?? ''} onChange={(e) => set({ name_fa: e.target.value || null })} className="max-md:h-11" />
                </div>
              </div>
            </section>

            <section aria-labelledby={`${id}-s-when`} className="grid gap-4">
              <h2 id={`${id}-s-when`} className={h2}>{tu('sectionWhen')}</h2>
              <div className="grid gap-4 sm:grid-cols-2">
                <div className="grid gap-1.5">
                  <span className={label}>{tu('table')}</span>
                  <span className="flex h-9 items-center rounded-md border border-input bg-band px-3 text-sm">{erpLabel(table, locale)}</span>
                </div>
                <div className="grid gap-1.5">
                  <label htmlFor={`${id}-field`} className={label}>{t('auto.triggerField')}</label>
                  {triggerFields.length === 0 ? (
                    <p className="text-sm text-muted-foreground">{t('auto.needTrigger')}</p>
                  ) : (
                    <select id={`${id}-field`} value={a.trigger.field_id} className={`${nativeSelectClass} w-full max-md:h-11`}
                      onChange={(e) => {
                        const f = source.find((x) => x.id === e.target.value);
                        set({ trigger: { field_id: e.target.value, values: firstTriggerValues(f) } });
                      }}>
                      <option value="">{t('auto.pickField')}</option>
                      {triggerFields.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
                    </select>
                  )}
                </div>
              </div>
              <p className="max-w-prose text-xs text-muted-foreground">{tu('fieldHint')}</p>
              {trigger && trigger.type !== 'checkbox' && (
                <div className="grid gap-1.5">
                  <span className={label}>{t('auto.triggerWhen')}</span>
                  <ChoiceButtons<AutoMoment | 'values'> label={t('auto.triggerWhen')} columns={trigger.type === 'single_select' ? 2 : 3}
                    value={momentValue}
                    onChange={(v) => set({ trigger: { ...a.trigger, values: v === 'values' ? [] : v } })}
                    options={[
                      ...(trigger.type === 'single_select' ? [{ value: 'values' as const, label: t('auto.on_values') }] : []),
                      ...MOMENTS.map((m) => ({ value: m, label: t(`auto.on_${m}`) })),
                    ]} />
                </div>
              )}
              {trigger?.type === 'single_select' && !isMoment(a.trigger.values) && (
                <div className="grid gap-1.5">
                  <span className={label}>{tu('reaches')}</span>
                  <ChoiceButtons multiple label={t('auto.triggerValues')}
                    value={Array.isArray(a.trigger.values) ? a.trigger.values : []}
                    onChange={(v) => set({ trigger: { ...a.trigger, values: v } })}
                    options={(trigger.config?.options ?? []).filter((o) => o.active).map((o) => ({ value: o.id, label: optName(o) }))} />
                  <p className="text-xs text-muted-foreground">{tu('reachesHint')}</p>
                </div>
              )}
              {trigger?.type === 'checkbox' && (
                <div className="grid gap-1.5">
                  <span className={label}>{tu('value')}</span>
                  <Seg label={t('auto.triggerValues')} value={a.trigger.values === false ? 'no' : 'yes'}
                    onChange={(v) => set({ trigger: { ...a.trigger, values: v === 'yes' } })}
                    options={[{ value: 'yes', label: t('common.yes') }, { value: 'no', label: t('common.no') }]} />
                </div>
              )}
              {trigger?.type === 'link' && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.linkHint')}</p>}
              {isCreate && a.trigger.values === 'changed' && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.onceHint')}</p>}
              {err('trigger')}
            </section>

            <section aria-labelledby={`${id}-s-do`} className="grid gap-4">
              <h2 id={`${id}-s-do`} className={h2}>{tu('sectionDo')}</h2>
              <ChoiceButtons<'create' | 'fill' | 'update'> label={t('auto.do')} columns={1} value={a.kind}
                onChange={(k) => { if (rule || k === a.kind) return; setTargetFields(null); set({ kind: k, ask: true, action: emptyAutomation(table.id, k).action }); }}
                options={(['create', 'fill', 'update'] as const).map((k) => ({
                  value: k, label: t(k === 'create' ? 'auto.kindCreate' : k === 'update' ? 'auto.kindUpdate' : 'auto.kindFill'),
                  help: kindHelp[k], disabled: !!rule && k !== a.kind,
                }))} />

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
                      <p id={`${id}-names-hint`} className="max-w-prose text-xs text-muted-foreground">{t('auto.namesHint')}</p>
                      {err('names')}
                    </div>
                  )}
                  {!isCreate && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.updateHint')}</p>}
                </div>
              )}

              {loaded && (!toTarget || linkId) && (
                <div className="grid gap-2">
                  <div className="flex flex-wrap items-baseline gap-2">
                    <span className={label}>{t('auto.fills')}</span>
                    <span className="text-xs text-muted-foreground">{tu('fieldsCount', { n: fills.length })}</span>
                  </div>
                  <p className="max-w-prose text-xs text-muted-foreground">{t(isCreate ? 'auto.fillsHint' : 'auto.fillsRepeat')}</p>
                  <FillRows source={source} target={loaded} isCreate={isCreate} linkFieldId={linkId} fills={fills}
                    onChange={(next: AutoFill[]) => setAction({ fills: next })} errors={fillErrors} locale={locale} knownPeople={rule?.people} />
                  {err('fills')}
                </div>
              )}
            </section>

            {toTarget && (
              <section aria-labelledby={`${id}-s-before`} className="grid gap-3">
                <h2 id={`${id}-s-before`} className={h2}>{tu('sectionBefore')}</h2>
                {isCreate ? (
                  <div className="grid gap-1">
                    <label className="flex min-h-9 items-center gap-2 text-sm font-medium max-md:min-h-11">
                      <input type="checkbox" className="size-4 accent-primary" checked={a.ask ?? true} aria-describedby={`${id}-ask-hint`}
                        onChange={(e) => set({ ask: e.target.checked })} />
                      {t('auto.ask')}
                    </label>
                    <p id={`${id}-ask-hint`} className="max-w-prose ps-6 text-xs text-muted-foreground">{t((a.ask ?? true) ? 'auto.askHint' : 'auto.askOffHint')}</p>
                  </div>
                ) : (
                  <div className="grid gap-1">
                    <label className="flex min-h-9 items-center gap-2 text-sm font-medium max-md:min-h-11">
                      <input type="checkbox" className="size-4 accent-primary" checked={!!a.action.finished} aria-describedby={`${id}-fin-hint`}
                        onChange={(e) => setAction({ finished: e.target.checked })} />
                      {t('auto.finished')}
                    </label>
                    <p id={`${id}-fin-hint`} className="max-w-prose ps-6 text-xs text-muted-foreground">{t('auto.finishedHint')}</p>
                  </div>
                )}
              </section>
            )}
          </div>
        </div>

        <aside className="grid content-start gap-6 border-border bg-band px-4 py-5 max-md:border-t md:min-h-0 md:overflow-y-auto md:border-s md:px-5">
          <section aria-labelledby={`${id}-plain`} className="grid gap-2">
            <h2 id={`${id}-plain`} className="text-11 font-semibold uppercase tracking-wide text-muted-foreground">{tu('plain')}</h2>
            <dl className="grid gap-2 rounded-md border border-border bg-background p-4 text-sm">
              <div><dt className="text-xs text-muted-foreground">{tu('plainWhen')}</dt><dd>{triggerSet ? ruleWhen(t, a, source, locale) : '—'}</dd></div>
              <div><dt className="text-xs text-muted-foreground">{tu('plainDo')}</dt>
                <dd>{ruleDoes(t, full, source, boot.tables, locale)}
                  {a.kind !== 'fill' && <> {tu('plainFills', { n: fills.length })}</>}{keepCount > 0 && <> {tu('plainKeep', { n: keepCount })}</>}</dd></div>
              {isCreate && <div><dt className="text-xs text-muted-foreground">{tu('plainAsk')}</dt><dd>{tu((a.ask ?? true) ? 'plainAskOn' : 'plainAskOff')}</dd></div>}
              {a.kind === 'update' && <div><dt className="text-xs text-muted-foreground">{tu('plainFinished')}</dt><dd>{tu(a.action.finished ? 'plainFinishedOn' : 'plainFinishedOff')}</dd></div>}
            </dl>
          </section>
          {rule && (
            <section aria-labelledby={`${id}-runs`} className="grid gap-2">
              <h2 id={`${id}-runs`} className="text-11 font-semibold uppercase tracking-wide text-muted-foreground">{tu('lastRuns')}</h2>
              {runs === null ? <p className="text-sm text-muted-foreground">…</p>
                : runs.length === 0 ? <p className="text-sm text-muted-foreground">{tu('noRuns')}</p>
                  : (
                    <ul className="grid gap-1.5 text-sm">
                      {runs.map((r, i) => (
                        <li key={i} className="flex items-start justify-between gap-3 rounded-md border border-border bg-background px-3 py-2">
                          <span className="min-w-0 break-words">
                            {r.source?.title || t('row.untitled')}
                            {r.rows.length > 0 && <> <span aria-hidden="true">→</span> {r.rows.map((x) => x.title || t('row.untitled')).join(locale === 'fa' ? '، ' : ', ')}</>}
                          </span>
                          <span className="shrink-0 tabular-nums text-xs text-muted-foreground">{formatJalali(r.at.slice(0, 10), locale)}</span>
                        </li>
                      ))}
                    </ul>
                  )}
            </section>
          )}
        </aside>
      </div>
    </form>
  );
}
