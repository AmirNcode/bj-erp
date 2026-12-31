'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { erpRow, saveRow } from '@/lib/actions/erp';
import { runWithConfirm } from '@/lib/erp/confirm';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { cityFieldsOf } from '@/lib/erp/places';
import { mergeAfterSave } from '@/lib/erp/rowMerge';
import type { CellValue, ConflictItem, CreatedRow, ErpField, ErpReason, ErpRow, LinkDelta, Person } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { useAutomationConfirm, useCreatedToast } from '../AutomationConfirm';

export const cellKey = (rowId: string, fieldId: string): string => `${rowId}:${fieldId}`;

type Opts = {
  schemaVersion: number; fields?: ErpField[]; onRow: (row: ErpRow) => void; onSchemaChanged: () => void;
  /** The people map and its adder: a saved row whose editor is not in the map gets that person added (Last modified by). */
  people?: Record<string, Person>; addPeople?: (p: Record<string, Person>) => void;
  /** This table and its refetch: a row an automation created or changed in this table makes the grid reload. */
  tableId?: string; refetch?: () => void;
};
/** `cancelled` = the person said no to the automation's confirmation: the old value is back, no error is shown. */
export type SaveOutcome = 'ok' | 'error' | 'conflict' | 'cancelled';
export type SaveValue = CellValue | LinkDelta | null;
export type SaveError = ErpReason | 'busy' | 'unknown';

const without = <T,>(o: Readonly<Record<string, T>>, key: string): Record<string, T> => {
  if (!(key in o)) return o as Record<string, T>;
  return Object.fromEntries(Object.entries(o).filter(([k]) => k !== key));
};

/** The row with one cell set (null = cleared); the version is kept. */
const withCell = (row: ErpRow, fieldId: string, value: CellValue | null | undefined): ErpRow => {
  const cells = { ...row.cells };
  if (value === null || value === undefined) delete cells[fieldId];
  else cells[fieldId] = value;
  return { ...row, cells };
};

/**
 * Optimistic single-cell saves with per-cell pending / error / conflict state (spec §8, D14).
 * Keys of `pending`, `errors` and `conflicts` are `${rowId}:${fieldId}`. The row panel reuses this hook.
 */
