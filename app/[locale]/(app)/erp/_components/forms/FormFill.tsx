'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { ChevronLeft } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { FormSkeleton } from '@/components/Skeletons';
import { erpRow, erpSeen, loadForm, submitForm } from '@/lib/actions/erp';
import { runWithConfirm, skippedLines } from '@/lib/erp/confirm';
import { parseNames } from '@/lib/erp/names';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { cellOf, displayCell, erpLabel } from '@/lib/erp/format';
import { cellErrorText } from '@/lib/erp/fieldForm';
import { linkRefLabel } from '@/lib/erp/links';
import {
  changedCells, createCells, defaultValues, itemLabel, missingRequired, rebaseValues, rowValues, visibleItems, type FormValues,
} from '@/lib/erp/forms';
import {
  DRAFT_ERROR, draftHasEntries, draftLabel, draftMissing, dropUnlinkedDrafts, errorTarget, newRowsPayload, withoutDrafts,
  type NewRowDraft,
} from '@/lib/erp/subforms';
import type {
  CellValue, ConflictItem, CreatedRow, ErpError, ErpField, ErpForm, ErpReason, ErpRow, LinkValue, NameItem, NewRowResult, Person,
  RowDetail, SkippedRows, SubmitResult,
} from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useAutomationConfirm } from '../AutomationConfirm';
import { useErpBoot } from '../ErpBootContext';
import { FormFields } from './FormFields';
import { FormRowPicker } from './FormRowPicker';

type Saved = {
  row: ErpRow; people: Record<string, Person>; changed: string[] | null; newRows: NewRowResult[]; created: CreatedRow[]; updated: CreatedRow[];
  skipped: SkippedRows[];
};

/** Name list values leave the form trimmed, blank boxes dropped; no box with text = no value. */
function namesParsed(f: ErpForm, values: FormValues): FormValues {
  let out = values;
  for (const fld of f.fields) {
    if (fld.type !== 'names' || !Array.isArray(values[fld.id])) continue;
    const p = parseNames(values[fld.id] as NameItem[]);
    if (p.ok) out = { ...out, [fld.id]: p.value };
  }
  return out;
}

