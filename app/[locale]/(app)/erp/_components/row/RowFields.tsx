'use client';

import { useCallback, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Loader2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { deleteRows } from '@/lib/actions/erp';
import { cellOf, displayCell, erpLabel, formatRial } from '@/lib/erp/format';
import { isComputed } from '@/lib/erp/links';
import { isAutomatic, type CellValue, type ErpRow, type LinkDelta } from '@/lib/erp/types';
import { CellEditor } from '../grid/CellEditor';
import { CellView, RatingStars, TextLink } from '../grid/CellView';
import { DeleteRowsDialog } from '../grid/DeleteRowsDialog';
import { ConflictNote } from '../grid/ConflictNote';
import type { TableCtx } from '../grid/types';
import { cellKey, useRowSave } from '../grid/useRowSave';
import { LinkList } from './LinkList';

/** Text of the row's primary value, for the panel title and the delete confirm. */
export function rowTitle(ctx: TableCtx, row: ErpRow): string {
  const f = ctx.table.fields.find((x) => x.id === ctx.table.primary_field_id);
  if (!f) return '';
  if (f.type === 'auto_number') return row.auto_no === null ? '' : String(row.auto_no);
  return displayCell(f, cellOf(f, row), { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places, cells: row.cells });
}

/** Every active field as a labelled form row; saves per field like the grid. */
export function RowFields({ ctx, row, onRow, onDeleted, onOpenLinked }: {
  ctx: TableCtx; row: ErpRow; onRow: (row: ErpRow) => void; onDeleted: () => void;
  onOpenLinked: (rowId: string, tableId: string) => void;
}) {
  const t = useTranslations('erp');
  const { canEdit, table } = ctx;
  const mine = useRef<Record<string, CellValue | null>>({});
  const rs = useRowSave({ schemaVersion: table.schema_version, fields: table.fields, onRow, onSchemaChanged: () => void ctx.reloadTable(),
    people: ctx.people, addPeople: ctx.addPeople, tableId: table.id, refetch: ctx.refetch });
  const [confirm, setConfirm] = useState(false);
  const linkMine = useRef<Record<string, string[] | LinkDelta>>({});

  const doSave = useCallback(async (fieldId: string, value: CellValue | null) => {
    const outcome = await rs.save(row, fieldId, value);
    if (outcome === 'conflict') mine.current[cellKey(row.id, fieldId)] = value;
  }, [rs, row]);

  const saveLink = useCallback(async (fieldId: string, value: string[] | LinkDelta) => {
    const outcome = await rs.save(row, fieldId, value, { link: true });
    if (outcome === 'conflict') linkMine.current[cellKey(row.id, fieldId)] = value;
  }, [rs, row]);

  const confirmDelete = async () => {
    const r = await deleteRows([row.id]);
    if (r.ok) {
      ctx.setRows((rows) => rows.filter((x) => x.id !== row.id));
      ctx.refetch();
      onDeleted();
    }
    return r;
  };

  const fields = table.fields.filter((f) => f.active).sort((a, b) => a.position - b.position);
  const dctx = { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places, cells: row.cells };

  return (
    <div className="grid gap-5">
      {fields.map((f) => {
        const name = erpLabel(f, ctx.locale);
        const key = cellKey(row.id, f.id);
        if (f.type === 'auto_number') {
          return (
            <div key={f.id} className="grid gap-1.5">
              <span className="text-sm font-medium">{name}</span>
              <p className="text-sm tabular-nums">{row.auto_no ?? '—'}</p>
              <p className="text-xs text-muted-foreground">{t('row.autoNumber')}</p>
            </div>
          );
        }
        if (f.type === 'lookup' || f.type === 'rollup' || f.type === 'formula') {
          return (
            <div key={f.id} className="grid gap-1.5">
              <span className="text-sm font-medium">{name}</span>
              <div className="text-sm">
                <CellView row={row} field={f} locale={ctx.locale} people={ctx.people} currencies={ctx.currencies}
                  fields={table.fields} linked={table.linked} onOpenLinked={onOpenLinked} />
              </div>
              <p className="text-xs text-muted-foreground">{f.type === 'formula' ? t('formulas.computed') : t('links.computed')}</p>
            </div>
          );
        }
        if (isComputed(f.type)) {
          const lk = cellKey(row.id, f.id);
          const lconflict = rs.conflicts[lk];
          const lerr = rs.errors[lk];
          return (
            <div key={f.id} className="grid gap-1">
              <LinkList row={row} field={f} ctx={ctx} readOnly={!canEdit} saving={rs.pending.has(lk)}
                save={(v) => saveLink(f.id, v)} onOpenLinked={onOpenLinked} />
              {lconflict && (
                <ConflictNote
                  item={lconflict}
                  field={f}
                  ctx={ctx}
                  onKeepTheirs={() => rs.keepTheirs(row, f.id)}
                  onUseMine={() => void rs.retryMine(row, f.id, linkMine.current[lk] ?? [], { link: true })}
                />
              )}
              {lerr && !lconflict && (
                <p role="alert" className="text-sm text-destructive">
                  {rs.texts[lk] ?? (lerr === 'unknown' ? t('edit.saveFailed') : t(`errors.${lerr}`))}
                </p>
              )}
            </div>
          );
        }
        if (isAutomatic(f.type)) {
          return (
            <div key={f.id} className="grid gap-1.5">
              <span className="text-sm font-medium">{name}</span>
              <p className="text-sm tabular-nums">{displayCell(f, cellOf(f, row), dctx) || '—'}</p>
              <p className="text-xs text-muted-foreground">{t('build.automaticNote')}</p>
            </div>
          );
        }
        if (!canEdit) {
          const raw = row.cells[f.id];
          if ((f.type === 'email' || f.type === 'url' || f.type === 'phone') && typeof raw === 'string' && raw) {
            return (
              <div key={f.id} className="grid gap-1.5">
                <span className="text-sm font-medium">{name}</span>
                <div className="text-sm"><TextLink type={f.type} value={raw} /></div>
              </div>
            );
          }
          if (f.type === 'rating' && typeof raw === 'number') {
            return (
              <div key={f.id} className="grid gap-1.5">
                <span className="text-sm font-medium">{name}</span>
                <div><RatingStars value={raw} max={f.config?.max ?? 5} locale={ctx.locale} /></div>
              </div>
            );
          }
          const text = f.type === 'checkbox'
            ? (row.cells[f.id] === true ? t('grid.checked') : t('grid.unchecked'))
            : displayCell(f, row.cells[f.id], dctx);
          const rial = f.type === 'money' && f.config?.show_rial ? row.rial?.[f.id] : undefined;
          return (
            <div key={f.id} className="grid gap-1.5">
              <span className="text-sm font-medium">{name}</span>
              <p className="whitespace-pre-wrap break-words text-sm">
                {text || <span className="text-muted-foreground">—</span>}
              </p>
              {rial && <p className="text-xs text-muted-foreground">{t('grid.inRials', { value: formatRial(rial, ctx.locale) })}</p>}
            </div>
          );
        }
        const conflict = rs.conflicts[key];
        const err = rs.errors[key];
        return (
          <div key={f.id} className="grid gap-1">
            <CellEditor
              row={row}
              field={f}
              ctx={ctx}
              variant="form"
              save={(v) => void doSave(f.id, v)}
              onRow={onRow}
              onDone={() => {}}
            />
            {conflict && (
              <ConflictNote
                item={conflict}
                field={f}
                ctx={ctx}
                onKeepTheirs={() => rs.keepTheirs(row, f.id)}
                onUseMine={() => void rs.retryMine(row, f.id, mine.current[key] ?? null)}
              />
            )}
            {err && !conflict && (
              <p role="alert" className="text-sm text-destructive">
                {rs.texts[key] ?? (err === 'unknown' ? t('edit.saveFailed') : t(`errors.${err}`))}
              </p>
            )}
            {rs.pending.has(key) && (
              <span role="status" className="inline-flex items-center text-muted-foreground">
                <Loader2 className="size-3.5 motion-safe:animate-spin" aria-hidden="true" />
                <span className="sr-only">{t('edit.saving')}</span>
              </span>
            )}
          </div>
        );
      })}

      {canEdit && (
        <div className="mt-2 border-t border-border pt-5">
          <Button type="button" variant="outline" className="text-destructive max-md:h-11" onClick={() => setConfirm(true)}>
            {t('row.deleteRow')}
          </Button>
        </div>
      )}

      <DeleteRowsDialog
        open={confirm}
        onOpenChange={setConfirm}
        ids={[row.id]}
        rowName={() => rowTitle(ctx, row) || t('row.untitled')}
        onConfirm={confirmDelete}
      />
    </div>
  );
}
