'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { CircleCheck, ChevronRight } from 'lucide-react';
import { Tag } from '../ui/Tag';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { FormSkeleton } from '@/components/Skeletons';
import { erpRow, erpSeen, loadForm, submitForm } from '@/lib/actions/erp';
import { runWithConfirm, skippedLines } from '@/lib/erp/confirm';
import { parseNames } from '@/lib/erp/names';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { cellOf, displayCell, erpLabel, formatNumber } from '@/lib/erp/format';
import { cellErrorText } from '@/lib/erp/fieldForm';
import { linkRefLabel } from '@/lib/erp/links';
import {
  applyChange, applyClears, clearNames, markInvalid, rebase, startFill, submitClears, type FillState,
} from '@/lib/erp/formClear';
import {
  changedCells, createCells, hiddenIds, itemLabel, missingRequired, rowValues, sameValue, visibleItems, type FormValues,
} from '@/lib/erp/forms';
import {
  DRAFT_ERROR, draftFill, draftHasEntries, draftLabel, draftMissing, dropUnlinkedDrafts, errorTarget, fillDraft, newRowsPayload, withoutDrafts,
  type NewRowDraft,
} from '@/lib/erp/subforms';
import type {
  CellValue, ConflictItem, CreatedRow, ErpError, ErpField, ErpForm, ErpReason, ErpRow, LinkValue, NameItem, NewRowResult, Person,
  RowDetail, SkippedRows, SubmitResult,
} from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useAutomationConfirm } from '../AutomationConfirm';
import { useErpBoot, useRefreshRates } from '../ErpBootContext';
import { ConfirmDialog } from '../ui/ConfirmDialog';
import { FormFields } from './FormFields';
import { FormRowPicker } from './FormRowPicker';

type Saved = {
  /** Values before the save (update forms): "What changed" shows old → new. */
  old: FormValues;
  row: ErpRow; people: Record<string, Person>; changed: string[] | null; newRows: NewRowResult[]; created: CreatedRow[]; updated: CreatedRow[];
  skipped: SkippedRows[];
};

