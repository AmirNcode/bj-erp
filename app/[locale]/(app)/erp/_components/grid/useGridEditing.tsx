'use client';

import { useCallback, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Loader2, Plus } from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { createRow, deleteRows, erpRow } from '@/lib/actions/erp';
import { runWithConfirm } from '@/lib/erp/confirm';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { nameLock } from '@/lib/erp/names';
import { formatNumber } from '@/lib/erp/format';
import { isAutomatic, type CellValue, type ErpField, type ErpRow, type LinkValue, type NameStatus } from '@/lib/erp/types';
import { useAutomationConfirm, useCreatedToast } from '../AutomationConfirm';
import { CellEditor } from './CellEditor';
import { ConflictNote } from './ConflictNote';
import { DeleteRowsDialog } from './DeleteRowsDialog';
import { LinkPicker } from './editors/LinkPicker';
import { rowTitle } from '../row/RowFields';
import type { CellPos, GridExtensions, TableCtx } from './types';
import { cellKey, useRowSave, type SaveValue } from './useRowSave';
import { newId } from '@/lib/erp/uuid';

type Editing = Pick<GridExtensions, 'editing' | 'startEdit' | 'renderEditor' | 'renderCellNote' | 'onCellKey' | 'rowSelection'> & {
  addRowButton: React.ReactNode;
  phoneAddButton: React.ReactNode;
  deleteButton: React.ReactNode;
  /** A blank row at the top of the grid, its primary cell in edit mode ("+ Add record"). */
  addRow?: () => Promise<boolean>;
  adding: boolean;
  /** A row with these cells (New record panel); same confirm and toasts as Add record. */
  createWith?: (cells: Record<string, CellValue | null>) => Promise<boolean>;
  dialogs: React.ReactNode;
};

const cellSelector = (p: CellPos) => `td[data-cell="${p.rowId}|${p.fieldId}"]`;

/**
 * Cell editing, add row and delete rows for the grid (spec §8). Read-only (`canEdit` false, which
 * includes View as): every value is `undefined` / `null`.
 */
