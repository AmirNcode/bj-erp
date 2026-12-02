'use client';

import { useCallback, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Loader2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { deleteRows } from '@/lib/actions/erp';
import { displayCell, fieldName, formatRial } from '@/lib/erp/format';
import type { CellValue, ErpError, ErpRow } from '@/lib/erp/types';
import { CellEditor } from '../grid/CellEditor';
import { ConflictNote } from '../grid/ConflictNote';
import type { TableCtx } from '../grid/types';
import { cellKey, useRowSave } from '../grid/useRowSave';
import { ModalContent } from '../ErpModal';

/** Text of the row's primary value, for the panel title and the delete confirm. */
export function rowTitle(ctx: TableCtx, row: ErpRow): string {
  const f = ctx.table.fields.find((x) => x.id === ctx.table.primary_field_id);
  if (!f) return '';
  if (f.type === 'auto_number') return row.auto_no === null ? '' : String(row.auto_no);
  return displayCell(f, row.cells[f.id], { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, cells: row.cells });
}

const errorText = (t: ReturnType<typeof useTranslations>, e: ErpError) =>
  e.reason && e.reason !== 'cell' && e.reason !== 'schema' ? t(`errors.${e.reason}`)
    : e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only' ? t(`errors.${e.code}`)
      : t('errors.unknown');

/** Every active field as a labelled form row; saves per field like the grid. */
export function RowFields({ ctx, row, onRow, onDeleted }: {
  ctx: TableCtx; row: ErpRow; onRow: (row: ErpRow) => void; onDeleted: () => void;
}) {
  const t = useTranslations('erp');
  const { canEdit, table } = ctx;
  const mine = useRef<Record<string, CellValue | null>>({});
  const rs = useRowSave({ schemaVersion: table.schema_version, onRow, onSchemaChanged: () => void ctx.reloadTable() });
  const [confirm, setConfirm] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);

  const doSave = useCallback(async (fieldId: string, value: CellValue | null) => {
    const outcome = await rs.save(row, fieldId, value);
    if (outcome === 'conflict') mine.current[cellKey(row.id, fieldId)] = value;
  }, [rs, row]);

  const remove = async () => {
    setDeleting(true);
    setAlert(null);
    const r = await deleteRows([row.id]);
    setDeleting(false);
    if (!r.ok) {
      setAlert(errorText(t, r));
      return;
    }
    ctx.setRows((rows) => rows.filter((x) => x.id !== row.id));
    ctx.refetch();
    setConfirm(false);
    onDeleted();
  };

  const fields = table.fields.filter((f) => f.active).sort((a, b) => a.position - b.position);
  const dctx = { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, cells: row.cells };

  return (
    <div className="grid gap-5">
      {fields.map((f) => {
        const name = fieldName(f, ctx.locale);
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
        if (!canEdit) {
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
                {err === 'unknown' ? t('edit.saveFailed') : t(`errors.${err}`)}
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
          <Button type="button" variant="outline" className="text-destructive max-md:h-11" onClick={() => { setAlert(null); setConfirm(true); }}>
            {t('row.deleteRow')}
          </Button>
        </div>
      )}

      <Dialog open={confirm} onOpenChange={(o) => { if (!deleting) setConfirm(o); }}>
        <ModalContent>
          <DialogHeader>
            <DialogTitle>{t('row.deleteRowTitle', { name: rowTitle(ctx, row) || t('row.untitled') })}</DialogTitle>
            <DialogDescription>{t('row.deleteRowBody')}</DialogDescription>
          </DialogHeader>
          {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setConfirm(false)} disabled={deleting}>
              {t('common.cancel')}
            </Button>
            <Button type="button" variant="destructive" pending={deleting} onClick={remove}>
              {t('row.deleteRow')}
            </Button>
          </DialogFooter>
        </ModalContent>
      </Dialog>
    </div>
  );
}
