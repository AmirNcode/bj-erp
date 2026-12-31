'use client';

import { useEffect, useId, useMemo, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { ArrowDown, ArrowUp, ChevronLeft, GripVertical, Heading, Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { LinkPending } from '@/components/LinkPending';
import { erpAccess, loadForm, saveForm, setFormAccess } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { canBeController, canHaveRule, defaultValues, itemLabel, moveItem, workingRule } from '@/lib/erp/forms';
import { TYPE_ICONS } from '@/lib/erp/fieldTypes';
import { nativeSelectClass } from '@/lib/native-select';
import { erpLabel } from '@/lib/erp/format';
import type { AccessRow, ErpField, ErpForm, ErpFormDef, FormItem, FormKind, Person, ShowWhen } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { cn } from '@/lib/utils';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useErpBoot } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';
import { ConfirmDialog } from '../ui/ConfirmDialog';
import { FormFields } from './FormFields';
import { useRuleText } from './ruleText';
import { Seg } from '../ui/Seg';
import { Tag } from '../ui/Tag';
import { menuItem } from '../ui/menu';

type FieldItem = Extract<FormItem, { t: 'field' }>;
const SYSTEM_TYPES: ErpField['type'][] = ['lookup', 'rollup', 'formula', 'auto_number', 'created_at', 'created_by', 'updated_at', 'updated_by'];
const itemKey = (it: FormItem) => (it.t === 'field' ? it.field_id : it.id);

const sameIds = (a: string[], b: string[]) => a.length === b.length && [...a].sort().every((x, i) => x === [...b].sort()[i]);

/** Fields a person cannot fill: filled by the system, or by an editor (assignment). */
const cannotRequire = (f: ErpField) => SYSTEM_TYPES.includes(f.type) || f.config?.assign === true;

/** Edit one form of a table (name, kind, intro, ordered items) with a live preview. Admin only. */
export function FormBuilder({ initial }: { initial: ErpForm }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'en' ? 'en' : 'fa';
  const router = useRouter();
  const viewAs = useViewAs();
  const boot = useErpBoot();
  const uid = useId();
  const [def, setDef] = useState<ErpFormDef>(initial);
  // After "changed somewhere else" + Reload: the newer form with its fields, in place of the page's own.
  const [reloaded, setReloaded] = useState<ErpForm | null>(null);
  const [stale, setStale] = useState(false);
  const [reloading, setReloading] = useState(false);
  /** Item index of a field other rules look at, while its removal is being confirmed. */
  const [removing, setRemoving] = useState<number | null>(null);
  const [nameFa, setNameFa] = useState(initial.name_fa ?? '');
  const [nameEn, setNameEn] = useState(initial.name_en);
  const [kind, setKind] = useState<FormKind>(initial.kind);
  const [introFa, setIntroFa] = useState(initial.intro_fa ?? '');
  const [introEn, setIntroEn] = useState(initial.intro_en ?? '');
  const [items, setItems] = useState<FormItem[]>(initial.items);
  const [pending, setPending] = useState(false);
  const [savedOpen, setSavedOpen] = useState(false);
  const [opening, setOpening] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);
  const [nameError, setNameError] = useState<string | null>(null);
  const [itemErrors, setItemErrors] = useState<Record<string, string>>({});
  const [dragFrom, setDragFrom] = useState<number | null>(null);
  const [people, setPeople] = useState<Record<string, Person>>({});
  // Who can use the form (FR-105 §7). `accessBase` = what the database holds, to send only a real change.
  const [accessBase, setAccessBase] = useState(initial.access ?? { restricted: false, roles: [] as string[] });
  const [restricted, setRestricted] = useState(accessBase.restricted);
  const [roleIds, setRoleIds] = useState<string[]>(accessBase.roles);
  const [roleRows, setRoleRows] = useState<AccessRow[] | null>(null);
  const [openItem, setOpenItem] = useState<string | null>(null);
  const [previewLocale, setPreviewLocale] = useState<'fa' | 'en'>(locale);
  const [phoneTab, setPhoneTab] = useState<'edit' | 'preview'>('edit');
  const tf = useTranslations('erp.formsUi');
  const nf = (n: number) => new Intl.NumberFormat(locale === 'fa' ? 'fa-IR' : 'en-US').format(n);

  useEffect(() => {
    let live = true;
    void erpAccess(initial.table_id).then((r) => { if (live) setRoleRows(r.ok ? r.data : []); });
    return () => { live = false; };
  }, [initial.table_id]);

  const fields = (reloaded ?? initial).fields;
  const ruleText = useRuleText({ items, fields }, locale);
  const fieldOf = (id: string) => fields.find((f) => f.id === id);
  const used = new Set(items.flatMap((it) => (it.t === 'field' ? [it.field_id] : [])));
  const addable = fields.filter((f) => f.active && !used.has(f.id)).sort((a, b) => a.position - b.position);
  const inputs = addable.filter((f) => !SYSTEM_TYPES.includes(f.type));
  const system = addable.filter((f) => SYSTEM_TYPES.includes(f.type));

  const patch = (i: number, p: Partial<FieldItem> | { text_fa?: string; text_en?: string }) =>
    setItems((cur) => cur.map((it, k) => (k === i ? ({ ...it, ...p } as FormItem) : it)));
  const move = (from: number, to: number) => setItems((cur) => moveItem(cur, from, to));
  /** Fields shown only while this one is set. */
  const dependants = (id: string) => items.filter((it): it is FieldItem => it.t === 'field' && it.show_when?.field_id === id);
  const remove = (i: number) => {
    const it = items[i];
    setItems((cur) => cur.filter((_, k) => k !== i).map((x) =>
      (it.t === 'field' && x.t === 'field' && x.show_when?.field_id === it.field_id ? { ...x, show_when: undefined } : x)));
  };
  const askRemove = (i: number) => {
    const it = items[i];
    if (it.t === 'field' && dependants(it.field_id).length > 0) setRemoving(i); else remove(i);
  };
  const nameOf = (it: FieldItem) => { const f = fieldOf(it.field_id); return f ? itemLabel(it, f, locale) : '—'; };
  const addField = (f: ErpField) => setItems((cur) => [...cur, { t: 'field', field_id: f.id, required: false }]);
  // Every input field not on the form yet, in table order; automatic / computed fields stay out.
  const addAll = () => setItems((cur) => [...cur, ...inputs.map((f): FormItem => ({ t: 'field', field_id: f.id, required: false }))]);

  // The preview shows what is being edited, not what was last saved.
  const preview: ErpForm = useMemo(
    () => ({ ...(reloaded ?? initial), ...def, kind, items, name_fa: nameFa.trim() || null, name_en: nameEn }),
    [reloaded, initial, def, kind, items, nameFa, nameEn],
  );

  // Roles with ERP and Form level, plus any already chosen (marked when they lost Form access).
  const candidates = (roleRows ?? []).filter((r) => (r.erp && r.level === 'form') || roleIds.includes(r.role_id));

  const previewValues = useMemo(() => defaultValues(preview, true), [preview]);

  const show = (d: ErpFormDef) => {
    setDef(d);
    setNameFa(d.name_fa ?? '');
    setNameEn(d.name_en);
    setKind(d.kind);
    setIntroFa(d.intro_fa ?? '');
    setIntroEn(d.intro_en ?? '');
    setItems(d.items);
  };

  async function reload() {
    setReloading(true);
    const r = await loadForm(def.id);
    setReloading(false);
    if (!r.ok) { setAlert(erpErrorText(t, r, fields, locale)); return; }
    setReloaded(r.data);
    show(r.data);
    const access = r.data.access ?? { restricted: false, roles: [] };
    setAccessBase(access);
    setRestricted(access.restricted);
    setRoleIds(access.roles);
    setNameError(null);
    setItemErrors({});
    setAlert(null);
    setStale(false);
  }

  async function save() {
    setAlert(null);
    setNameError(null);
    setItemErrors({});
    const nameE = nameEn.trim();
    const nameF = nameFa.trim() || null;
    const errs: Record<string, string> = {};
    const bad = t('errors.bad_item');
    const long = t('errors.too_long');
    if (!nameE) { setNameError(t('common.nameEnRequired')); return; }
    if (nameE.length > 80 || (nameF?.length ?? 0) > 80) { setNameError(long); return; }
    const clean: FormItem[] = items.map((it) => {
      if (it.t === 'heading') {
        if (!it.text_fa.trim() || it.text_fa.length > 80 || (it.text_en ?? '').length > 80) errs[it.id] = it.text_fa.trim() ? long : bad;
        return { t: 'heading', id: it.id, text_fa: it.text_fa.trim(), ...(it.text_en?.trim() ? { text_en: it.text_en.trim() } : {}) };
      }
      const f = fieldOf(it.field_id);
      if ([it.label_fa, it.label_en].some((x) => (x ?? '').length > 80) || [it.help_fa, it.help_en].some((x) => (x ?? '').length > 500)) {
        errs[it.field_id] = long;
      } else if (Array.isArray(it.show_when?.values) && it.show_when.values.length === 0) errs[it.field_id] = tf('showPickOption');
      return {
        t: 'field', field_id: it.field_id, required: !!it.required && !(f && cannotRequire(f)),
        ...(it.label_fa?.trim() ? { label_fa: it.label_fa.trim() } : {}),
        ...(it.label_en?.trim() ? { label_en: it.label_en.trim() } : {}),
        ...(it.help_fa?.trim() ? { help_fa: it.help_fa.trim() } : {}),
        ...(it.help_en?.trim() ? { help_en: it.help_en.trim() } : {}),
        ...(it.new_form ? { new_form: it.new_form } : {}),
        // A field that may no longer be hidden always shows: its old rule goes with this save.
        ...(it.show_when && !(f && !canHaveRule(f)) ? { show_when: it.show_when } : {}),
      };
    });
    if (Object.keys(errs).length) { setItemErrors(errs); return; }
    setPending(true);
    const r = await saveForm({
      id: def.id, name_fa: nameF, name_en: nameE, intro_fa: introFa.trim() || null,
      intro_en: introEn.trim() || null, kind, items: clean, base_version: def.version,
    });
    let accessSaved = true;
    if (r.ok && (restricted !== accessBase.restricted || !sameIds(roleIds, accessBase.roles))) {
      const a = await setFormAccess(def.id, restricted, roleIds);
      if (a.ok) setAccessBase({ restricted, roles: roleIds });
      else { accessSaved = false; setAlert(erpErrorText(t, a, preview.fields, locale)); }
    }
    setPending(false);
    if (r.ok) {
      show(r.data);
      router.refresh();
      // The role limit did not save: the alert stays in view, not behind "Form saved".
      if (accessSaved) setSavedOpen(true);
      return;
    }
    if (r.code === 'conflict' && r.reason === 'form') setStale(true);
    else if (r.reason === 'name_taken') setNameError(t('forms.nameTaken'));
    else if (r.reason === 'bad_item' && r.field_id) setItemErrors({ [r.field_id]: t('errors.bad_item') });
    else setAlert(erpErrorText(t, r, preview.fields, locale));
  }

  const table = boot.tables.find((x) => x.id === initial.table_id);
  const mod = boot.modules.find((m) => m.id === table?.module_id);
  const dirty = JSON.stringify([nameFa.trim(), nameEn.trim(), kind, introFa.trim(), introEn.trim(), items, restricted, [...roleIds].sort()])
    !== JSON.stringify([(def.name_fa ?? '').trim(), def.name_en.trim(), def.kind, (def.intro_fa ?? '').trim(), (def.intro_en ?? '').trim(), def.items,
      accessBase.restricted, [...accessBase.roles].sort()]);
  const nFields = items.filter((it) => it.t === 'field').length;
  const nHeadings = items.length - nFields;
  const previewIntro = previewLocale === 'en' ? introEn || introFa : introFa || introEn;
  const previewName = previewLocale === 'en' ? nameEn || nameFa : nameFa || nameEn;
  const h2 = 'text-base font-semibold';
  const lbl = 'text-sm font-medium';

  const settings = (
    <div className="mx-auto flex max-w-2xl flex-col gap-8">
      <section aria-labelledby={`${uid}-s1`} className="flex flex-col gap-4">
        <h2 id={`${uid}-s1`} className={h2}>{tf('sectionForm')}</h2>
        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-1.5">
            <label htmlFor={`${uid}-en`} className={lbl}>{t('common.nameEn')} <span aria-hidden className="text-destructive">*</span></label>
            <Input id={`${uid}-en`} dir="ltr" value={nameEn} onChange={(e) => setNameEn(e.target.value)} required aria-required
              aria-invalid={nameError ? true : undefined} aria-describedby={nameError ? `${uid}-name-err` : undefined} />
            {nameError && <p id={`${uid}-name-err`} role="alert" className="text-sm text-destructive">{nameError}</p>}
          </div>
          <div className="grid gap-1.5">
            <label htmlFor={`${uid}-fa`} className={lbl}>{t('common.nameFa')}</label>
            <Input id={`${uid}-fa`} value={nameFa} onChange={(e) => setNameFa(e.target.value)} />
          </div>
        </div>
        <div className="grid gap-1.5">
          <span className={lbl}>{tf('kindLabel')}</span>
          <Seg label={tf('kindLabel')} value={kind} onChange={setKind}
            options={[{ value: 'create', label: t('forms.kindCreate') }, { value: 'update', label: t('forms.kindUpdate') }]} />
        </div>
        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-1.5">
            <label htmlFor={`${uid}-ifa`} className={lbl}>{tf('introFa')}</label>
            <Textarea id={`${uid}-ifa`} rows={3} value={introFa} maxLength={2000} onChange={(e) => setIntroFa(e.target.value)} />
          </div>
          <div className="grid gap-1.5">
            <label htmlFor={`${uid}-ien`} className={lbl}>{tf('introEn')}</label>
            <Textarea id={`${uid}-ien`} rows={3} dir="ltr" value={introEn} maxLength={2000} onChange={(e) => setIntroEn(e.target.value)} />
          </div>
        </div>
      </section>

      <section aria-labelledby={`${uid}-s2`} className="flex flex-col gap-3">
        <h2 id={`${uid}-s2`} className={h2}>{tf('sectionWho')}</h2>
        <fieldset className="grid gap-1" disabled={!!viewAs}>
          <legend className="sr-only">{tf('sectionWho')}</legend>
          {([false, true] as const).map((v) => (
            <label key={String(v)} className="flex min-h-9 items-center gap-2 text-sm">
              <input type="radio" name={`${uid}-who`} className="size-4 accent-primary" checked={restricted === v} onChange={() => setRestricted(v)} />
              {v ? tf('whoRolesLabel') : tf('whoAllLabel')}
            </label>
          ))}
        </fieldset>
        {restricted && (
          <div className="flex flex-wrap gap-2 ps-6">
            {candidates.length === 0 && roleRows !== null && <p className="text-sm text-muted-foreground">{t('forms.whoNoRoles')}</p>}
            {candidates.map((r) => {
              const on = roleIds.includes(r.role_id);
              return (
                <label key={r.role_id} className={cn('inline-flex min-h-8 cursor-pointer items-center gap-2 rounded-sm border px-2.5 text-sm max-md:min-h-11',
                  on ? 'border-primary bg-secondary text-primary' : 'border-input')}>
                  <input type="checkbox" className="size-4 accent-primary" disabled={!!viewAs} checked={on}
                    onChange={(e) => setRoleIds((cur) => (e.target.checked ? [...cur, r.role_id] : cur.filter((x) => x !== r.role_id)))} />
                  {r.erp && r.level === 'form' ? r.name : t('forms.whoLost', { role: r.name })}
                </label>
              );
            })}
            {roleIds.length === 0 && <p role="status" className="w-full text-sm text-destructive">{t('forms.whoNone')}</p>}
          </div>
        )}
        <p className="text-xs text-muted-foreground">{t('forms.whoEditNote')}</p>
      </section>

      <section aria-labelledby={`${uid}-s3`} className="flex flex-col gap-3">
        <div className="flex flex-wrap items-center gap-2">
          <h2 id={`${uid}-s3`} className={h2}>{tf('sectionFields')}</h2>
          <span className="text-sm text-muted-foreground">{tf('fieldCount', { fields: nf(nFields), headings: nf(nHeadings) })}</span>
        </div>
        {!viewAs && (
          <div className="flex flex-wrap gap-2">
            <DropdownMenu.Root>
              <DropdownMenu.Trigger asChild>
                <Button type="button" variant="outline" size="sm" disabled={addable.length === 0} className="max-md:h-11">
                  <Plus aria-hidden="true" />
                  {t('forms.addField')}
                </Button>
              </DropdownMenu.Trigger>
              <DropdownMenu.Portal>
                <DropdownMenu.Content align="start" sideOffset={4}
                  className="z-50 max-h-80 min-w-52 overflow-y-auto rounded-md border bg-popover p-1 text-popover-foreground">
                  {[[t('forms.inputs'), inputs], [t('forms.readOnly'), system]].map(([title, list]) =>
                    (list as ErpField[]).length === 0 ? null : (
                      <DropdownMenu.Group key={title as string}>
                        <DropdownMenu.Label className="px-3 py-1 text-xs text-muted-foreground">{title as string}</DropdownMenu.Label>
                        {(list as ErpField[]).map((f) => (
                          <DropdownMenu.Item key={f.id} className={menuItem} onSelect={() => { addField(f); setOpenItem(f.id); }}>
                            {erpLabel(f, locale)}
                          </DropdownMenu.Item>
                        ))}
                      </DropdownMenu.Group>
                    ))}
                </DropdownMenu.Content>
              </DropdownMenu.Portal>
            </DropdownMenu.Root>
            <Button type="button" variant="outline" size="sm" disabled={inputs.length === 0} onClick={addAll} className="max-md:h-11">
              <Plus aria-hidden="true" />
              {t('forms.addAll')}
            </Button>
            <Button type="button" variant="outline" size="sm" className="max-md:h-11"
              onClick={() => { const id = newId(); setItems((cur) => [...cur, { t: 'heading', id, text_fa: '' }]); setOpenItem(id); }}>
              <Plus aria-hidden="true" />
              {t('forms.addHeading')}
            </Button>
          </div>
        )}
        {items.length === 0 && <p className="max-w-prose text-sm text-muted-foreground">{t('forms.noItems')}</p>}
        <ol className="grid gap-1.5">
          {items.map((it, i) => {
            const key = itemKey(it);
            const f = it.t === 'field' ? fieldOf(it.field_id) : undefined;
            const err = itemErrors[key];
            const id = `${uid}-${key}`;
            const isOpen = openItem === key || !!err;
            const Icon = f ? TYPE_ICONS[f.type] : Heading;
            const title = it.t === 'heading'
              ? (locale === 'en' ? it.text_en || it.text_fa : it.text_fa) || tf('heading')
              : f ? itemLabel(it, f, locale) : '—';
            const target = f?.type === 'link' ? boot.tables.find((x) => x.id === f.config?.target_table_id) : undefined;
            return (
              <li
                key={key}
                draggable={!viewAs}
                onDragStart={() => setDragFrom(i)}
                onDragEnd={() => setDragFrom(null)}
                onDragOver={(e) => { if (dragFrom !== null) e.preventDefault(); }}
                onDrop={(e) => { e.preventDefault(); if (dragFrom !== null) move(dragFrom, i); setDragFrom(null); }}
                onKeyDown={(e) => {
                  if (viewAs || !e.altKey || e.target !== e.currentTarget) return;
                  if (e.key === 'ArrowUp') { e.preventDefault(); move(i, i - 1); }
                  else if (e.key === 'ArrowDown') { e.preventDefault(); move(i, i + 1); }
                }}
                tabIndex={0}
                aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
                className={cn('rounded-md border bg-background outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50',
                  isOpen ? 'border-primary' : 'border-border', dragFrom === i && 'opacity-50')}
              >
                <div className="flex min-h-11 items-center gap-2 ps-2 pe-1">
                  {!viewAs && <GripVertical className="size-4 shrink-0 cursor-grab text-muted-foreground" aria-hidden="true" />}
                  <Icon className="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
                  <button type="button" aria-expanded={isOpen} aria-label={tf('openItem', { name: title })}
                    onClick={() => setOpenItem(isOpen ? null : key)}
                    className="flex min-w-0 flex-1 items-center gap-2 py-2 text-start text-sm outline-none">
                    <span className={cn('truncate', it.t === 'heading' ? 'font-semibold' : 'font-medium')}>{title}</span>
                    {target && <span className="shrink-0 text-xs text-muted-foreground">→ {erpLabel(target, locale)}</span>}
                    {it.t === 'heading' && <Tag>{tf('heading')}</Tag>}
                    {it.t === 'field' && it.required && !(f && cannotRequire(f)) && <Tag tone="open">{t('forms.required')}</Tag>}
                    {ruleText(it) && <Tag tone={workingRule({ items, fields }, it) ? undefined : 'warn'}>{ruleText(it)}</Tag>}
                    {f && !f.active && <Tag>{t('common.retired')}</Tag>}
                  </button>
                  {!viewAs && (
                    <>
                      <Button type="button" variant="ghost" size="icon-sm" disabled={i === 0} className="max-md:size-11"
                        aria-label={`${t('build.moveUp')}: ${title}`} onClick={() => move(i, i - 1)}><ArrowUp aria-hidden="true" /></Button>
                      <Button type="button" variant="ghost" size="icon-sm" disabled={i === items.length - 1} className="max-md:size-11"
                        aria-label={`${t('build.moveDown')}: ${title}`} onClick={() => move(i, i + 1)}><ArrowDown aria-hidden="true" /></Button>
                      <Button type="button" variant="ghost" size="icon-sm" className="max-md:size-11" aria-label={`${t('forms.remove')}: ${title}`}
                        onClick={() => askRemove(i)}><X aria-hidden="true" /></Button>
                    </>
                  )}
                </div>
                {isOpen && (
                  <div className="grid gap-3 border-t border-border p-3">
                    {it.t === 'heading' ? (
                      <div className="grid gap-3 sm:grid-cols-2">
                        <label className="grid gap-1.5 text-sm"><span className={lbl}>{t('forms.headingText')} ({t('common.nameFa')})</span>
                          <Input placeholder={t('forms.phHeadingFa')} value={it.text_fa} onChange={(e) => patch(i, { text_fa: e.target.value })} aria-invalid={err ? true : undefined} />
                        </label>
                        <label className="grid gap-1.5 text-sm"><span className={lbl}>{t('forms.headingText')} ({t('common.nameEn')})</span>
                          <Input dir="ltr" placeholder={t('forms.phHeadingEn')} value={it.text_en ?? ''} onChange={(e) => patch(i, { text_en: e.target.value })} />
                        </label>
                      </div>
                    ) : (
                      <>
                        <div className="grid gap-3 sm:grid-cols-2">
                          <label className="grid gap-1.5 text-sm"><span className={lbl}>{t('forms.label')} ({t('common.nameFa')})</span>
                            <Input placeholder={f?.name_fa || t('forms.phLabelFa')} value={it.label_fa ?? ''} onChange={(e) => patch(i, { label_fa: e.target.value })} aria-invalid={err ? true : undefined} />
                          </label>
                          <label className="grid gap-1.5 text-sm"><span className={lbl}>{t('forms.label')} ({t('common.nameEn')})</span>
                            <Input dir="ltr" placeholder={f?.name_en || t('forms.phLabelEn')} value={it.label_en ?? ''} onChange={(e) => patch(i, { label_en: e.target.value })} />
                          </label>
                          <label className="grid gap-1.5 text-sm"><span className={lbl}>{t('forms.help')} ({t('common.nameFa')})</span>
                            <Textarea rows={2} placeholder={t('forms.phHelpFa')} value={it.help_fa ?? ''} onChange={(e) => patch(i, { help_fa: e.target.value })} />
                          </label>
                          <label className="grid gap-1.5 text-sm"><span className={lbl}>{t('forms.help')} ({t('common.nameEn')})</span>
                            <Textarea dir="ltr" rows={2} placeholder={t('forms.phHelpEn')} value={it.help_en ?? ''} onChange={(e) => patch(i, { help_en: e.target.value })} />
                          </label>
                        </div>
                        <label className="flex min-h-9 items-center gap-2 text-sm">
                          <input
                            id={`${id}-req`}
                            type="checkbox"
                            className="size-4 accent-primary"
                            checked={it.required && !(f && cannotRequire(f))}
                            disabled={!!f && cannotRequire(f)}
                            aria-describedby={f && cannotRequire(f) ? `${id}-req-no` : undefined}
                            onChange={(e) => patch(i, { required: e.target.checked })}
                          />
                          {t('forms.required')}
                        </label>
                        {f && cannotRequire(f) && <p id={`${id}-req-no`} className="text-xs text-muted-foreground">{t('forms.requiredNo')}</p>}
                        {f && canHaveRule(f) && (
                          <RulePicker
                            id={`${id}-show`} rule={it.show_when} locale={locale} disabled={!!viewAs}
                            isController={dependants(it.field_id).length > 0}
                            controllers={items.flatMap((x) => {
                              const c = x.t === 'field' && x.field_id !== it.field_id && !x.show_when ? fieldOf(x.field_id) : undefined;
                              return x.t === 'field' && c && canBeController(c) ? [{ field: c, name: itemLabel(x, c, locale) }] : [];
                            })}
                            onChange={(show_when) => patch(i, { show_when })}
                          />
                        )}
                        {f?.type === 'link' && (() => {
                          const formName = (x: { name_fa: string | null; name_en: string }) => erpLabel(x, locale);
                          const options = boot.forms.filter((x) => x.kind === 'create' && x.active && x.table_id === f.config?.target_table_id);
                          const stale = it.new_form && !options.some((x) => x.id === it.new_form)
                            ? boot.forms.find((x) => x.id === it.new_form) : undefined;
                          return (
                            <label className="grid gap-1.5 text-sm">
                              <span className={lbl}>{t('forms.newRowsUse')}</span>
                              <select
                                value={it.new_form ?? ''}
                                disabled={!!viewAs}
                                onChange={(e) => patch(i, { new_form: e.target.value || undefined })}
                                className={cn(nativeSelectClass, 'max-md:h-11', FIELD_W.shortSelect)}
                              >
                                <option value="">{t('forms.newRowsNone')}</option>
                                {options.map((x) => <option key={x.id} value={x.id}>{t('forms.newRowsWith', { name: formName(x) })}</option>)}
                                {it.new_form && !options.some((x) => x.id === it.new_form) && (
                                  <option value={it.new_form}>{t('forms.newRowsStale', { name: stale ? formName(stale) : it.new_form })}</option>
                                )}
                              </select>
                            </label>
                          );
                        })()}
                      </>
                    )}
                  </div>
                )}
                {err && <p role="alert" className="px-3 pb-2 text-sm text-destructive">{err}</p>}
              </li>
            );
          })}
        </ol>
        {items.length > 1 && !viewAs && <p className="text-xs text-muted-foreground">{tf('dragHint')}</p>}
      </section>
    </div>
  );

  return (
    <div data-rail data-wide className="flex min-h-0 flex-1 flex-col bg-background">
      <header className="flex min-h-14 shrink-0 flex-wrap items-center gap-x-3 gap-y-2 border-b border-border px-4 py-2 md:px-5">
        <Link href={`/${rawLocale}/erp/t/${initial.table_id}/forms`}
          className="relative inline-flex items-center gap-1 text-13 text-muted-foreground outline-none hover:text-foreground focus-visible:underline">
          <ChevronLeft className="size-4 rtl:rotate-180" aria-hidden="true" />
          {tf('back', { module: mod ? erpLabel(mod, locale) : '' })}
          <LinkPending />
        </Link>
        <span aria-hidden="true" className="h-5 w-px bg-border max-md:hidden" />
        <h1 className="text-base font-semibold">{t('forms.builderTitle', { name: erpLabel(def, locale) })}</h1>
        {table && <Tag tone="open">{erpLabel(table, locale)}</Tag>}
        {dirty && !viewAs && <Tag tone="warn">{tf('unsaved')}</Tag>}
        <span className="ms-auto" />
        {alert && <p role="alert" className="w-full text-sm text-destructive md:order-last">{alert}</p>}
        {stale && (
          <div role="alert" className="flex w-full flex-wrap items-center gap-2 text-sm text-destructive md:order-last">
            <p>{tf('changedElsewhere')}</p>
            <Button type="button" variant="outline" size="sm" pending={reloading} onClick={() => void reload()} className="max-md:h-11">{t('forms.reload')}</Button>
          </div>
        )}
        <Button asChild variant="outline" size="sm" className="max-md:h-11">
          <Link href={`/${rawLocale}/erp/f/${def.id}`} className="relative">{t('forms.openForm')}<LinkPending /></Link>
        </Button>
        {!viewAs && <Button type="button" size="sm" pending={pending} onClick={() => void save()} className="max-md:h-11">{t('common.save')}</Button>}
      </header>
      <div className="shrink-0 border-b border-border px-4 py-2 md:hidden">
        <Seg label={tf('preview')} value={phoneTab} onChange={setPhoneTab} full
          options={[{ value: 'edit', label: tf('tabEdit') }, { value: 'preview', label: tf('tabPreview') }]} />
      </div>
      <div className="grid min-h-0 flex-1 md:grid-cols-[minmax(0,1fr)_minmax(320px,440px)]">
        <div className={cn('min-h-0 overflow-y-auto px-4 py-5 md:px-6', phoneTab !== 'edit' && 'max-md:hidden')}>{settings}</div>
        <aside aria-label={tf('preview')} className={cn('min-h-0 overflow-y-auto border-s border-border bg-band px-4 py-5 md:px-5', phoneTab !== 'preview' && 'max-md:hidden')}>
          <div className="flex items-center justify-between gap-2">
            <span className="text-11 font-semibold uppercase tracking-wide text-muted-foreground">{tf('preview')}</span>
            <Seg label={tf('previewLang')} value={previewLocale} onChange={setPreviewLocale}
              options={[{ value: 'en', label: 'English' }, { value: 'fa', label: 'فارسی' }]} />
          </div>
          <div className="mt-3 rounded-md border border-border bg-background p-5" dir={previewLocale === 'fa' ? 'rtl' : 'ltr'} lang={previewLocale}>
            <h2 className="text-lg font-semibold">{previewName}</h2>
            {previewIntro && <p className="mb-4 mt-1 max-w-prose whitespace-pre-wrap text-sm text-muted-foreground">{previewIntro}</p>}
            <FormFields locale={previewLocale} form={preview} values={previewValues} onChange={() => {}} errors={{}} canAssign people={people}
              onPeople={(p) => setPeople((x) => ({ ...x, ...p }))} preview rateBox={false} />
          </div>
        </aside>
      </div>

      {removing !== null && items[removing]?.t === 'field' && (() => {
        const it = items[removing] as FieldItem;
        return (
          <ConfirmDialog
            open
            onOpenChange={(o) => { if (!o) setRemoving(null); }}
            title={tf('removeControllerTitle', { field: nameOf(it) })}
            intro={tf('removeControllerBody', {
              field: nameOf(it), names: new Intl.ListFormat(locale, { type: 'conjunction' }).format(dependants(it.field_id).map(nameOf)),
            })}
            confirmLabel={t('forms.remove')}
            onConfirm={() => { remove(removing); setRemoving(null); }}
          />
        );
      })()}
      <Dialog open={savedOpen} onOpenChange={setSavedOpen}>
        <ModalContent className="sm:max-w-md">
          <DialogHeader>
            <DialogTitle>{t('forms.savedTitle')}</DialogTitle>
            <DialogDescription>
              {t('forms.savedBody', { name: erpLabel(def, locale) })}
            </DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button type="button" variant="outline" disabled={opening} onClick={() => setSavedOpen(false)} className="max-md:h-11">
              {t('forms.keepEditing')}
            </Button>
            <Button type="button" pending={opening} className="max-md:h-11"
              onClick={() => { setOpening(true); router.push(`/${rawLocale}/erp/f/${def.id}`); }}>
              {t('forms.openForm')}
            </Button>
          </DialogFooter>
        </ModalContent>
      </Dialog>
    </div>
  );
}