export function useGridEditing(ctx: TableCtx): Editing {
  const t = useTranslations('erp');
  const { table, setRows, canEdit } = ctx;
  const [editing, setEditing] = useState<CellPos | null>(null);
  const [selection, setSelection] = useState<ReadonlySet<string>>(() => new Set());
  const [adding, setAdding] = useState(false);
  const [deleteOpen, setDeleteOpen] = useState(false);
  const mine = useRef<Record<string, SaveValue>>({});
  const ask = useAutomationConfirm();
  const createdToast = useCreatedToast();

  const onRow = useCallback(
    (row: ErpRow) => setRows((rows) => rows.map((r) => (r.id === row.id ? row : r))),
    [setRows],
  );
  const rs = useRowSave({ schemaVersion: table.schema_version, fields: table.fields, onRow, onSchemaChanged: () => void ctx.reloadTable(),
    people: ctx.people, addPeople: ctx.addPeople, tableId: table.id, refetch: ctx.refetch });

  const doSave = useCallback(async (row: ErpRow, fieldId: string, value: SaveValue, o?: { link?: boolean }) => {
    const outcome = await rs.save(row, fieldId, value, o);
    if (outcome === 'conflict') mine.current[cellKey(row.id, fieldId)] = value;
  }, [rs]);

  // After an editor closes, keyboard navigation continues from its cell (unless the user clicked another one).
  const finish = (pos: CellPos, move: 'next' | 'prev' | null) => {
    setEditing(null);
    setTimeout(() => {
      const here = document.querySelector<HTMLElement>(cellSelector(pos));
      if (!here) return;
      const active = document.activeElement;
      const target = move
        ? ((move === 'next' ? here.nextElementSibling : here.previousElementSibling) as HTMLElement | null)
        : here;
      if (target?.dataset.cell) {
        const [rowId, fieldId] = target.dataset.cell.split('|');
        ctx.setSelected({ rowId, fieldId });
        target.focus();
      } else if (!move && (!active || active === document.body || active === here)) here.focus();
      else if (move) here.focus();
    }, 0);
  };

  const startEdit = (pos: CellPos) => {
    const f = table.fields.find((x) => x.id === pos.fieldId);
    if (!f || !f.active || f.type === 'auto_number' || isAutomatic(f.type) || f.type === 'checkbox' || f.type === 'lookup' || f.type === 'rollup' || f.type === 'formula') return;
    rs.dismiss(cellKey(pos.rowId, pos.fieldId));
    ctx.setSelected(pos);
    setEditing(pos);
  };

  const onCellKey = (e: React.KeyboardEvent, row: ErpRow, field: ErpField): boolean => {
    // Keys from the note's buttons are theirs (Enter must not open an editor).
    if (e.target !== e.currentTarget) return true;
    if (e.altKey || e.ctrlKey || e.metaKey) return false;
    const key = cellKey(row.id, field.id);
    if (field.type === 'checkbox' && (e.key === ' ' || e.key === 'Enter')) {
      e.preventDefault();
      void doSave(row, field.id, row.cells[field.id] === true ? null : true);
      return true;
    }
    if ((e.key === 'Delete' || e.key === 'Backspace') && (field.type === 'link' || field.type === 'lookup' || field.type === 'rollup' || field.type === 'formula')) {
      e.preventDefault(); // computed values and link lists are not cleared by a key
      return true;
    }
    if ((e.key === 'Delete' || e.key === 'Backspace') && field.type === 'names') {
      e.preventDefault(); // a name that already made a row (or whose row was deleted) stays: clear the open ones in the editor
      const status = row.computed?.[field.id] as NameStatus | undefined;
      const items = Array.isArray(row.cells[field.id]) ? (row.cells[field.id] as { id: string }[]) : [];
      if (items.length > 0 && !items.some((n) => nameLock(status, n.id) !== 'open')) void doSave(row, field.id, null);
      return true;
    }
    if ((e.key === 'Delete' || e.key === 'Backspace') && field.type !== 'auto_number' && !isAutomatic(field.type)) {
      e.preventDefault();
      if (row.cells[field.id] !== undefined) void doSave(row, field.id, null);
      return true;
    }
    if (e.key === 'Escape' && (rs.errors[key] || rs.conflicts[key])) {
      rs.dismiss(key);
      return true;
    }
    return false;
  };

  const renderEditor = (row: ErpRow, field: ErpField) => field.type === 'link' ? (
    <LinkCellEditor
      row={row}
      field={field}
      ctx={ctx}
      onSave={(v) => void doSave(row, field.id, v, { link: true })}
      onDone={() => finish({ rowId: row.id, fieldId: field.id }, null)}
    />
  ) : (
    <CellEditor
      row={row}
      field={field}
      ctx={ctx}
      variant="grid"
      save={(v) => void doSave(row, field.id, v)}
      onRow={onRow}
      onDone={(move) => finish({ rowId: row.id, fieldId: field.id }, move)}
    />
  );

  const renderCellNote = (row: ErpRow, field: ErpField) => {
    const key = cellKey(row.id, field.id);
    const conflict = rs.conflicts[key];
    if (conflict) {
      return (
        <ConflictNote
          item={conflict}
          field={field}
          ctx={ctx}
          onKeepTheirs={() => rs.keepTheirs(row, field.id)}
          onUseMine={() => void rs.retryMine(row, field.id, mine.current[key] ?? null, { link: field.type === 'link' })}
        />
      );
    }
    const err = rs.errors[key];
    if (err) {
      return (
        <p role="alert" className="mt-1 whitespace-normal text-xs text-destructive">
          {rs.texts[key] ?? (err === 'unknown' ? t('edit.saveFailed') : t(`errors.${err}`))}
        </p>
      );
    }
    if (rs.pending.has(key)) {
      return (
        <span role="status" className="mt-1 inline-flex items-center text-muted-foreground">
          <Loader2 className="size-3 motion-safe:animate-spin" aria-hidden="true" />
          <span className="sr-only">{t('edit.saving')}</span>
        </span>
      );
    }
    return null;
  };

  const create = async (cells: Record<string, CellValue | null>, edit: boolean): Promise<boolean> => {
    setAdding(true);
    // The row id and the operation id stay the same for every attempt (the confirmed repeat too).
    const rowId = newId();
    const clientOp = newId();
    const r = await runWithConfirm((confirm) => createRow(table.id, cells as Record<string, CellValue>, rowId, { clientOp, confirm }), ask);
    setAdding(false);
    if (!r.ok) {
      if (r.code === 'cancelled') return false;
      toast.error(r.code === 'confirm' ? t('edit.saveFailed') : erpErrorText(t, r, table.fields, ctx.locale));
      return false;
    }
    const { created, updated, skipped, ...fresh } = r.data;
    setRows((rows) => [fresh, ...rows]);
    createdToast({ created, updated, skipped });
    if ([...(created ?? []), ...(updated ?? [])].some((c) => c.table_id === table.id)) ctx.refetch();
    // The creator is not in the people map yet: Created by / Last modified by would show a dash.
    void erpRow(fresh.id).then((d) => { if (d.ok) ctx.addPeople(d.data.people); });
    const pos = { rowId: fresh.id, fieldId: table.primary_field_id };
    ctx.setSelected(pos);
    if (edit) setEditing(pos);
    return true;
  };
  const addRow = () => create({}, true);

  const confirmDelete = async () => {
    const ids = [...selection];
    const r = await deleteRows(ids);
    if (r.ok) {
      setRows((rows) => rows.filter((x) => !ids.includes(x.id)));
      setSelection(new Set());
      ctx.refetch();
    }
    return r;
  };

  if (!canEdit) {
    return {
      editing: undefined, startEdit: undefined, renderEditor: undefined, renderCellNote: undefined,
      onCellKey: undefined, rowSelection: undefined, addRowButton: null, phoneAddButton: null, deleteButton: null, dialogs: null, adding: false,
    };
  }

  return {
    editing,
    startEdit,
    renderEditor,
    renderCellNote,
    onCellKey,
    rowSelection: { selected: selection, onChange: (next) => setSelection(next) },
    addRow,
    adding,
    createWith: (cells) => create(cells, false),
    addRowButton: (
      <Button type="button" pending={adding} onClick={addRow} className="max-md:hidden">
        <Plus aria-hidden="true" />
        {t('edit.addRow')}
      </Button>
    ),
    phoneAddButton: (
      <Button type="button" pending={adding} onClick={addRow} className="h-11 w-full md:hidden">
        <Plus aria-hidden="true" />
        {t('edit.addRow')}
      </Button>
    ),
    deleteButton: selection.size > 0 ? (
      <div className="ms-1 flex items-center gap-2 border-s border-border ps-2 max-md:ms-0 max-md:border-0 max-md:ps-0">
        <span className="text-sm" aria-live="polite">
          {t('edit.selectedCount', { n: formatNumber(selection.size, 0, ctx.locale) })}
        </span>
        <Button type="button" variant="outline" size="sm" className="text-destructive max-md:h-11" onClick={() => setDeleteOpen(true)}>
          {t('edit.deleteRows')}
        </Button>
      </div>
    ) : null,
    dialogs: (
      <DeleteRowsDialog
        open={deleteOpen}
        onOpenChange={setDeleteOpen}
        ids={[...selection]}
        rowName={(id) => {
          const row = ctx.rows.find((x) => x.id === id);
          return (row && rowTitle(ctx, row)) || t('row.untitled');
        }}
        onConfirm={confirmDelete}
      />
    ),
  };
}

/** A link cell's editor: the picker, then one save with the full list (owner side) or the delta (reverse side). */
function LinkCellEditor({ row, field, ctx, onSave, onDone }: {
  row: ErpRow; field: ErpField; ctx: TableCtx; onSave: (v: string[] | { added: string[]; removed: string[] }) => void;
  onDone: () => void;
}) {
  const val = row.computed?.[field.id];
  const link = val && typeof val === 'object' && !Array.isArray(val) && 'rows' in val ? (val as LinkValue) : undefined;
  const owner = field.config.owner === true;
  return (
    <LinkPicker
      field={field}
      target={field.config.target_table_id ? ctx.table.linked[field.config.target_table_id] : undefined}
      rowId={row.id}
      selected={link?.rows ?? []}
      multiple={field.config.multiple === true}
      locale={ctx.locale}
      people={ctx.people}
      currencies={ctx.currencies}
      canClear={owner || (link?.total ?? 0) <= (link?.rows.length ?? 0)}
      onCancel={onDone}
      onDone={(r) => {
        if (r.added.length > 0 || r.removed.length > 0) onSave(owner ? r.ids : { added: r.added, removed: r.removed });
        onDone();
      }}
    />
  );
}