export function useRowSave({ schemaVersion, fields, onRow, onSchemaChanged, people, addPeople, tableId, refetch }: Opts) {
  const t = useTranslations('erp');
  const ask = useAutomationConfirm();
  const createdToast = useCreatedToast();
  const locale = useLocale();
  const [pending, setPending] = useState<ReadonlySet<string>>(() => new Set());
  const [errors, setErrors] = useState<Readonly<Record<string, SaveError>>>({});
  const [texts, setTexts] = useState<Readonly<Record<string, string>>>({});
  const [conflicts, setConflicts] = useState<Readonly<Record<string, ConflictItem>>>({});
  const pendingRef = useRef<Set<string>>(new Set());
  const latest = useRef<Map<string, ErpRow>>(new Map()); // newest row this hook has emitted, by id
  const opts = useRef({ schemaVersion, fields, onRow, onSchemaChanged, people, addPeople, tableId, refetch, ask, createdToast });
  useEffect(() => { opts.current = { schemaVersion, fields, onRow, onSchemaChanged, people, addPeople, tableId, refetch, ask, createdToast }; });

  const emit = useCallback((row: ErpRow) => {
    latest.current.set(row.id, row);
    opts.current.onRow(row);
  }, []);

  const mark = useCallback((key: string, on: boolean) => {
    if (on) pendingRef.current.add(key);
    else pendingRef.current.delete(key);
    setPending(new Set(pendingRef.current));
  }, []);

  /** Field ids of `rowId` still being saved, other than `except`. */
  const pendingFields = useCallback((rowId: string, except: string): Set<string> => {
    const out = new Set<string>();
    for (const k of pendingRef.current) {
      const [r, f] = k.split(':');
      if (r === rowId && f !== except) out.add(f);
    }
    return out;
  }, []);

  /**
   * `link: true` = a link cell: its value (id list or delta) never lives in `cells`, so nothing is written
   * or reverted locally; the server row (with `computed`) replaces the row on success.
   */
  const saveNow = useCallback(async (
    row: ErpRow, fieldId: string, value: SaveValue, o?: { link?: boolean },
  ): Promise<{ outcome: SaveOutcome; server?: ErpRow }> => {
    const link = o?.link === true;
    // A province also clears the cities that follow it (the server does the same); a failed save puts them back.
    const follows = !link && opts.current.fields?.find((f) => f.id === fieldId)?.type === 'province'
      ? cityFieldsOf(opts.current.fields ?? [], fieldId).map((f) => f.id) : [];
    const originals = follows.map((id) => [id, row.cells[id]] as const);
    const key = cellKey(row.id, fieldId);
    const original = row.cells[fieldId];
    const base = latest.current.get(row.id);
    const current = base && base.version >= row.version ? base : row;
    let optimistic = link ? current : withCell(current, fieldId, value as CellValue | null);
    for (const id of follows) optimistic = withCell(optimistic, id, null);
    mark(key, true);
    setErrors((e) => without(e, key));
    setTexts((x) => without(x, key));
    setConflicts((c) => without(c, key));
    if (!link) emit(optimistic);

    // Undo only this cell: another cell of the row may be mid-save.
    const revert = () => {
      if (link) return;
      let back = withCell(latest.current.get(row.id) ?? current, fieldId, original);
      for (const [id, v] of originals) back = withCell(back, id, v);
      emit(back);
    };

    // One operation id for the whole save: the busy retry and the confirmed repeat are the same operation.
    const clientOp = newId();
    const send = async (confirm: string | null) => {
      const once = () => saveRow(row.id, row.version, opts.current.schemaVersion, { [fieldId]: value }, { clientOp, confirm });
      const first = await once();
      // A deadlock on the server (someone saving the same rows): one silent retry on the current version.
      if (!first.ok && first.code === 'conflict' && first.reason === 'busy') return once();
      return first;
    };
    const r = await runWithConfirm(send, (plan) => opts.current.ask(plan));
    mark(key, false);
    if (r.ok) {
      const { created, updated, skipped, ...saved } = r.data;
      emit(mergeAfterSave(latest.current.get(row.id) ?? optimistic, saved, pendingFields(row.id, fieldId)));
      const touched = [...(created ?? []), ...(updated ?? [])];
      if (touched.length > 0 || skipped?.length) {
        opts.current.createdToast({ created, updated, skipped });
        if (opts.current.tableId && touched.some((c: CreatedRow) => c.table_id === opts.current.tableId)) opts.current.refetch?.();
      }
      const by = r.data.updated_by;
      if (by && opts.current.addPeople && !opts.current.people?.[by]) {
        // The editor is not in the people map yet: Last modified by would show a dash.
        void erpRow(row.id).then((d) => { if (d.ok) opts.current.addPeople?.(d.data.people); });
      }
      return { outcome: 'ok', server: saved };
    }
    if (r.code === 'cancelled') {
      revert();
      return { outcome: 'cancelled' };
    }
    // `confirm` again after a confirmed repeat: a failed save, never a silent yes (it is PT409 too, so it comes before the conflicts).
    if (r.code === 'confirm') {
      revert();
      setErrors((e) => ({ ...e, [key]: 'unknown' }));
      return { outcome: 'error' };
    }
    if (r.code === 'conflict' && r.reason === 'schema') {
      revert();
      toast.error(t('errors.conflict_schema'));
      opts.current.onSchemaChanged();
      return { outcome: 'error' };
    }
    revert();
    if (r.code === 'conflict' && r.reason === 'busy') {
      setErrors((e) => ({ ...e, [key]: 'busy' }));
      return { outcome: 'error' };
    }
    if (r.code === 'conflict') {
      const item = r.conflicts?.find((c) => c.field_id === fieldId) ?? r.conflicts?.[0];
      if (item) setConflicts((c) => ({ ...c, [key]: { ...item, field_id: fieldId } }));
      else setErrors((e) => ({ ...e, [key]: 'unknown' }));
      return { outcome: 'conflict' };
    }
    const reason = r.code === 'invalid' && r.reason && r.reason !== 'cell' && r.reason !== 'schema' && r.reason !== 'busy' && r.reason !== 'form' && r.reason !== 'visibility' ? r.reason : 'unknown';
    setErrors((e) => ({ ...e, [key]: reason }));
    if (r.code === 'invalid' && reason !== 'unknown') {
      const text = erpErrorText(t, r, opts.current.fields, locale);
      setTexts((x) => ({ ...x, [key]: text }));
    }
    return { outcome: 'error' };
  }, [emit, mark, pendingFields, t, locale]);

  /** Province saves in flight, by row id: a city saved meanwhile waits for it and uses the row it returned. */
  const provinceSaves = useRef<Map<string, Promise<ErpRow | undefined>>>(new Map());

  const save = useCallback(async (
    row: ErpRow, fieldId: string, value: SaveValue, o?: { link?: boolean },
  ): Promise<SaveOutcome> => {
    const type = opts.current.fields?.find((f) => f.id === fieldId)?.type;
    if (type === 'province') {
      const p = saveNow(row, fieldId, value, o);
      const server = p.then((x) => x.server, () => undefined); // a lost request must not block the row's cities
      provinceSaves.current.set(row.id, server);
      try {
        return (await p).outcome;
      } finally {
        if (provinceSaves.current.get(row.id) === server) provinceSaves.current.delete(row.id);
      }
    }
    const prior = type === 'city' ? provinceSaves.current.get(row.id) : undefined;
    if (!prior) return (await saveNow(row, fieldId, value, o)).outcome;
    const key = cellKey(row.id, fieldId);
    mark(key, true);
    emit(withCell(latest.current.get(row.id) ?? row, fieldId, value as CellValue | null));
    const server = await prior;
    return (await saveNow(server ?? row, fieldId, value, o)).outcome;
  }, [saveNow, mark, emit]);

  const keepTheirs = useCallback((row: ErpRow, fieldId: string) => {
    const key = cellKey(row.id, fieldId);
    setConflicts((c) => without(c, key));
    void erpRow(row.id).then((r) => {
      if (r.ok) emit(mergeAfterSave(latest.current.get(row.id) ?? r.data.row, r.data.row, pendingFields(row.id, fieldId)));
      else setErrors((e) => ({ ...e, [key]: 'unknown' }));
    });
  }, [emit, pendingFields]);

  const retryMine = useCallback(async (row: ErpRow, fieldId: string, value: SaveValue, o?: { link?: boolean }) => {
    const key = cellKey(row.id, fieldId);
    setConflicts((c) => without(c, key));
    const r = await erpRow(row.id);
    if (!r.ok) {
      setErrors((e) => ({ ...e, [key]: 'unknown' }));
      return;
    }
    emit(r.data.row);
    await save(r.data.row, fieldId, value, o);
  }, [emit, save]);

  const dismiss = useCallback((key: string) => {
    setErrors((e) => without(e, key));
    setTexts((x) => without(x, key));
    setConflicts((c) => without(c, key));
  }, []);

  return { save, pending, errors, texts, conflicts, keepTheirs, retryMine, dismiss };
}