type Errors = Record<string, string>;
const without = <T,>(o: Record<string, T>, ids: Iterable<string>): Record<string, T> => {
  const drop = new Set(ids);
  return Object.keys(o).some((k) => drop.has(k)) ? Object.fromEntries(Object.entries(o).filter(([k]) => !drop.has(k))) : o;
};
const hasCurrency = (f: ErpForm): boolean =>
  f.fields.some((x) => x.type === 'currency') || Object.values(f.subforms ?? {}).some((x) => x.fields.some((y) => y.type === 'currency'));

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
  const tu = useTranslations('erp.formsUi');
  const rawLocale = useLocale();
  const locale = rawLocale === 'en' ? 'en' : 'fa';
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const ask = useAutomationConfirm();
  const isUpdate = initial.kind === 'update';

  const [form, setForm] = useState(initial);
  const [detail, setDetail] = useState<RowDetail | null>(null);
  const [rowState, setRowState] = useState<'loading' | 'ready' | 'missing' | 'failed'>(isUpdate && rowId ? 'loading' : 'ready');
  const mayAssign = (f: ErpForm) => boot.caps.build || f.table.access === 'edit';
  const [fill, setFill] = useState<FillState>(() => startFill(initial, isUpdate ? {} : null, mayAssign(initial)));
  const values = fill.values;
  const canAssign = mayAssign(form);
  /** The open yes / no question before fields are cleared. */
  const [question, setQuestion] = useState<{ title: string; yes: () => void } | null>(null);
  const [people, setPeople] = useState<Record<string, Person>>({});
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [conflicts, setConflicts] = useState<Record<string, ConflictItem>>({});
  /** What must be reloaded: the form itself, or the record under it. */
  const [changedBanner, setChangedBanner] = useState<'form' | 'record' | null>(null);
  const [dropped, setDropped] = useState<string | null>(null);
  const [alertText, setAlertText] = useState<string | null>(null);
  const [note, setNote] = useState(false);
  const [pending, setPending] = useState(false);
  const [saved, setSaved] = useState<Saved | null>(null);
  const [drafts, setDrafts] = useState<NewRowDraft[]>([]);
  const [openDraft, setOpenDraft] = useState<string | null>(null);
  const [draftErrors, setDraftErrors] = useState<Record<string, Record<string, string>>>({});
  const attempt = useRef({ rowId: newId(), op: newId() });
  const root = useRef<HTMLFormElement>(null);

  const applyRow = useCallback((d: RowDetail, state: FillState) => {
    setDetail(d);
    setFill(state);
    setPeople(d.people);
  }, []);

  // The page may have been open since yesterday: the rate under a currency is today's.
  const refreshRates = useRefreshRates();
  const showsRates = hasCurrency(form);
  useEffect(() => { if (showsRates) void refreshRates(); }, [showsRates, refreshRates]);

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
        applyRow(r.data, startFill(initialRef.current, rowValues(initialRef.current, r.data.row), false));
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

  /** Labels as this form shows them, joined: "Amount and Days". */
  const namesOf = (f: ErpForm, ids: string[]): string => new Intl.ListFormat(locale, { type: 'conjunction' }).format(
    visibleItems(f).flatMap((it) => {
      const x = it.t === 'field' && ids.includes(it.field_id) ? f.fields.find((y) => y.id === it.field_id) : undefined;
      return x && it.t === 'field' ? [itemLabel(it, x, locale)] : [];
    }),
  );

  /** Runs the change, after a question when it would clear something. No leaves the field as it was. */
  const askFirst = (f: ErpForm, fid: string, lost: string[], run: () => void) => {
    if (lost.length === 0) { run(); return; }
    const key = f.fields.find((x) => x.id === fid)?.type === 'checkbox' ? 'forms.clearBox' : 'forms.clearList';
    setQuestion({ title: t(key, { field: namesOf(f, [fid]), names: namesOf(f, lost) }), yes: run });
  };

  const onChange = (fid: string, value: CellValue | null, parseError: ErpReason | null) => {
    setNote(false);
    if (parseError) {
      setFill((s) => markInvalid(s, fid));
      setErrors((e) => ({ ...e, [fid]: parseText(form.fields.find((f) => f.id === fid), parseError) }));
      return;
    }
    askFirst(form, fid, clearNames(form, fill, fid, value), () => {
      setFill((s) => applyChange(form, s, fid, value, canAssign));
      const gone = [fid, ...hiddenIds(form, { ...values, [fid]: value })];
      setErrors((e) => without(e, gone));
      setConflicts((c) => without(c, gone.slice(1)));
    });
  };

  const onDraftChange = (did: string, fid: string, value: CellValue | null, parseError: ErpReason | null) => {
    const draft = drafts.find((d) => d.id === did);
    const sub = draft && form.subforms?.[draft.formId];
    if (!draft || !sub) return;
    setNote(false);
    const change = (next: (s: FillState) => FillState) =>
      setDrafts((cur) => cur.map((d) => (d.id === did ? fillDraft(d, next(draftFill(d))) : d)));
    if (parseError) {
      change((s) => markInvalid(s, fid));
      setDraftErrors((e) => ({ ...e, [did]: { ...e[did], [fid]: parseText(sub.fields.find((f) => f.id === fid), parseError) } }));
      return;
    }
    askFirst(sub, fid, clearNames(sub, draftFill(draft), fid, value), () => {
      change((s) => applyChange(sub, s, fid, value, mayAssign(sub)));
      const gone = [fid, DRAFT_ERROR, ...hiddenIds(sub, { ...draft.values, [fid]: value })];
      setDraftErrors((e) => (e[did] ? { ...e, [did]: without(e[did], gone) } : e));
    });
  };

  // Drafts and the parent value change together (a link chip added or dropped).
  const onDrafts = (next: NewRowDraft[], vals: FormValues) => {
    const alive = new Set(next.map((d) => d.id));
    setDrafts(next);
    setFill((s) => ({
      ...s, values: vals, touched: new Set([...s.touched, ...Object.keys(vals).filter((k) => !sameValue(vals[k], s.values[k]))]),
    }));
    setNote(false);
    setOpenDraft((o) => (o && alive.has(o) ? o : null));
    setDraftErrors((e) => Object.fromEntries(Object.entries(e).filter(([k]) => alive.has(k))));
  };

  /** Nothing typed or picked in it yet; an entry that does not parse counts as typed. */
  const isBlankDraft = (d: NewRowDraft): boolean => !draftHasEntries(d, form.subforms?.[d.formId]);

  /** Messages for one draft: missing required fields and unparsable entries. */
  const checkDraft = (d: NewRowDraft): Errors => {
    const sub = form.subforms?.[d.formId];
    const e: Errors = {};
    if (sub) for (const m of draftMissing(sub, d)) e[m] = t('errors.required');
    for (const fid of d.invalid ?? []) e[fid] = draftErrors[d.id]?.[fid] ?? t('errors.bad_value');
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

  /**
   * The answer is about something the person cannot see or fix here: a field this page hides, or one that was made an
   * assignment meanwhile. Only a reload helps, and a message under a field nobody sees would not.
   */
  const needsReload = (r: ErpError, f: ErpForm, vals: FormValues): boolean => {
    if (r.reason === 'visibility' || (r.code === 'forbidden' && !!r.field_id)) return true;
    const hidden = hiddenIds(f, vals);
    return [r.field_id, ...(r.conflicts ?? []).map((c) => c.field_id), ...(r.names ?? [])].some((x) => !!x && hidden.has(x));
  };

  const fail = (r: ErpError, vals: FormValues) => {
    const { newRow } = errorTarget(r);
    const bad = newRow ? drafts.find((d) => d.id === newRow) : undefined;
    const badForm = bad && form.subforms?.[bad.formId];
    if (needsReload(r, badForm ?? form, bad && badForm ? bad.values : vals)) { setChangedBanner('record'); return; }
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
    } else if (r.code === 'conflict' && r.reason === 'cell') {
      const c: Record<string, ConflictItem> = {};
      for (const x of r.conflicts ?? []) c[x.field_id] = x;
      setConflicts(c);
    } else if (r.code === 'conflict' && (r.reason === 'form' || r.reason === 'schema')) {
      setChangedBanner('form');
    } else if (r.reason === 'busy') {
      setAlertText(t('errors.busy'));
    } else setAlertText(erpErrorText(t, r, form.fields, locale));
  };

  const submit = async (d: RowDetail | null = detail, state: FillState = fill) => {
    if (viewAs || pending) return;
    const base = state.before;
    setAlertText(null);
    setDropped(null);
    setNote(false);
    // A sub-form opened and left empty is ignored: it is not sent and does not fill a required link.
    const vals = namesParsed(form, withoutDrafts(state.values, drafts.filter(isBlankDraft)));
    // The main form and its sub-form are checked together, so every message shows at once.
    const missing = missingRequired(form, vals);
    const bad = drafts
      .filter((x) => Array.isArray(vals[x.fieldId]) && (vals[x.fieldId] as string[]).includes(x.id) && !!form.subforms?.[x.formId])
      .map((x) => ({ id: x.id, e: checkDraft(x) }))
      .find((x) => Object.keys(x.e).length > 0);
    if (missing.length > 0 || state.invalid.size > 0 || bad) {
      setErrors((cur) => ({
        ...Object.fromEntries(Object.entries(cur).filter(([k]) => state.invalid.has(k))),
        ...Object.fromEntries(missing.filter((m) => !state.invalid.has(m)).map((m) => [m, t('errors.required')])),
      }));
      setDraftErrors(bad ? { [bad.id]: bad.e } : {});
      if (bad) setOpenDraft(bad.id);
      focusFirstError();
      return;
    }
    // Someone filled a field that this submit hides: it is cleared only after a Yes for what it holds now.
    const lost = submitClears(form, state);
    if (lost.length > 0) {
      setQuestion({
        title: t('forms.clearSubmit', { names: namesOf(form, lost) }),
        yes: () => { const next = applyClears(form, state, lost); setFill(next); void submit(d, next); },
      });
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
        old: base,
        row: r.data, people: isUpdate ? people : {}, changed: isUpdate ? Object.keys(cells) : null,
        newRows: r.data.new_rows ?? [], created: r.data.created ?? [], updated: r.data.updated ?? [], skipped: r.data.skipped ?? [],
      });
      attempt.current = { rowId: newId(), op: newId() };
      return;
    }
    if (r.code !== 'unknown' && r.code !== 'confirm') attempt.current = { rowId: attempt.current.rowId, op: newId() };
    if (!isUpdate && r.code !== 'unknown' && r.code !== 'confirm') attempt.current = { rowId: newId(), op: newId() };
    fail(r, vals);
  };

  /** The person's state on the row as it is now; entries it cannot keep are dropped and named. */
  const takeRow = (d: RowDetail, f: ErpForm, state: FillState): { state: FillState; dropped: string[] } => {
    const next = rebase(f, state, rowValues(f, d.row), mayAssign(f));
    applyRow(d, next.state);
    const read = [...fill.invalid].filter((x) => !next.state.invalid.has(x));
    setErrors((e) => without(e, [...hiddenIds(f, next.state.values), ...read]));
    setDropped(next.dropped.length > 0 ? t('forms.droppedEdits', { names: namesOf(f, next.dropped) }) : null);
    return next;
  };

  const keepTheirs = async (fid: string) => {
    const d = await reloadRow();
    if (!d) return;
    // Their value replaces this one; the person's other edits survive the reload.
    const { state } = takeRow(d, form, {
      ...fill, values: { ...values, [fid]: fill.before[fid] ?? null }, invalid: new Set([...fill.invalid].filter((x) => x !== fid)),
    });
    // New rows typed into this link field are gone with the person's value.
    const kept = dropUnlinkedDrafts(drafts, fid, Array.isArray(state.values[fid]) ? (state.values[fid] as string[]) : []);
    setDrafts(kept);
    setOpenDraft((o) => (o && kept.some((x) => x.id === o) ? o : null));
    setConflicts((c) => without(c, [fid, ...hiddenIds(form, state.values)]));
  };

  const applyMine = async (fid: string) => {
    const d = await reloadRow();
    if (!d) return;
    const next = takeRow(d, form, fill);
    const open = without(conflicts, [fid, ...hiddenIds(form, next.state.values)]);
    setConflicts(open);
    // Entries were dropped: the person reads which before anything is saved. Another conflict is still open: that
    // value is the other person's until this person decides about it too.
    if (next.dropped.length === 0 && Object.keys(open).length === 0) await submit(d, next.state);
  };

  const reloadForm = async () => {
    const [r, d] = await Promise.all([loadForm(form.id), isUpdate ? reloadRow() : null]);
    if (!r.ok) { setAlertText(erpErrorText(t, r)); return; }
    if (isUpdate && !d) { setAlertText(t('row.loadError')); return; }
    const f = r.data;
    const visible = new Set(visibleItems(f).flatMap((it) => (it.t === 'field' ? [it.field_id] : [])));
    const sf = f.subforms ?? {};
    // A draft survives while its child form still ships, with its entries that the new child form still shows.
    const lostIds = new Set(drafts.filter((x) => !sf[x.formId] || !visible.has(x.fieldId)).map((x) => x.id));
    const lostNames: string[] = [];
    const keptDrafts = drafts.filter((x) => !lostIds.has(x.id)).map((x) => {
      const next = rebase(sf[x.formId], draftFill(x), null, mayAssign(sf[x.formId]));
      if (next.dropped.length > 0) lostNames.push(namesOf(sf[x.formId], next.dropped));
      return fillDraft(x, next.state);
    });
    const mine: FillState = lostIds.size === 0 ? fill : {
      ...fill,
      values: Object.fromEntries(Object.entries(values).map(([k, v]) => [
        k, Array.isArray(v) ? (v as string[]).filter((x) => !lostIds.has(x)) : v,
      ])),
    };
    const next = rebase(f, mine, d ? rowValues(f, d.row) : null, mayAssign(f));
    if (next.dropped.length > 0) lostNames.unshift(namesOf(f, next.dropped));
    setForm(f);
    if (d) applyRow(d, next.state); else setFill(next.state);
    setDrafts(keptDrafts);
    setOpenDraft((o) => (o && keptDrafts.some((x) => x.id === o) ? o : null));
    // Text that still does not parse keeps its message; everything else is checked again on Submit.
    setErrors((e) => Object.fromEntries(Object.entries(e).filter(([k]) => next.state.invalid.has(k))));
    setDraftErrors((e) => Object.fromEntries(keptDrafts.map((x) => [
      x.id, Object.fromEntries(Object.entries(e[x.id] ?? {}).filter(([k]) => x.invalid?.includes(k))),
    ])));
    setConflicts({});
    setChangedBanner(null);
    setAlertText(null);
    setDropped(lostNames.length > 0
      ? t('forms.droppedEdits', { names: new Intl.ListFormat(locale, { type: 'conjunction' }).format(lostNames) }) : null);
  };

  const fillAgain = () => {
    setFill(startFill(form, null, canAssign));
    setDropped(null);
    setDrafts([]);
    setOpenDraft(null);
    setDraftErrors({});
    setErrors({});
    setConflicts({});
    setAlertText(null);
    attempt.current = { rowId: newId(), op: newId() };
    setSaved(null);
  };

  const name = erpLabel(form, locale);
  const primaryField = form.fields.find((f) => f.id === form.table.primary_field_id);
  const rowTitle = (r: ErpRow) => (primaryField
    ? displayCell(primaryField, r.cells[primaryField.id], { locale, people, currencies: boot.currencies, places: boot.places, cells: r.cells }) : '');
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
    const rowName = [row.auto_no != null ? formatNumber(row.auto_no, 0, locale) : null, title].filter(Boolean).join(' · ') || t('row.untitled');
    const autoLists = [...saved.created.map((c) => ({ ...c, kind: 'auto.created' as const })), ...saved.updated.map((c) => ({ ...c, kind: 'auto.updated' as const }))];
    body = (
      <div className="grid gap-6" role="status">
        <div className="flex items-start gap-3 rounded-md border border-success/30 bg-success-foreground p-4">
          <CircleCheck className="mt-0.5 size-5 shrink-0 text-success" aria-hidden="true" />
          <div className="grid gap-0.5">
            <h2 className="text-lg font-semibold text-success">{tu(isUpdate ? 'savedUpdate' : 'savedCreate')}</h2>
            <p className="text-sm">{erpLabel(form.table, locale)} {rowName}</p>
          </div>
        </div>
        {saved.changed !== null && saved.changed.length > 0 && (
          <section className="grid gap-2">
            <h3 className="text-sm font-semibold text-primary">{tu('whatChanged')}</h3>
            <dl className="grid gap-2 text-sm">
              {visibleItems(form).flatMap((it) => {
                if (it.t !== 'field' || !saved.changed!.includes(it.field_id)) return [];
                const f = form.fields.find((x) => x.id === it.field_id);
                if (!f) return [];
                const was = f.type === 'link' ? '' : displayCell(f, saved.old[f.id] ?? undefined, ctx);
                return [(
                  <div key={f.id} className="grid gap-0.5 sm:grid-cols-[12rem_1fr] sm:gap-3">
                    <dt className="text-muted-foreground">{itemLabel(it, f, locale)}</dt>
                    <dd className="flex flex-wrap items-center gap-2 break-words">
                      {was && <><span className="text-muted-foreground line-through">{was}</span><span aria-hidden="true">→</span></>}
                      <span className="font-medium">{show(f) || '—'}</span>
                    </dd>
                  </div>
                )];
              })}
            </dl>
          </section>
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
        {(autoLists.length > 0 || saved.skipped.length > 0) && (
          <section className="grid gap-2 text-sm">
            <h3 className="text-sm font-semibold text-primary">{tu('alsoDone')}</h3>
            {(['auto.created', 'auto.updated'] as const).map((key) => {
              const list = autoLists.filter((c) => c.kind === key);
              return [...new Set(list.map((c) => c.table_id))].map((tid) => {
                const tbl = boot.tables.find((x) => x.id === tid);
                return (
                  <div key={`${key}-${tid}`} className="flex flex-wrap items-center gap-1.5">
                    {tbl && <span>{t(key, { table: erpLabel(tbl, locale) })}</span>}
                    {list.filter((c) => c.table_id === tid).map((c) => {
                      const label = c.title.trim() || (c.auto_no !== null ? formatNumber(c.auto_no, 0, locale) : '—');
                      return tbl
                        ? <Link key={c.id} href={`/${rawLocale}/erp/t/${tid}?row=${c.id}`} className="relative"><Tag tone="open">{label}</Tag><LinkPending /></Link>
                        : <Tag key={c.id}>{label}</Tag>;
                    })}
                  </div>
                );
              });
            })}
            {skippedLines(t, saved.skipped, locale).map((x) => <p key={x} className="rounded-sm bg-warning-foreground px-2 py-1 text-warning-tag-foreground">{x}</p>)}
          </section>
        )}
        <div className="flex flex-col gap-2 sm:flex-row">
          {saved.changed === null ? (
            <Button type="button" onClick={fillAgain} className={btn}>{tu('addAnother')}</Button>
          ) : (
            <Button asChild className={btn}><Link href={listHref} className="relative">{tu('updateAnother')}<LinkPending /></Link></Button>
          )}
          <Link href={`/${rawLocale}/erp/t/${form.table.id}?row=${row.id}`} className={linkBtn}>
            {t('forms.viewRow')}<LinkPending />
          </Link>
          <Link href={`/${rawLocale}/erp`} className={linkBtn}>{tu('backHome')}<LinkPending /></Link>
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
        onSubmit={(e) => {
          e.preventDefault();
          // The page may hold the newer row already (one conflict answered): saving now would settle the open one unasked.
          const open = root.current?.querySelector<HTMLElement>('[data-conflict] button');
          if (open) open.focus(); else void submit();
        }}
        className="grid gap-5"
      >
        {viewAs && <p className="text-sm text-muted-foreground">{t('forms.viewAs')}</p>}
        {isUpdate && detail && (
          <div className="flex items-center gap-3 rounded-md border border-border bg-band px-4 py-3">
            <div className="grid min-w-0 flex-1 gap-0.5">
              <span className="text-xs text-muted-foreground">{tu('updating')}{detail.row.auto_no != null ? ` · ${formatNumber(detail.row.auto_no, 0, locale)}` : ''}</span>
              <span className="truncate text-sm font-medium">{rowTitle(detail.row) || t('row.untitled')}</span>
            </div>
            <Button asChild variant="outline" size="sm" className="max-md:h-11">
              <Link href={listHref} className="relative" scroll={false}>{tu('change')}<LinkPending /></Link>
            </Button>
          </div>
        )}
        {changedBanner && (
          <div role="alert" className="grid gap-2 text-sm">
            <p>{t(changedBanner === 'record' ? 'forms.recordChanged' : 'forms.changed')}</p>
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
          rateBox={false}
          drafts={drafts}
          onDrafts={onDrafts}
          onDraftChange={onDraftChange}
          onDraftDone={onDraftDone}
          isBlankDraft={isBlankDraft}
          draftErrors={draftErrors}
          openDraft={openDraft}
          onOpenDraft={setOpenDraft}
        />
        {dropped && <p role="alert" className="rounded-sm bg-warning-foreground px-2 py-1 text-sm text-warning-tag-foreground">{dropped}</p>}
        {note && <p className="text-sm text-muted-foreground">{t('forms.noChanges')}</p>}
        {alertText && <p role="alert" className="text-sm text-destructive">{alertText}</p>}
        {!viewAs && (
          <div className="sticky bottom-0 z-10 -mx-4 flex gap-2 border-t border-border bg-background px-4 py-3 max-md:bottom-[calc(4rem+env(safe-area-inset-bottom))] sm:justify-end">
            <Button asChild variant="outline" className="max-md:h-11 max-md:flex-1">
              <Link href={isUpdate ? listHref : `/${rawLocale}/erp`} className="relative">{isUpdate ? tu('back2') : tu('cancel')}<LinkPending /></Link>
            </Button>
            <Button type="submit" pending={pending} className="max-md:h-11 max-md:flex-1">
              {t(isUpdate ? 'forms.saveChanges' : 'forms.submit')}
            </Button>
          </div>
        )}
        <ConfirmDialog
          open={question !== null}
          onOpenChange={(o) => { if (!o) setQuestion(null); }}
          title={question?.title ?? ''}
          confirmLabel={t('common.yes')}
          cancelLabel={t('common.no')}
          onConfirm={() => { const yes = question?.yes; setQuestion(null); yes?.(); }}
        />
      </form>
    );
  }

  const table = boot.tables.find((x) => x.id === form.table.id);
  const sub = saved ? null : isUpdate ? (rowId ? tu('step2') : tu('step1')) : tu('requiredNote');
  return (
    <div className="mx-auto flex w-full max-w-[720px] flex-col gap-4">
      <nav aria-label={tu('crumbForms')} className="flex items-center gap-1 text-13 text-muted-foreground">
        <Link href={`/${rawLocale}/erp`} className="relative hover:text-foreground">{tu('crumbErp')}<LinkPending /></Link>
        <ChevronRight className="size-3.5 rtl:rotate-180" aria-hidden="true" />
        {table ? (
          <Link href={`/${rawLocale}/erp/t/${table.id}/forms`} className="relative hover:text-foreground">{tu('crumbForms')}<LinkPending /></Link>
        ) : <span>{tu('crumbForms')}</span>}
      </nav>
      <div className="grid gap-2">
        <Tag tone="open" className="justify-self-start">
          {tu(isUpdate ? 'kindUpdate' : 'kindCreate', { table: erpLabel(form.table, locale) })}
        </Tag>
        <h1 className="text-2xl font-semibold tracking-tight">{name}</h1>
        {intro && !saved && <p className="max-w-prose whitespace-pre-wrap text-sm text-muted-foreground">{intro}</p>}
        {sub && <p className="text-sm text-muted-foreground">{sub}</p>}
      </div>
      {body}
    </div>
  );
}
