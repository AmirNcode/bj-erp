'use client';

import { useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import {
  AlignLeft, Banknote, CalendarDays, CircleChevronDown, Coins, Hash, ListChecks, ListOrdered, Maximize2, MoreHorizontal, SquareCheck, Type, User,
} from 'lucide-react';
import { Button } from '@/components/ui/button';
import { displayCell, fieldName } from '@/lib/erp/format';
import { MAX_WIDTH, MIN_WIDTH } from '@/lib/erp/prefs';
import type { ErpField, FieldType, GridPrefs } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { CellView, isNumeric } from './CellView';
import type { CellPos, GridExtensions, TableCtx } from './types';

const ICONS: Record<FieldType, React.ComponentType<{ className?: string; 'aria-hidden'?: boolean | 'true' }>> = {
  text: Type, long_text: AlignLeft, number: Hash, money: Banknote, currency: Coins, date: CalendarDays,
  single_select: CircleChevronDown, multi_select: ListChecks, checkbox: SquareCheck, person: User, auto_number: ListOrdered,
};

const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';

const clampPx = (px: number) => Math.min(MAX_WIDTH, Math.max(MIN_WIDTH, Math.round(px)));

type Props = {
  ctx: TableCtx;
  ext: GridExtensions;
  prefs: GridPrefs;
  fields: ErpField[]; // visible columns, primary first
  total: number;
  page: number;
  pageSize: number;
  loading: boolean;
  onWidth: (fieldId: string, px: number) => void;
};

export function Grid({ ctx, ext, prefs, fields, total, page, pageSize, loading, onWidth }: Props) {
  const t = useTranslations('erp.grid');
  const tEdit = useTranslations('erp.edit');
  const tRow = useTranslations('erp.row');
  const { table, rows, locale, selected, setSelected } = ctx;
  const rtl = locale === 'fa';
  const primary = table.fields.find((f) => f.id === table.primary_field_id);
  const autoField = table.fields.find((f) => f.type === 'auto_number' && f.active);
  const offset = (page - 1) * pageSize;
  const sel = ext.rowSelection;
  // Padding + checkbox + fixed number slot (none with an auto-number field: its column shows it) + open button.
  const rnWidth = Math.max(64, 24 + (sel ? 28 : 0) + (autoField ? 0 : 48) + (ext.onOpenRow ? 32 : 0));

  const wrapRef = useRef<HTMLDivElement>(null);
  const focusNext = useRef(false);
  const drag = useRef<{ field: string; x0: number; px0: number } | null>(null);
  const [live, setLive] = useState<{ field: string; px: number } | null>(null);

  const widthOf = (f: ErpField) =>
    live?.field === f.id ? live.px : prefs.widths[f.id] ?? (f.id === table.primary_field_id ? 220 : 180);
  const widthMenu = (f: ErpField) => {
    const w = widthOf(f);
    const steps = {
      wider: w < MAX_WIDTH ? () => onWidth(f.id, clampPx(w + 20)) : undefined,
      narrower: w > MIN_WIDTH ? () => onWidth(f.id, clampPx(w - 20)) : undefined,
    };
    if (ext.headerMenu) return ext.headerMenu(f, steps);
    return (
      <DropdownMenu.Root>
        <DropdownMenu.Trigger asChild>
          <Button variant="ghost" size="icon-sm" aria-label={t('columnWidthMenu', { name: fieldName(f, ctx.locale) })} className="shrink-0 max-md:size-11">
            <MoreHorizontal aria-hidden="true" />
          </Button>
        </DropdownMenu.Trigger>
        <DropdownMenu.Portal>
          <DropdownMenu.Content align="start" sideOffset={4} className="z-50 min-w-52 rounded-lg border bg-popover p-1 font-normal text-popover-foreground">
            <DropdownMenu.Label className="px-3 py-1 text-xs text-muted-foreground">{t('columnSize')}</DropdownMenu.Label>
            {steps.wider && <DropdownMenu.Item className={menuItem} onSelect={(e) => { e.preventDefault(); steps.wider?.(); }}>{t('columnWider')}</DropdownMenu.Item>}
            {steps.narrower && <DropdownMenu.Item className={menuItem} onSelect={(e) => { e.preventDefault(); steps.narrower?.(); }}>{t('columnNarrower')}</DropdownMenu.Item>}
          </DropdownMenu.Content>
        </DropdownMenu.Portal>
      </DropdownMenu.Root>
    );
  };
  const tableWidth = rnWidth + fields.reduce((n, f) => n + widthOf(f), 0);

  // Paging scrolls the grid back to its top.
  useEffect(() => { wrapRef.current?.scrollTo({ top: 0 }); }, [page]);

  // Keyboard moves ask for focus once the new selection has rendered.
  useEffect(() => {
    if (!focusNext.current || !selected) return;
    focusNext.current = false;
    wrapRef.current?.querySelector<HTMLElement>(`[data-cell="${selected.rowId}|${selected.fieldId}"]`)?.focus();
  }, [selected]);

  const anchor: CellPos | null =
    selected && rows.some((r) => r.id === selected.rowId) && fields.some((f) => f.id === selected.fieldId)
      ? selected
      : rows[0] && fields[0] ? { rowId: rows[0].id, fieldId: fields[0].id } : null;

  const go = (ri: number, ci: number) => {
    const r = rows[Math.max(0, Math.min(rows.length - 1, ri))];
    const f = fields[Math.max(0, Math.min(fields.length - 1, ci))];
    focusNext.current = true;
    setSelected({ rowId: r.id, fieldId: f.id });
  };

  const onCellKey = (e: React.KeyboardEvent, ri: number, ci: number) => {
    const row = rows[ri];
    const field = fields[ci];
    if (ext.editing && ext.editing.rowId === row.id && ext.editing.fieldId === field.id) return; // the editor owns the keys
    if (ext.onCellKey?.(e, row, field)) return;
    if (e.altKey || e.ctrlKey || e.metaKey) return;
    switch (e.key) {
      case 'ArrowDown': e.preventDefault(); go(ri + 1, ci); break;
      case 'ArrowUp': e.preventDefault(); go(ri - 1, ci); break;
      // Logical directions: in right-to-left the left arrow reaches the next column.
      case 'ArrowRight': e.preventDefault(); go(ri, ci + (rtl ? -1 : 1)); break;
      case 'ArrowLeft': e.preventDefault(); go(ri, ci + (rtl ? 1 : -1)); break;
      case 'Home': e.preventDefault(); go(ri, 0); break;
      case 'End': e.preventDefault(); go(ri, fields.length - 1); break;
      case 'Enter':
      case 'F2':
        if (ext.startEdit) { e.preventDefault(); ext.startEdit({ rowId: row.id, fieldId: field.id }); }
        break;
    }
  };

  const allOnPage = !!sel && rows.length > 0 && rows.every((r) => sel.selected.has(r.id));
  const sortedBy = prefs.sort[0];

  return (
    <div className="flex flex-col">
      <div aria-hidden="true" className="h-0.5 overflow-hidden">
        {loading && <div className="h-full w-1/3 bg-primary motion-safe:animate-pulse" />}
      </div>
      <div ref={wrapRef} className="max-h-[75dvh] overflow-auto border-b border-border">
        <table
          role="grid"
          aria-rowcount={total + 1}
          aria-colcount={fields.length + 1}
          aria-busy={loading}
          className="data-table [&_td]:px-3 [&_td]:py-2 [&_th]:px-3 [&_th]:py-2.5"
          style={{ width: tableWidth, tableLayout: 'fixed' }}
        >
          <colgroup>
            <col style={{ width: rnWidth }} />
            {fields.map((f) => <col key={f.id} style={{ width: widthOf(f) }} />)}
          </colgroup>
          <thead>
            <tr role="row" aria-rowindex={1}>
              <th
                scope="col"
                role="columnheader"
                className="sticky start-0 top-0 z-30 text-start"
              >
                <span className="flex items-center gap-2">
                  {sel && (
                    <input
                      type="checkbox"
                      className="size-4 accent-primary"
                      aria-label={tEdit('selectAll')}
                      checked={allOnPage}
                      onChange={() => sel.onChange(allOnPage ? new Set() : new Set(rows.map((r) => r.id)))}
                    />
                  )}
                  {t('rowNo')}
                </span>
              </th>
              {fields.map((f) => {
                const Icon = ICONS[f.type];
                const isPrimary = f.id === table.primary_field_id;
                const sortDir = sortedBy?.field === f.id ? sortedBy.dir : null;
                return (
                  <th
                    key={f.id}
                    scope="col"
                    role="columnheader"
                    aria-sort={sortDir === 'asc' ? 'ascending' : sortDir === 'desc' ? 'descending' : undefined}
                    className={cn(
                      'sticky top-0 z-20 overflow-hidden',
                      isPrimary && 'z-30',
                      isNumeric(f) ? 'text-end' : 'text-start',
                    )}
                    style={isPrimary ? { insetInlineStart: rnWidth } : undefined}
                  >
                    <span className={cn('flex items-center gap-1.5 pe-3', isNumeric(f) && 'justify-end')}>
                      <Icon className="size-3.5 shrink-0" aria-hidden="true" />
                      <span className="truncate">{fieldName(f, ctx.locale)}</span>
                      {widthMenu(f)}
                    </span>
                    <button
                      type="button"
                      tabIndex={-1}
                      aria-label={`${t('columnSize')}: ${fieldName(f, ctx.locale)}`}
                      className="absolute inset-y-0 end-0 w-2 cursor-col-resize touch-none outline-none hover:bg-primary/30 focus-visible:bg-primary/50"
                      onPointerDown={(e) => {
                        e.currentTarget.setPointerCapture(e.pointerId);
                        drag.current = { field: f.id, x0: e.clientX, px0: widthOf(f) };
                      }}
                      onPointerMove={(e) => {
                        const d = drag.current;
                        if (!d) return;
                        setLive({ field: d.field, px: clampPx(d.px0 + (e.clientX - d.x0) * (rtl ? -1 : 1)) });
                      }}
                      onPointerUp={(e) => {
                        const d = drag.current;
                        drag.current = null;
                        if (!d) return;
                        const px = clampPx(d.px0 + (e.clientX - d.x0) * (rtl ? -1 : 1));
                        setLive(null);
                        if (px !== d.px0) onWidth(d.field, px);
                      }}
                    />
                  </th>
                );
              })}
            </tr>
          </thead>
          <tbody className="divide-y divide-border">
            {rows.map((row, ri) => {
              const name = (primary && displayCell(primary, row.cells[primary.id], {
                locale, people: ctx.people, currencies: ctx.currencies, cells: row.cells,
              })) || tRow('untitled');
              return (
                <tr key={row.id} role="row" aria-rowindex={ri + 2} aria-selected={sel ? sel.selected.has(row.id) : undefined}>
                  <th
                    scope="row"
                    role="rowheader"
                    className="sticky start-0 z-10 bg-background text-start font-normal tabular-nums"
                  >
                    <span className="flex items-center gap-2">
                      {sel && (
                        <input
                          type="checkbox"
                          className="size-4 accent-primary"
                          aria-label={tEdit('selectRow', { name })}
                          checked={sel.selected.has(row.id)}
                          onChange={() => {
                            const next = new Set(sel.selected);
                            if (!next.delete(row.id)) next.add(row.id);
                            sel.onChange(next);
                          }}
                        />
                      )}
                      {!autoField && (
                        <span className="w-10 shrink-0 text-muted-foreground">
                          {new Intl.NumberFormat(locale === 'fa' ? 'fa-IR' : 'en-US', { useGrouping: false })
                            .format(offset + ri + 1)}
                        </span>
                      )}
                      {ext.onOpenRow && (
                        <Button
                          type="button"
                          variant="ghost"
                          size="icon-sm"
                          aria-label={tEdit('openRow', { name })}
                          onClick={() => ext.onOpenRow?.(row.id)}
                        >
                          <Maximize2 className="size-4" aria-hidden="true" />
                        </Button>
                      )}
                    </span>
                  </th>
                  {fields.map((f, ci) => {
                    const isSel = selected?.rowId === row.id && selected.fieldId === f.id;
                    const isAnchor = anchor?.rowId === row.id && anchor.fieldId === f.id;
                    const editing = ext.editing?.rowId === row.id && ext.editing.fieldId === f.id;
                    const isPrimary = f.id === table.primary_field_id;
                    return (
                      <td
                        key={f.id}
                        role="gridcell"
                        data-cell={`${row.id}|${f.id}`}
                        tabIndex={isAnchor ? 0 : -1}
                        aria-selected={isSel}
                        className={cn(
                          'overflow-hidden whitespace-nowrap',
                          isPrimary && 'sticky z-10 bg-background',
                          isSel ? 'outline-2 -outline-offset-2 outline-solid outline-primary' : 'outline-none',
                          isNumeric(f) && 'text-end',
                        )}
                        style={isPrimary ? { insetInlineStart: rnWidth } : undefined}
                        onFocus={() => { if (!isSel) setSelected({ rowId: row.id, fieldId: f.id }); }}
                        onKeyDown={(e) => onCellKey(e, ri, ci)}
                        onDoubleClick={() => ext.startEdit?.({ rowId: row.id, fieldId: f.id })}
                      >
                        {editing && ext.renderEditor
                          ? ext.renderEditor(row, f)
                          : <CellView row={row} field={f} locale={locale} people={ctx.people} currencies={ctx.currencies} />}
                        {ext.renderCellNote?.(row, f)}
                      </td>
                    );
                  })}
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    </div>
  );
}