/** "Show only when": always, or while a yes/no field is ticked, or while a list holds one of the chosen options. */
function RulePicker({ id, rule, controllers, isController, locale, disabled, onChange }: {
  id: string; rule: ShowWhen | undefined; controllers: { field: ErpField; name: string }[];
  /** Other rules look at this field, so it cannot have one itself. */
  isController: boolean;
  locale: 'fa' | 'en'; disabled: boolean; onChange: (rule: ShowWhen | undefined) => void;
}) {
  const t = useTranslations('erp');
  const tf = useTranslations('erp.formsUi');
  if (!rule && isController) return <p className="text-xs text-muted-foreground">{tf('showIsController')}</p>;
  if (!rule && controllers.length === 0) return <p className="text-xs text-muted-foreground">{tf('showNoControllers')}</p>;
  const on = controllers.find((c) => c.field.id === rule?.field_id && (c.field.type === 'checkbox') === (rule.values === true));
  const chosen = Array.isArray(rule?.values) ? rule.values : [];
  const options = on?.field.type === 'single_select' ? (on.field.config.options ?? []).filter((o) => o.active || chosen.includes(o.id)) : [];
  const broken = !!rule && !on;
  const pick = (fieldId: string) => {
    const c = controllers.find((x) => x.field.id === fieldId);
    onChange(c ? { field_id: fieldId, values: c.field.type === 'checkbox' ? true : [] } : undefined);
  };
  return (
    <div className="grid gap-2 text-sm">
      <label className="grid gap-1.5" htmlFor={id}>
        <span className="font-medium">{tf('showWhen')}</span>
        <select id={id} value={broken ? 'broken' : rule?.field_id ?? ''} disabled={disabled} onChange={(e) => pick(e.target.value)}
          aria-describedby={broken ? `${id}-broken` : undefined}
          className={cn(nativeSelectClass, 'max-md:h-11', FIELD_W.shortSelect)}>
          <option value="">{tf('showAlways')}</option>
          {broken && <option value="broken" disabled>{tf('tagBroken')}</option>}
          {controllers.map((c) => (
            <option key={c.field.id} value={c.field.id}>{tf(c.field.type === 'checkbox' ? 'showTicked' : 'showList', { field: c.name })}</option>
          ))}
        </select>
      </label>
      {broken && <p id={`${id}-broken`} className="text-xs text-warning-tag-foreground">{tf('brokenHint')}</p>}
      {on?.field.type === 'single_select' && (
        <fieldset disabled={disabled} className="grid gap-1.5">
          <legend className="mb-1.5 text-xs text-muted-foreground">{tf('showOptions')}</legend>
          <div className="flex flex-wrap gap-2">
            {options.map((o) => {
              const ticked = chosen.includes(o.id);
              return (
                <label key={o.id} className={cn('inline-flex min-h-8 cursor-pointer items-center gap-2 rounded-sm border px-2.5 max-md:min-h-11',
                  ticked ? 'border-primary bg-secondary text-primary' : 'border-input')}>
                  <input type="checkbox" className="size-4 accent-primary" checked={ticked}
                    onChange={() => onChange({ field_id: on.field.id, values: ticked ? chosen.filter((x) => x !== o.id) : [...chosen, o.id] })} />
                  {(locale === 'en' && o.name_en) || o.name_fa}
                  {!o.active && <Tag>{t('common.retired')}</Tag>}
                </label>
              );
            })}
          </div>
        </fieldset>
      )}
    </div>
  );
}
