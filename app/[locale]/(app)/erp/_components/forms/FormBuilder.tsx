'use client';

import { useEffect, useId, useMemo, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { ArrowDown, ArrowUp, GripVertical, Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Card, CardContent } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { FormSection } from '@/components/FormSection';
import { LinkPending } from '@/components/LinkPending';
import { erpAccess, saveForm, setFormAccess } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { defaultValues, moveItem } from '@/lib/erp/forms';
import { erpLabel } from '@/lib/erp/format';
import type { AccessRow, ErpField, ErpForm, ErpFormDef, FormItem, FormKind, Person } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { cn } from '@/lib/utils';
import { useViewAs } from '../../../_components/ViewAsContext';
import { PageHeader } from '../../../_components/PageHeader';
import { useErpBoot } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';
import { FormFields } from './FormFields';

type FieldItem = Extract<FormItem, { t: 'field' }>;
const SYSTEM_TYPES: ErpField['type'][] = ['lookup', 'rollup', 'formula', 'auto_number', 'created_at', 'created_by', 'updated_at', 'updated_by'];
const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';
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

  useEffect(() => {
    let live = true;
    void erpAccess(initial.table_id).then((r) => { if (live) setRoleRows(r.ok ? r.data : []); });
    return () => { live = false; };
  }, [initial.table_id]);

  const fields = initial.fields;
  const fieldOf = (id: string) => fields.find((f) => f.id === id);
  const used = new Set(items.flatMap((it) => (it.t === 'field' ? [it.field_id] : [])));
  const addable = fields.filter((f) => f.active && !used.has(f.id)).sort((a, b) => a.position - b.position);
  const inputs = addable.filter((f) => !SYSTEM_TYPES.includes(f.type));
  const system = addable.filter((f) => SYSTEM_TYPES.includes(f.type));

  const patch = (i: number, p: Partial<FieldItem> | { text_fa?: string; text_en?: string }) =>
    setItems((cur) => cur.map((it, k) => (k === i ? ({ ...it, ...p } as FormItem) : it)));
  const move = (from: number, to: number) => setItems((cur) => moveItem(cur, from, to));
  const addField = (f: ErpField) => setItems((cur) => [...cur, { t: 'field', field_id: f.id, required: false }]);
  // Every input field not on the form yet, in table order; automatic / computed fields stay out.
  const addAll = () => setItems((cur) => [...cur, ...inputs.map((f): FormItem => ({ t: 'field', field_id: f.id, required: false }))]);

  // The preview shows what is being edited, not what was last saved.
  const preview: ErpForm = useMemo(
    () => ({ ...initial, ...def, kind, items, name_fa: nameFa.trim() || null, name_en: nameEn }),
    [initial, def, kind, items, nameFa, nameEn],
  );

  // Roles with ERP and Form level, plus any already chosen (marked when they lost Form access).
  const candidates = (roleRows ?? []).filter((r) => (r.erp && r.level === 'form') || roleIds.includes(r.role_id));

  const previewValues = useMemo(() => defaultValues(preview, true), [preview]);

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
      }
      return {
        t: 'field', field_id: it.field_id, required: !!it.required && !(f && cannotRequire(f)),
        ...(it.label_fa?.trim() ? { label_fa: it.label_fa.trim() } : {}),
        ...(it.label_en?.trim() ? { label_en: it.label_en.trim() } : {}),
        ...(it.help_fa?.trim() ? { help_fa: it.help_fa.trim() } : {}),
        ...(it.help_en?.trim() ? { help_en: it.help_en.trim() } : {}),
        ...(it.new_form ? { new_form: it.new_form } : {}),
      };
    });
    if (Object.keys(errs).length) { setItemErrors(errs); return; }
    setPending(true);
    const r = await saveForm({
      id: def.id, name_fa: nameF, name_en: nameE, intro_fa: introFa.trim() || null,
      intro_en: introEn.trim() || null, kind, items: clean,
    });
    let accessSaved = true;
    if (r.ok && (restricted !== accessBase.restricted || !sameIds(roleIds, accessBase.roles))) {
      const a = await setFormAccess(def.id, restricted, roleIds);
      if (a.ok) setAccessBase({ restricted, roles: roleIds });
      else { accessSaved = false; setAlert(erpErrorText(t, a, preview.fields, locale)); }
    }
    setPending(false);
    if (r.ok) {
      setDef(r.data);
      setNameFa(r.data.name_fa ?? '');
      setNameEn(r.data.name_en);
      setKind(r.data.kind);
      setIntroFa(r.data.intro_fa ?? '');
      setIntroEn(r.data.intro_en ?? '');
      setItems(r.data.items);
      router.refresh();
      // The role limit did not save: the alert stays in view, not behind "Form saved".
      if (accessSaved) setSavedOpen(true);
      return;
    }
    if (r.reason === 'name_taken') setNameError(t('forms.nameTaken'));
    else if (r.reason === 'bad_item' && r.field_id) setItemErrors({ [r.field_id]: t('errors.bad_item') });
    else setAlert(erpErrorText(t, r, preview.fields, locale));
  }

  return (
    <div className="flex flex-col">
      <PageHeader
        title={t('forms.builderTitle', { name: erpLabel(def, locale) })}
        action={
          <Button asChild variant="outline" className="max-md:h-11">
            <Link href={`/${rawLocale}/erp/t/${initial.table_id}`} className="relative">
              {t('forms.backToTable')}
              <LinkPending />
            </Link>
          </Button>
        }
      />

      <FormSection title={t('forms.title')}>
        <Card>
          <CardContent className="grid gap-4">
            <div className="grid gap-1.5">
              <label htmlFor={`${uid}-en`} className="text-sm font-medium">{t('common.nameEn')} <span aria-hidden className="text-destructive">*</span></label>
              <Input id={`${uid}-en`} dir="ltr" value={nameEn} onChange={(e) => setNameEn(e.target.value)} required aria-required className={FIELD_W.name}
                aria-invalid={nameError ? true : undefined} aria-describedby={nameError ? `${uid}-name-err` : undefined} />
              {nameError && <p id={`${uid}-name-err`} role="alert" className="text-sm text-destructive">{nameError}</p>}
            </div>
            <div className="grid gap-1.5">
              <label htmlFor={`${uid}-fa`} className="text-sm font-medium">{t('common.nameFa')}</label>
              <Input id={`${uid}-fa`} value={nameFa} onChange={(e) => setNameFa(e.target.value)} className={FIELD_W.name} />
            </div>
            <fieldset className="grid gap-1.5">
              <legend className="mb-1 text-sm font-medium">{t('forms.title')}</legend>
              {(['create', 'update'] as const).map((k) => (
                <label key={k} className="flex min-h-9 items-center gap-2 text-sm">
                  <input type="radio" name={`${uid}-kind`} className="size-4 accent-primary" checked={kind === k} onChange={() => setKind(k)} />
                  {k === 'create' ? t('forms.kindCreate') : t('forms.kindUpdate')}
                </label>
              ))}
            </fieldset>
            <div className="grid gap-1.5">
              <label htmlFor={`${uid}-ifa`} className="text-sm font-medium">{t('forms.intro')} ({t('common.nameFa')})</label>
              <Textarea id={`${uid}-ifa`} value={introFa} maxLength={2000} onChange={(e) => setIntroFa(e.target.value)} className={FIELD_W.notes} />
            </div>
            <div className="grid gap-1.5">
              <label htmlFor={`${uid}-ien`} className="text-sm font-medium">{t('forms.intro')} ({t('common.nameEn')})</label>
              <Textarea id={`${uid}-ien`} dir="ltr" value={introEn} maxLength={2000} onChange={(e) => setIntroEn(e.target.value)} className={FIELD_W.notes} />
            </div>
          </CardContent>
        </Card>
      </FormSection>

      <FormSection title={t('forms.whoTitle')}>
        <Card>
          <CardContent className="grid gap-3">
            <fieldset className="grid gap-1.5" disabled={!!viewAs}>
              <legend className="sr-only">{t('forms.whoTitle')}</legend>
              {([false, true] as const).map((v) => (
                <label key={String(v)} className="flex min-h-9 items-center gap-2 text-sm">
                  <input type="radio" name={`${uid}-who`} className="size-4 accent-primary" checked={restricted === v}
                    onChange={() => setRestricted(v)} />
                  {t(v ? 'forms.whoRoles' : 'forms.whoAll')}
                </label>
              ))}
            </fieldset>
            {restricted && (
              <div className="grid gap-1.5 ps-6">
                {candidates.length === 0 && roleRows !== null && <p className="text-sm text-muted-foreground">{t('forms.whoNoRoles')}</p>}
                {candidates.map((r) => (
                  <label key={r.role_id} className="flex min-h-9 items-center gap-2 text-sm">
                    <input type="checkbox" className="size-4 accent-primary" disabled={!!viewAs} checked={roleIds.includes(r.role_id)}
                      onChange={(e) => setRoleIds((cur) => (e.target.checked ? [...cur, r.role_id] : cur.filter((x) => x !== r.role_id)))} />
                    {r.erp && r.level === 'form' ? r.name : t('forms.whoLost', { role: r.name })}
                  </label>
                ))}
                {roleIds.length === 0 && <p role="status" className="text-sm text-destructive">{t('forms.whoNone')}</p>}
              </div>
            )}
            <p className="text-xs text-muted-foreground">{t('forms.whoEditNote')}</p>
          </CardContent>
        </Card>
      </FormSection>

      <FormSection title={t('forms.addField')}>
        <div className="grid gap-6 lg:grid-cols-2">
          <div className="grid content-start gap-3">
            {!viewAs && (
              <div className="flex flex-wrap gap-2">
                <DropdownMenu.Root>
                  <DropdownMenu.Trigger asChild>
                    <Button type="button" variant="outline" disabled={addable.length === 0} className="max-md:h-11">
                      <Plus aria-hidden="true" />
                      {t('forms.addField')}
                    </Button>
                  </DropdownMenu.Trigger>
                  <DropdownMenu.Portal>
                    <DropdownMenu.Content align="start" sideOffset={4}
                      className="z-50 max-h-80 min-w-52 overflow-y-auto rounded-lg border bg-popover p-1 text-popover-foreground">
                      {[[t('forms.inputs'), inputs], [t('forms.readOnly'), system]].map(([title, list]) =>
                        (list as ErpField[]).length === 0 ? null : (
                          <DropdownMenu.Group key={title as string}>
                            <DropdownMenu.Label className="px-3 py-1 text-xs text-muted-foreground">{title as string}</DropdownMenu.Label>
                            {(list as ErpField[]).map((f) => (
                              <DropdownMenu.Item key={f.id} className={menuItem} onSelect={() => addField(f)}>
                                {erpLabel(f, locale)}
                              </DropdownMenu.Item>
                            ))}
                          </DropdownMenu.Group>
                        ))}
                    </DropdownMenu.Content>
                  </DropdownMenu.Portal>
                </DropdownMenu.Root>
                <Button type="button" variant="outline" disabled={inputs.length === 0} onClick={addAll} className="max-md:h-11">
                  <Plus aria-hidden="true" />
                  {t('forms.addAll')}
                </Button>
                <Button type="button" variant="outline" className="max-md:h-11"
                  onClick={() => setItems((cur) => [...cur, { t: 'heading', id: newId(), text_fa: '' }])}>
                  <Plus aria-hidden="true" />
                  {t('forms.addHeading')}
                </Button>
              </div>
            )}
            {items.length === 0 && <p className="max-w-prose text-sm text-muted-foreground">{t('forms.noItems')}</p>}
            <ol className="grid gap-3">
              {items.map((it, i) => {
                const key = itemKey(it);
                const f = it.t === 'field' ? fieldOf(it.field_id) : undefined;
                const err = itemErrors[key];
                const id = `${uid}-${key}`;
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
                    className={cn('grid gap-3 rounded-md border border-border p-3', dragFrom === i && 'opacity-50')}
                  >
                    <div className="flex items-center gap-2">
                      {!viewAs && <GripVertical className="size-4 shrink-0 cursor-grab text-muted-foreground" aria-hidden="true" />}
                      <span className="min-w-0 flex-1 truncate text-sm font-medium">
                        {it.t === 'heading' ? t('forms.headingText') : f ? erpLabel(f, locale) : '—'}
                        {f && !f.active && <span className="ms-2 rounded-sm bg-secondary px-1.5 py-0.5 text-xs font-normal">{t('common.retired')}</span>}
                      </span>
                      {!viewAs && (
                        <>
                          <Button type="button" variant="ghost" size="icon" disabled={i === 0} className="max-md:size-11"
                            aria-label={t('build.moveUp')} onClick={() => move(i, i - 1)}><ArrowUp aria-hidden="true" /></Button>
                          <Button type="button" variant="ghost" size="icon" disabled={i === items.length - 1} className="max-md:size-11"
                            aria-label={t('build.moveDown')} onClick={() => move(i, i + 1)}><ArrowDown aria-hidden="true" /></Button>
                          <Button type="button" variant="ghost" size="icon" className="max-md:size-11" aria-label={t('forms.remove')}
                            onClick={() => setItems((cur) => cur.filter((_, k) => k !== i))}><X aria-hidden="true" /></Button>
                        </>
                      )}
                    </div>
                    {it.t === 'heading' ? (
                      <div className="grid gap-2 sm:grid-cols-2">
                        <Input aria-label={`${t('forms.headingText')} (${t('common.nameFa')})`} placeholder={t('forms.phHeadingFa')} value={it.text_fa}
                          onChange={(e) => patch(i, { text_fa: e.target.value })} aria-invalid={err ? true : undefined} />
                        <Input dir="ltr" aria-label={`${t('forms.headingText')} (${t('common.nameEn')})`} placeholder={t('forms.phHeadingEn')} value={it.text_en ?? ''}
                          onChange={(e) => patch(i, { text_en: e.target.value })} />
                      </div>
                    ) : (
                      <>
                        <div className="grid gap-2 sm:grid-cols-2">
                          <Input aria-label={`${t('forms.label')} (${t('common.nameFa')})`} placeholder={f?.name_fa || t('forms.phLabelFa')} value={it.label_fa ?? ''}
                            onChange={(e) => patch(i, { label_fa: e.target.value })} aria-invalid={err ? true : undefined} />
                          <Input dir="ltr" aria-label={`${t('forms.label')} (${t('common.nameEn')})`} placeholder={f?.name_en || t('forms.phLabelEn')} value={it.label_en ?? ''}
                            onChange={(e) => patch(i, { label_en: e.target.value })} />
                          <Textarea aria-label={`${t('forms.help')} (${t('common.nameFa')})`} rows={2} placeholder={t('forms.phHelpFa')} value={it.help_fa ?? ''}
                            onChange={(e) => patch(i, { help_fa: e.target.value })} />
                          <Textarea dir="ltr" aria-label={`${t('forms.help')} (${t('common.nameEn')})`} rows={2} placeholder={t('forms.phHelpEn')} value={it.help_en ?? ''}
                            onChange={(e) => patch(i, { help_en: e.target.value })} />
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
                        {f?.type === 'link' && (() => {
                          const formName = (x: { name_fa: string | null; name_en: string }) => erpLabel(x, locale);
                          const options = boot.forms.filter((x) => x.kind === 'create' && x.active && x.table_id === f.config?.target_table_id);
                          const stale = it.new_form && !options.some((x) => x.id === it.new_form)
                            ? boot.forms.find((x) => x.id === it.new_form) : undefined;
                          return (
                            <label className="grid gap-1 text-sm">
                              {t('forms.newRowsUse')}
                              <select
                                value={it.new_form ?? ''}
                                disabled={!!viewAs}
                                onChange={(e) => patch(i, { new_form: e.target.value || undefined })}
                                className={cn('h-9 rounded-md border border-input bg-background px-2 text-sm max-md:h-11', FIELD_W.shortSelect)}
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
                    {err && <p role="alert" className="text-sm text-destructive">{err}</p>}
                  </li>
                );
              })}
            </ol>
          </div>

          <div className="min-w-0">
            <h2 className="mb-3 text-base font-semibold">{t('forms.preview')}</h2>
            <div className="rounded-md border border-border p-4">
              {(locale === 'en' ? introEn || introFa : introFa) && (
                <p className="mb-4 max-w-prose whitespace-pre-wrap text-sm text-muted-foreground">{locale === 'en' ? introEn || introFa : introFa}</p>
              )}
              <FormFields form={preview} values={previewValues} onChange={() => {}} errors={{}} canAssign people={people}
                onPeople={(p) => setPeople((x) => ({ ...x, ...p }))} preview />
            </div>
          </div>
        </div>
      </FormSection>

      {!viewAs && (
        <div className="flex flex-col gap-2 border-t border-border pt-4">
          {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
          <div>
            <Button type="button" pending={pending} onClick={() => void save()} className="max-md:h-11">{t('common.save')}</Button>
          </div>
        </div>
      )}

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