/** The fill page of a form: create (one new row) or update (one existing row). */
export function FormFill({ form: initial, rowId }: { form: ErpForm; rowId: string | null }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'en' ? 'en' : 'fa';
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const ask = useAutomationConfirm();
  const isUpdate = initial.kind === 'update';

  const [form, setForm] = useState(initial);
  const canAssign = boot.caps.build || form.table.access === 'edit';
  const [detail, setDetail] = useState<RowDetail | null>(null);
  const [rowState, setRowState] = useState<'loading' | 'ready' | 'missing' | 'failed'>(isUpdate && rowId ? 'loading' : 'ready');
  const [before, setBefore] = useState<FormValues>({});
  const [values, setValues] = useState<FormValues>(() => (isUpdate ? {} : defaultValues(initial, boot.caps.build || initial.table.access === 'edit')));
  const [people, setPeople] = useState<Record<string, Person>>({});
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [conflicts, setConflicts] = useState<Record<string, ConflictItem>>({});
  const [changedBanner, setChangedBanner] = useState(false);
  const [alertText, setAlertText] = useState<string | null>(null);
  const [note, setNote] = useState(false);
  const [pending, setPending] = useState(false);
  const [saved, setSaved] = useState<Saved | null>(null);
  const [drafts, setDrafts] = useState<NewRowDraft[]>([]);
  const [openDraft, setOpenDraft] = useState<string | null>(null);
  const [draftErrors, setDraftErrors] = useState<Record<string, Record<string, string>>>({});
  const parseErrs = useRef(new Set<string>());
  const draftParseErrs = useRef(new Set<string>()); // `${draftId}:${fieldId}`
  const attempt = useRef({ rowId: newId(), op: newId() });
  const root = useRef<HTMLFormElement>(null);

  const applyRow = useCallback((d: RowDetail, f: ErpForm, keep?: FormValues) => {
    const b = rowValues(f, d.row);
    setDetail(d);
    setBefore(b);
    setValues(keep ? { ...b, ...keep } : b);
    setPeople(d.people);
  }, []);

  // Load the row once per row id. `initial` is read through a ref: a new props object (router refresh)
  // must not reload the row and wipe what the person already picked.
  const initialRef = useRef(initial);
  useEffect(() => {
    if (!isUpdate || !rowId) return;
    let live = true;
    void erpRow(rowId).then((r) => {
      if (!live) return;
      // A row of another table can't be updated with this form (SQL refuses it): treat it as missing.
      if (r.ok && r.data.table.id !== initialRef.current.table.id) setRowState('missing');
      else if (r.ok) {
        applyRow(r.data, initialRef.current);
        setRowState('ready');
        // Opening the row is what "seen" means; View as would be refused (read-only transaction).
        if (!viewAs) void erpSeen(rowId).catch(() => {});
      }
      else setRowState(r.code === 'not_found' ? 'missing' : 'failed');
    });
    return () => { live = false; };
  }, [isUpdate, rowId, applyRow, viewAs]);

  const focusFirstError = () => {
    requestAnimationFrame(() => root.current?.querySelector<HTMLElement>('[aria-invalid="true"]')?.focus());
  };

  const parseText = (f: ErpField | undefined, reason: ErpReason): string =>
    f ? cellErrorText(t, reason, f, locale) : t(`errors.${reason}`);

  const onChange = (fid: string, value: CellValue | null, parseError: ErpReason | null) => {
    setValues((v) => ({ ...v, [fid]: value }));
    setNote(false);
    if (parseError) {
      parseErrs.current.add(fid);
      setErrors((e) => ({ ...e, [fid]: parseText(form.fields.find((f) => f.id === fid), parseError) }));
    } else {
      parseErrs.current.delete(fid);
      setErrors((e) => { if (!(fid in e)) return e; const n = { ...e }; delete n[fid]; return n; });
    }
  };

  const onDraftChange = (did: string, fid: string, value: CellValue | null, parseError: ErpReason | null) => {
    setDrafts((cur) => cur.map((d) => (d.id === did ? { ...d, values: { ...d.values, [fid]: value } } : d)));
    setNote(false);
    const k = `${did}:${fid}`;
    if (parseError) {
      draftParseErrs.current.add(k);
      setDraftErrors((e) => ({
        ...e,
        [did]: { ...e[did], [fid]: parseText(form.subforms?.[drafts.find((d) => d.id === did)?.formId ?? '']?.fields.find((f) => f.id === fid), parseError) },
      }));
    } else {
      draftParseErrs.current.delete(k);
      setDraftErrors((e) => {
        if (!e[did] || !(fid in e[did] || DRAFT_ERROR in e[did])) return e;
        const n = { ...e[did] }; delete n[fid]; delete n[DRAFT_ERROR];
        return { ...e, [did]: n };
      });
    }
  };

  // Drafts and the parent value change together (a link chip added or dropped).
  const onDrafts = (next: NewRowDraft[], vals: FormValues) => {
    const alive = new Set(next.map((d) => d.id));
    for (const k of [...draftParseErrs.current]) if (!alive.has(k.split(':')[0])) draftParseErrs.current.delete(k);
    setDrafts(next);
    setValues(vals);
    setNote(false);
    setOpenDraft((o) => (o && alive.has(o) ? o : null));
    setDraftErrors((e) => Object.fromEntries(Object.entries(e).filter(([k]) => alive.has(k))));
  };

  /** Nothing typed or picked in it yet; an entry that does not parse counts as typed. */
  const isBlankDraft = (d: NewRowDraft): boolean =>
    !draftHasEntries(d, form.subforms?.[d.formId]) && ![...draftParseErrs.current].some((k) => k.startsWith(`${d.id}:`));

  /** Messages for one draft: missing required fields and unparsable entries. */
  const checkDraft = (d: NewRowDraft): Record<string, string> => {
    const sub = form.subforms?.[d.formId];
    const e: Record<string, string> = {};
    if (sub) for (const m of draftMissing(sub, d)) e[m] = t('errors.required');
    for (const k of draftParseErrs.current) {
      const [did, fid] = k.split(':');
      if (did === d.id) e[fid] = draftErrors[did]?.[fid] ?? t('errors.bad_value');
    }
    return e;
  };

  const onDraftDone = (did: string): boolean => {
    const d = drafts.find((x) => x.id === did);
    if (!d) return true;
    const e = checkDraft(d);
    if (Object.keys(e).length === 0 && isBlankDraft(d)) e[DRAFT_ERROR] = t('forms.newEmpty');
    if (Object.keys(e).length > 0) {
      setDraftErrors((cur) => ({ ...cur, [did]: e }));
      focusFirstError();
      return false;
    }
    setDrafts((cur) => cur.map((x) => (x.id === did ? { ...x, done: true } : x)));
    setOpenDraft(null);
    return true;
  };

  const reloadRow = async (): Promise<RowDetail | null> => {
    if (!rowId) return null;
    const r = await erpRow(rowId);
    return r.ok ? r.data : null;
  };

  const fail = (r: ErpError) => {
    const { newRow } = errorTarget(r);
    const bad = newRow ? drafts.find((d) => d.id === newRow) : undefined;
    if (bad && r.code !== 'conflict' && r.reason !== 'form') {
      const sub = form.subforms?.[bad.formId];
      const inChild = (fid: string | undefined) => !!fid && !!sub?.fields.some((f) => f.id === fid);
      const e: Record<string, string> = {};
      let toAlert: string | null = null;
      if (r.reason === 'required') for (const n of r.names ?? []) e[n] = t('errors.required');
      else if (inChild(r.field_id)) e[r.field_id!] = erpErrorText(t, r, sub?.fields, locale);
      else toAlert = erpErrorText(t, r, form.fields, locale);
      setOpenDraft(bad.id);
      setDraftErrors({ [bad.id]: e });
      setErrors({ [bad.fieldId]: t('forms.checkNewRow', { name: (sub && draftLabel(sub, bad)) || t('forms.newUnnamed') }) });
      if (toAlert) setAlertText(toAlert);
      focusFirstError();
      return;
    }
    if (r.code === 'invalid' && r.reason === 'required') {
      const e: Record<string, string> = {};
      for (const n of r.names ?? []) e[n] = t('errors.required');
      setErrors(e);
      focusFirstError();
    } else if (r.code === 'invalid' && r.field_id && !visibleItems(form).some((it) => it.t === 'field' && it.field_id === r.field_id)) {
      // A field the person cannot see (not on this form): the message goes to the alert, not under nothing.
      setAlertText(erpErrorText(t, r, form.fields, locale));
    } else if (r.code === 'invalid' && r.field_id) {
      setErrors({ [r.field_id]: erpErrorText(t, r, form.fields, locale) });
      focusFirstError();
    } else if (r.code === 'forbidden' && r.field_id) {
      setErrors({ [r.field_id]: erpErrorText(t, r, form.fields, locale) });
      focusFirstError();
    } else if (r.code === 'conflict' && r.reason === 'cell') {
      const c: Record<string, ConflictItem> = {};
      for (const x of r.conflicts ?? []) c[x.field_id] = x;
      setConflicts(c);
    } else if (r.code === 'conflict' && (r.reason === 'form' || r.reason === 'schema')) {
      setChangedBanner(true);
    } else if (r.reason === 'busy') {
      setAlertText(t('errors.busy'));
    } else setAlertText(erpErrorText(t, r, form.fields, locale));
  };

  const submit = async (d: RowDetail | null = detail, entered: FormValues = values, base: FormValues = before) => {
    if (viewAs || pending) return;
    setAlertText(null);
    setNote(false);
    // A sub-form opened and left empty is ignored: it is not sent and does not fill a required link.
    const vals = namesParsed(form, withoutDrafts(entered, drafts.filter(isBlankDraft)));
    // The main form and its sub-form are checked together, so every message shows at once.
    const missing = missingRequired(form, vals);
    const bad = drafts
      .filter((x) => Array.isArray(vals[x.fieldId]) && (vals[x.fieldId] as string[]).includes(x.id) && !!form.subforms?.[x.formId])
      .map((x) => ({ id: x.id, e: checkDraft(x) }))
      .find((x) => Object.keys(x.e).length > 0);
    if (missing.length > 0 || parseErrs.current.size > 0 || bad) {
      setErrors((cur) => ({
        ...Object.fromEntries(Object.entries(cur).filter(([k]) => parseErrs.current.has(k))),
        ...Object.fromEntries(missing.filter((m) => !parseErrs.current.has(m)).map((m) => [m, t('errors.required')])),
      }));
      setDraftErrors(bad ? { [bad.id]: bad.e } : {});
      if (bad) setOpenDraft(bad.id);
      focusFirstError();
      return;
    }
    const cells = isUpdate ? changedCells(form, base, vals, canAssign) : createCells(form, vals, canAssign);
    if (isUpdate && Object.keys(cells).length === 0) { setNote(true); return; }
    if (isUpdate && !d) return;
    setPending(true);
    let r: Awaited<ReturnType<typeof runWithConfirm<SubmitResult>>>;
    try {
      const newRows = newRowsPayload(form, vals, drafts.map((x) => {
        const sub = form.subforms?.[x.formId];
        return sub ? { ...x, values: namesParsed(sub, x.values) } : x;
      }), boot.caps.build);
      // The same attempt (row id + op) goes out again after a Cancel or a repeated plan: the database sees one save.
      r = await runWithConfirm((confirm) => submitForm({
        formId: form.id, formVersion: form.version, schemaVersion: form.table.schema_version, cells,
        rowId: isUpdate ? d!.row.id : attempt.current.rowId,
        baseVersion: isUpdate ? d!.row.version : null,
        clientOp: attempt.current.op,
        newRows, confirm,
      }), ask);
    } catch {
      // The request never came back (network): keep this attempt's row id and op so a retry is idempotent.
      setPending(false);
      setAlertText(t('errors.unknown'));
      return;
    }
    setPending(false);
    // Cancel: the form stays open with everything typed, no message, and the next Submit repeats this attempt.
    if (!r.ok && r.code === 'cancelled') return;
    if (r.ok) {
      setSaved({
        row: r.data, people: isUpdate ? people : {}, changed: isUpdate ? Object.keys(cells) : null,
        newRows: r.data.new_rows ?? [], created: r.data.created ?? [], updated: r.data.updated ?? [], skipped: r.data.skipped ?? [],
      });
      attempt.current = { rowId: newId(), op: newId() };
      return;
    }
    if (r.code !== 'unknown' && r.code !== 'confirm') attempt.current = { rowId: attempt.current.rowId, op: newId() };
    if (!isUpdate && r.code !== 'unknown' && r.code !== 'confirm') attempt.current = { rowId: newId(), op: newId() };
    fail(r);
  };

  const keepTheirs = async (fid: string) => {
    const d = await reloadRow();
    if (!d) return;
    const b = rowValues(form, d.row);
    setDetail(d);
    setBefore(b);
    setPeople(d.people);
    // Only the person's own edits survive the reload; untouched fields take the fresh row's values.
    setValues({ ...rebaseValues(before, values, b), [fid]: b[fid] ?? null });
    // New rows typed into this link field are gone with the person's value.
    const kept = dropUnlinkedDrafts(drafts, fid, Array.isArray(b[fid]) ? (b[fid] as string[]) : []);
    setDrafts(kept);
    setOpenDraft((o) => (o && kept.some((x) => x.id === o) ? o : null));
    setConflicts((c) => { const n = { ...c }; delete n[fid]; return n; });
  };

  const applyMine = async (fid: string) => {
    const d = await reloadRow();
    if (!d) return;
    const b = rowValues(form, d.row);
    const vals = rebaseValues(before, values, b);
    setDetail(d);
    setBefore(b);
    setValues(vals);
    setPeople(d.people);
    setConflicts((c) => { const n = { ...c }; delete n[fid]; return n; });
    await submit(d, vals, b);
  };

  const reloadForm = async () => {
    const r = await loadForm(form.id);
    if (!r.ok) { setAlertText(erpErrorText(t, r)); return; }
    const f = r.data;
    const visible = new Set(visibleItems(f).flatMap((it) => (it.t === 'field' ? [it.field_id] : [])));
    // Update forms keep only the person's edits (the row is reloaded below); create forms keep every entry.
    const mine = isUpdate ? rebaseValues(before, values, {}) : values;
    const sf = f.subforms ?? {};
    const lostIds = new Set(drafts.filter((d) => !sf[d.formId] || !visible.has(d.fieldId)).map((d) => d.id));
    const keep = Object.fromEntries(
      Object.entries(mine).filter(([k]) => visible.has(k)).map(([k, v]) => [k, Array.isArray(v) && lostIds.size
        ? (v as string[]).filter((x) => !lostIds.has(x)) : v]),
    );
    // A draft survives while its child form still ships; its entries are cut to the child form's visible fields.
    const keptDrafts = drafts.filter((d) => !lostIds.has(d.id)).map((d) => {
      const show = new Set(visibleItems(sf[d.formId]).flatMap((it) => (it.t === 'field' ? [it.field_id] : [])));
      // The kept entries go over the new child form's defaults; a kept null stays cleared.
      const childDefaults = defaultValues(sf[d.formId], boot.caps.build || sf[d.formId].table.access === 'edit');
      return { ...d, values: { ...childDefaults, ...Object.fromEntries(Object.entries(d.values).filter(([k]) => show.has(k))) } };
    });
    draftParseErrs.current.clear();
    setDrafts(keptDrafts);
    setDraftErrors({});
    setOpenDraft((o) => (o && keptDrafts.some((d) => d.id === o) ? o : null));
    setForm(f);
    setChangedBanner(false);
    setErrors({});
    setConflicts({});
    if (isUpdate) {
      const d = await reloadRow();
      if (d) applyRow(d, f, keep);
    } else setValues({ ...defaultValues(f, boot.caps.build || f.table.access === 'edit'), ...keep });
  };

  const fillAgain = () => {
    setValues(defaultValues(form, canAssign));
    setDrafts([]);
    setOpenDraft(null);
    setDraftErrors({});
    draftParseErrs.current.clear();
    setErrors({});
    setConflicts({});
    setAlertText(null);
    parseErrs.current.clear();
    attempt.current = { rowId: newId(), op: newId() };
    setSaved(null);
  };

  const name = erpLabel(form, locale);
  const intro = locale === 'en' ? form.intro_en || form.intro_fa : form.intro_fa;
  const btn = 'max-md:h-11 max-md:w-full';
  const linkBtn = 'relative inline-flex h-9 items-center justify-center gap-2 rounded-md border border-input bg-background px-4 text-sm font-medium outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-11';
  const listHref = `/${rawLocale}/erp/f/${form.id}`;

  let body: React.ReactNode;
  if (saved) {
    const row = saved.row;
    const primary = form.fields.find((f) => f.id === form.table.primary_field_id);
    const ctx = { locale, people: { ...people, ...saved.people }, currencies: boot.currencies, places: boot.places, cells: row.cells } as const;
    const show = (f: ErpField) => {
      if (f.type === 'link') {
        const v = row.computed?.[f.id] as LinkValue | undefined;
        return v && typeof v === 'object' && 'rows' in v ? String(v.total) : '';
      }
      return displayCell(f, cellOf(f, row), ctx);
    };
    const title = primary ? displayCell(primary, row.cells[primary.id], ctx) : '';
    body = (
      <div className="grid max-w-prose gap-4" role="status">
        <h2 className="text-lg font-semibold">{t('forms.saved')}</h2>
        {saved.changed === null ? (
          <p className="text-sm">{title || (row.auto_no != null ? `#${row.auto_no}` : t('row.untitled'))}</p>
        ) : (
          <dl className="grid gap-2 text-sm">
            {visibleItems(form).flatMap((it) => {
              if (it.t !== 'field' || !saved.changed!.includes(it.field_id)) return [];
              const f = form.fields.find((x) => x.id === it.field_id);
              if (!f) return [];
              return [(
                <div key={f.id} className="grid gap-0.5">
                  <dt className="text-muted-foreground">{itemLabel(it, f, locale)}</dt>
                  <dd className="break-words">{show(f) || '—'}</dd>
                </div>
              )];
            })}
          </dl>
        )}
        {saved.newRows.length > 0 && (
          <p className="text-sm">
            {t('forms.alsoAdded', {
              names: saved.newRows.map((n) => {
                const tbl = form.linked[n.table_id];
                const prim = tbl?.fields.find((f) => f.id === tbl.primary_field_id);
                const label = linkRefLabel({ id: n.id, p: n.p, auto_no: n.auto_no }, prim, ctx);
                const tname = tbl ? erpLabel(tbl, locale) : '';
                return `${label || t('forms.newUnnamed')}${tname ? ` (${tname})` : ''}`;
              }).join(locale === 'en' ? ', ' : '، '),
            })}
          </p>
        )}
        {skippedLines(t, saved.skipped, locale).map((x) => <p key={x} className="text-sm">{x}</p>)}
        {([['auto.updated', saved.updated], ['auto.created', saved.created]] as const).map(([key, list]) => list.length > 0 && (
          <div key={key} className="grid gap-1 text-sm">
            {[...new Set(list.map((c) => c.table_id))].map((tid) => {
              const tbl = boot.tables.find((x) => x.id === tid);
              return (
                <div key={tid}>
                  {tbl && <p>{t(key, { table: erpLabel(tbl, locale) })}</p>}
                  <ul className="ms-4 list-disc">
                    {list.filter((c) => c.table_id === tid).map((c) => {
                      const label = c.title.trim() || (c.auto_no !== null ? `#${c.auto_no}` : '—');
                      return (
                        <li key={c.id}>
                          {tbl
                            ? <Link href={`/${rawLocale}/erp/t/${tid}?row=${c.id}`} className="underline underline-offset-4">{label}</Link>
                            : label}
                        </li>
                      );
                    })}
                  </ul>
                </div>
              );
            })}
          </div>
        ))}
        <div className="flex flex-col gap-2 sm:flex-row">
          {saved.changed === null ? (
            <Button type="button" onClick={fillAgain} className={btn}>{t('forms.fillAgain')}</Button>
          ) : (
            <Link href={listHref} className={linkBtn}>{t('forms.backToList')}<LinkPending /></Link>
          )}
          <Link href={`/${rawLocale}/erp/t/${form.table.id}?row=${row.id}`} className={linkBtn}>
            {t('forms.viewRow')}<LinkPending />
          </Link>
        </div>
      </div>
    );
  } else if (isUpdate && !rowId) {
    body = <FormRowPicker form={form} />;
  } else if (rowState === 'loading') {
    body = <FormSkeleton />;
  } else if (rowState === 'missing' || rowState === 'failed') {
    body = (
      <div className="grid max-w-prose gap-3">
        <p role="alert" className="text-sm text-destructive">{t(rowState === 'missing' ? 'errors.not_found' : 'row.loadError')}</p>
        <Link href={listHref} className={`${linkBtn} justify-self-start`}>{t('forms.backToList')}<LinkPending /></Link>
      </div>
    );
  } else {
    body = (
      <form
        ref={root}
        noValidate
        onSubmit={(e) => { e.preventDefault(); void submit(); }}
        className="grid max-w-prose gap-5"
      >
        {viewAs && <p className="text-sm text-muted-foreground">{t('forms.viewAs')}</p>}
        {changedBanner && (
          <div role="alert" className="grid gap-2 text-sm">
            <p>{t('forms.changed')}</p>
            <Button type="button" variant="outline" onClick={() => void reloadForm()} className={`justify-self-start ${btn}`}>
              {t('forms.reload')}
            </Button>
          </div>
        )}
        <FormFields
          form={form}
          values={values}
          row={detail?.row ?? null}
          onChange={onChange}
          errors={errors}
          conflicts={conflicts}
          onKeepTheirs={(id) => void keepTheirs(id)}
          onUseMine={(id) => void applyMine(id)}
          canAssign={canAssign}
          people={people}
          onPeople={(p) => setPeople((cur) => ({ ...cur, ...p }))}
          readOnly={!!viewAs}
          drafts={drafts}
          onDrafts={onDrafts}
          onDraftChange={onDraftChange}
          onDraftDone={onDraftDone}
          isBlankDraft={isBlankDraft}
          draftErrors={draftErrors}
          openDraft={openDraft}
          onOpenDraft={setOpenDraft}
        />
        {note && <p className="text-sm text-muted-foreground">{t('forms.noChanges')}</p>}
        {alertText && <p role="alert" className="text-sm text-destructive">{alertText}</p>}
        {!viewAs && (
          <Button type="submit" pending={pending} className={`justify-self-start ${btn}`}>
            {t(isUpdate ? 'forms.saveChanges' : 'forms.submit')}
          </Button>
        )}
      </form>
    );
  }

  return (
    <div className="flex w-full flex-col gap-4">
      <div className="flex flex-wrap items-center gap-3">
        <Button asChild variant="outline" size="sm" className="max-md:h-11">
          <Link href={`/${rawLocale}/erp`} className="relative">
            <ChevronLeft className="size-4 rtl:rotate-180" aria-hidden="true" /> {t('forms.backToErp')}
            <LinkPending />
          </Link>
        </Button>
        <h1 className="text-xl font-bold tracking-tight">{name}</h1>
      </div>
      {intro && !saved && <p className="max-w-prose whitespace-pre-wrap text-sm text-muted-foreground">{intro}</p>}
      {body}
    </div>
  );
}
