'use client';

import { Fragment, useEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { ChevronDown, Maximize2, Plus } from 'lucide-react';
import { moveTarget } from '@/lib/erp/columnMove';
import { displayCell, erpLabel } from '@/lib/erp/format';
import { TYPE_ICONS } from '@/lib/erp/fieldTypes';
import type { ErpField, ErpRow, GridPrefs } from '@/lib/erp/types';
import { Tag, optionTone } from '../ui/Tag';
import { cn } from '@/lib/utils';
import { CellView, isNumeric } from './CellView';
import { rowNumberSize } from './rowNumber';
import type { CellPos, GridExtensions, TableCtx } from './types';

type Props = {
  ctx: TableCtx;
  ext: GridExtensions;
  prefs: GridPrefs;
  fields: ErpField[]; // visible columns, primary first
  total: number;
  page: number;
  pageSize: number;
  loading: boolean;
  /** Grouped view: a bar before each run of rows with the same value (rows come sorted by it). */
  group?: GroupBy;
};

export type GroupBy = {
  field: ErpField;
  /** Group key ('' = empty) → rows in the whole filtered set. */
  counts: Map<string, number>;
  collapsed: Set<string>;
  onToggle: (key: string) => void;
};

/** The group a row belongs to: its raw value as text, '' when empty (a cleared yes/no is empty too). */
export function groupKey(row: ErpRow, f: ErpField): string {
  const v = row.cells[f.id];
  if (v === undefined || v === null || v === '' || v === false) return '';
  return String(v);
}

export function Grid({ ctx, ext, prefs, fields, total, page, pageSize, loading, group }: Props) {
  const t = useTranslations('erp.grid');
  const tEdit = useTranslations('erp.edit');
  const tRow = useTranslations('erp.row');
  const tLinks = useTranslations('erp.links');
  const tFormulas = useTranslations('erp.formulas');
  const { table, rows, locale, selected, setSelected } = ctx;
  const rtl = locale === 'fa';
  const primary = table.fields.find((f) => f.id === table.primary_field_id);
  const offset = (page - 1) * pageSize;
  const sel = ext.rowSelection;
  // Row column: the number, with the row's checkbox over it on hover, focus or once picked.
  const rnWidth = `max(44px, ${rowNumberSize(offset + rows.length, { select: false, open: false }).column})`;
  const openWidth = ext.onOpenRow ? '36px' : '0px';
  const primaryStart = `calc(${rnWidth} + ${openWidth})`;
  const nf = new Intl.NumberFormat(locale === 'fa' ? 'fa-IR' : 'en-US', { useGrouping: false });

  const wrapRef = useRef<HTMLDivElement>(null);
  const focusNext = useRef(false);
  // Column reorder (builders): mouse drag past 5px, touch after a 400ms press, or Alt+arrows.
  const theadRef = useRef<HTMLTableSectionElement>(null);
  const colDrag = useRef<{ id: string; el: HTMLElement; pointerId: number; x0: number; y0: number; touch: boolean; active: boolean; timer?: number } | null>(null);
  const [dragCol, setDragCol] = useState<{ id: string; at: number } | null>(null);
  const refocusCol = useRef<string | null>(null);
  const ids = fields.map((f) => f.id);

  // Drop position from the pointer: before the first visible column whose middle is past it
  // (never before the pinned primary column, index 0).
  const insertAtX = (x: number) => {
    for (let i = 1; i < fields.length; i++) {
      const r = theadRef.current?.querySelector<HTMLElement>(`th[data-col="${fields[i].id}"]`)?.getBoundingClientRect();
      if (r && (rtl ? x > r.left + r.width / 2 : x < r.left + r.width / 2)) return i;
    }
    return fields.length;
  };
  const moveCol = (id: string, at: number) => {
    const to = moveTarget(table.fields, ids, id, at);
    if (to !== null) void ext.moveColumn?.(id, to);
    return to !== null;
  };
  const endColDrag = (x: number | null) => {
    const d = colDrag.current;
    colDrag.current = null;
    if (!d) return;
    window.clearTimeout(d.timer);
    if (d.active && x !== null) moveCol(d.id, insertAtX(x));
    setDragCol(null);
  };
  const dropAt = dragCol && moveTarget(table.fields, ids, dragCol.id, dragCol.at) !== null ? dragCol.at : null;

  // A touch drag must not scroll the grid. The listener sits on the header from the start:
  // a touch that began with no blocking listener under it may send uncancelable moves.
  useEffect(() => {
    const el = theadRef.current;
    if (!el || !ext.moveColumn) return;
    const block = (e: TouchEvent) => { if (colDrag.current?.active && e.cancelable) e.preventDefault(); };
    el.addEventListener('touchmove', block, { passive: false });
    return () => el.removeEventListener('touchmove', block);
  }, [ext.moveColumn]);

  // After an Alt+arrow move the header re-renders in its new place: keep focus on its menu.
  useEffect(() => {
    const id = refocusCol.current;
    if (!id) return;
    refocusCol.current = null;
    theadRef.current?.querySelector<HTMLElement>(`th[data-col="${id}"] [aria-haspopup="menu"]`)?.focus();
  }, [fields]);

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

  const sortedBy = prefs.sort[0];

  return (
    <div className="flex min-h-0 flex-1 flex-col">
      <div aria-hidden="true" className="h-0.5 shrink-0 overflow-hidden">
        {loading && <div className="h-full w-1/3 bg-primary motion-safe:animate-pulse" />}
      </div>
      <div ref={wrapRef} className="min-h-0 flex-1 overflow-auto">
        <table
          role="grid"
          aria-rowcount={total + 1}
          aria-colcount={fields.length + 1 + (ext.onOpenRow ? 1 : 0)}
          aria-busy={loading}
          className="data-table erp-grid text-13"
          // Columns size to their content and the table always fills the page (owner, 2026-12-07);
          // a table wider than the page scrolls inside its own box.
          style={{ width: '100%', tableLayout: 'auto' }}
        >
          <thead ref={theadRef}>
            <tr role="row" aria-rowindex={1}>
              <th
                scope="col"
                role="columnheader"
                className="sticky start-0 top-0 z-30 !px-0 text-center"
                style={{ width: rnWidth, minWidth: rnWidth }}
              >
                {t('rowHeader')}
              </th>
              {ext.onOpenRow && (
                <th scope="col" role="columnheader" className="sticky top-0 z-30 !px-0" style={{ width: openWidth, minWidth: openWidth, insetInlineStart: rnWidth }}>
                  <span className="sr-only">{t('openCol')}</span>
                </th>
              )}
              {fields.map((f, ci) => {
                const Icon = TYPE_ICONS[f.type];
                const isPrimary = f.id === table.primary_field_id;
                const sortDir = sortedBy?.field === f.id ? sortedBy.dir : null;
                const movable = !!ext.moveColumn && !isPrimary;
                // The `…` menu is portalled, but React still bubbles its events here: act only on the
                // header's own DOM, and never on its buttons (menu trigger).
                const notHeader = (e: React.SyntheticEvent<HTMLElement>) =>
                  !e.currentTarget.contains(e.target as Node) || (e.target as HTMLElement).closest('button') !== null;
                const fromHeader = (e: React.SyntheticEvent<HTMLElement>) => e.currentTarget.contains(e.target as Node);
                return (
                  <th
                    key={f.id}
                    data-col={f.id}
                    scope="col"
                    role="columnheader"
                    aria-sort={sortDir === 'asc' ? 'ascending' : sortDir === 'desc' ? 'descending' : undefined}
                    aria-description={f.type === 'lookup' || f.type === 'rollup' ? tLinks('computed') : f.type === 'formula' ? tFormulas('computed') : undefined}
                    // Headers always sit at the start side (owner, 2026-12-02); number cells stay at the end.
                    className={cn(
                      'sticky top-0 z-20 whitespace-nowrap text-start',
                      isPrimary && 'z-30',
                      movable && 'cursor-grab select-none [-webkit-touch-callout:none]',
                      dragCol?.id === f.id && 'cursor-grabbing opacity-60',
                    )}
                    style={isPrimary ? { insetInlineStart: primaryStart } : undefined}
                    onDoubleClick={(e) => { if (ext.editColumn && !notHeader(e)) ext.editColumn(f); }}
                    onKeyDown={(e) => {
                      if (!movable || !fromHeader(e) || !e.altKey || e.ctrlKey || e.metaKey || (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight')) return;
                      e.preventDefault();
                      const later = (e.key === 'ArrowRight') !== rtl;
                      if (moveCol(f.id, later ? ci + 2 : ci - 1)) refocusCol.current = f.id;
                    }}
                    onContextMenu={(e) => { if (colDrag.current?.touch) e.preventDefault(); }}
                    onPointerDown={(e) => {
                      if (!movable || e.button !== 0 || notHeader(e)) return;
                      const d = {
                        id: f.id, el: e.currentTarget, pointerId: e.pointerId, x0: e.clientX, y0: e.clientY,
                        touch: e.pointerType !== 'mouse', active: false, timer: undefined as number | undefined,
                      };
                      colDrag.current = d;
                      if (d.touch) {
                        d.timer = window.setTimeout(() => {
                          if (colDrag.current !== d) return;
                          d.active = true;
                          try { d.el.setPointerCapture(d.pointerId); } catch { /* pointer already gone */ }
                          setDragCol({ id: d.id, at: ci });
                        }, 400);
                      }
                    }}
                    onPointerMove={(e) => {
                      const d = colDrag.current;
                      if (!d || d.pointerId !== e.pointerId) return;
                      if (!d.active) {
                        const moved = Math.abs(e.clientX - d.x0) + Math.abs(e.clientY - d.y0);
                        if (d.touch) { if (moved > 8) endColDrag(null); return; } // a swipe before the press ends scrolls
                        if (moved < 5) return;
                        d.active = true;
                        d.el.setPointerCapture(e.pointerId);
                      }
                      setDragCol({ id: d.id, at: insertAtX(e.clientX) });
                    }}
                    onPointerUp={(e) => { if (colDrag.current?.pointerId === e.pointerId) endColDrag(e.clientX); }}
                    onPointerCancel={() => endColDrag(null)}
                  >
                    {dropAt === ci && <span aria-hidden="true" className="pointer-events-none absolute inset-y-0 start-0 w-0.5 bg-primary" />}
                    {dropAt === fields.length && ci === fields.length - 1 && (
                      <span aria-hidden="true" className="pointer-events-none absolute inset-y-0 end-0 w-0.5 bg-primary" />
                    )}
                    {/* Name at the start, tag + … menu pinned to the end of the header. */}
                    <span className="flex w-full items-center gap-1.5">
                      <Icon className="size-3.5 shrink-0" aria-hidden="true" />
                      <span className="flex-1" title={ext.editColumn ? t(movable ? 'headerHintMove' : 'headerHint') : undefined}>
                        {erpLabel(f, ctx.locale)}
                      </span>
                      {ext.headerMenu && <span className="flex shrink-0 items-center gap-1">{ext.headerMenu(f)}</span>}
                    </span>
                  </th>
                );
              })}
              {ext.onAddField && (
                <th scope="col" role="columnheader" className="sticky top-0 z-20 w-0 !px-1.5 text-start">
                  <button
                    type="button"
                    onClick={ext.onAddField}
                    className="erp-add-col inline-flex h-8 items-center gap-1.5 whitespace-nowrap rounded-sm px-2.5 font-medium leading-none text-primary outline-none hover:bg-secondary focus-visible:ring-[3px] focus-visible:ring-ring/50"
                  >
                    <Plus className="size-4 shrink-0" aria-hidden="true" />
                    <span className="leading-none">{t('addColumn')}</span>
                  </button>
                </th>
              )}
            </tr>
          </thead>
          <tbody>
            {rows.map((row, ri) => {
              const gk = group ? groupKey(row, group.field) : null;
              const bar = group && gk !== null && (ri === 0 || groupKey(rows[ri - 1], group.field) !== gk)
                ? <GroupBar key={`g:${gk}`} group={group} k={gk} row={row} ctx={ctx} span={fields.length + 1 + (ext.onOpenRow ? 1 : 0) + (ext.onAddField ? 1 : 0)} />
                : null;
              if (group && gk !== null && group.collapsed.has(gk)) return bar;
              const name = (primary && displayCell(primary, row.cells[primary.id], {
                locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places, cells: row.cells,
              })) || tRow('untitled');
              return (
                <Fragment key={row.id}>
                {bar}
                <tr role="row" aria-rowindex={ri + 2} aria-selected={sel ? sel.selected.has(row.id) : undefined}>
                  <th
                    scope="row"
                    role="rowheader"
                    className="group/rn sticky start-0 z-10 !px-0 text-center font-normal tabular-nums text-muted-foreground text-xs"
                    style={{ width: rnWidth, minWidth: rnWidth }}
                  >
                    <span className="relative inline-flex min-w-6 items-center justify-center">
                      <span className={cn(sel && (sel.selected.has(row.id) ? 'invisible' : 'group-hover/rn:invisible group-has-[:focus-visible]/rn:invisible'))}>
                        {nf.format(offset + ri + 1)}
                      </span>
                      {sel && (
                        <input
                          type="checkbox"
                          className={cn('absolute inset-0 m-auto size-4 accent-primary',
                            !sel.selected.has(row.id) && 'opacity-0 group-hover/rn:opacity-100 focus-visible:opacity-100')}
                          aria-label={tEdit('selectRow', { name })}
                          checked={sel.selected.has(row.id)}
                          onChange={() => {
                            const next = new Set(sel.selected);
                            if (!next.delete(row.id)) next.add(row.id);
                            sel.onChange(next);
                          }}
                        />
                      )}
                    </span>
                  </th>
                  {ext.onOpenRow && (
                    <td className="sticky z-10 !px-0 text-center" style={{ width: openWidth, minWidth: openWidth, insetInlineStart: rnWidth }}>
                      <button
                        type="button"
                        aria-label={tEdit('openRow', { name })}
                        onClick={() => ext.onOpenRow?.(row.id)}
                        className="inline-flex size-7 items-center justify-center rounded-sm text-muted-foreground outline-none hover:bg-secondary hover:text-primary focus-visible:ring-[3px] focus-visible:ring-ring/50"
                      >
                        <Maximize2 className="size-3.5" aria-hidden="true" />
                      </button>
                    </td>
                  )}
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
                        style={isPrimary ? { insetInlineStart: primaryStart } : undefined}
                        onFocus={() => { if (!isSel) setSelected({ rowId: row.id, fieldId: f.id }); }}
                        onKeyDown={(e) => onCellKey(e, ri, ci)}
                        onDoubleClick={() => ext.startEdit?.({ rowId: row.id, fieldId: f.id })}
                      >
                        {editing && ext.renderEditor
                          ? ext.renderEditor(row, f)
                          : (
                            // A long value stops widening its column here; the rest is cut with an ellipsis.
                            <div className="max-w-80 truncate">
                              <CellView
                                row={row}
                                field={f}
                                locale={locale}
                                people={ctx.people}
                                currencies={ctx.currencies}
                                fields={table.fields}
                                linked={table.linked}
                                onOpenLinked={ext.onOpenLinked}
                              />
                            </div>
                          )}
                        {ext.renderCellNote?.(row, f)}
                      </td>
                    );
                  })}
                  {ext.onAddField && <td aria-hidden="true" />}
                </tr>
                </Fragment>
              );
            })}
          </tbody>
        </table>
        {ext.addRow && (
          <button
            type="button"
            disabled={ext.adding}
            onClick={() => void ext.addRow?.()}
            className="m-0.5 ms-1 inline-flex h-9 items-center gap-1.5 rounded-sm px-2.5 text-13 text-foreground/80 outline-none hover:bg-band focus-visible:ring-[3px] focus-visible:ring-ring/50 disabled:opacity-60"
          >
            <Plus className="size-4" aria-hidden="true" />
            {tEdit('addRow')}
          </button>
        )}
      </div>
    </div>
  );
}

function GroupBar({ group, k, row, ctx, span }: { group: GroupBy; k: string; row: ErpRow; ctx: TableCtx; span: number }) {
  const t = useTranslations('erp.views');
  const { field } = group;
  const open = !group.collapsed.has(k);
  const opt = field.type === 'single_select' ? field.config?.options?.find((o) => o.id === k) : undefined;
  const text = k === ''
    ? t('emptyValue')
    : displayCell(field, row.cells[field.id], { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places, cells: row.cells });
  const n = group.counts.get(k);
  const nf = new Intl.NumberFormat(ctx.locale === 'fa' ? 'fa-IR' : 'en-US');
  return (
    <tr className="erp-group-bar">
      <td colSpan={span} className="!h-10 !border-b !border-border !bg-band !px-2">
        <button
          type="button"
          aria-expanded={open}
          aria-label={open ? t('collapse', { value: text }) : t('expand', { value: text })}
          onClick={() => group.onToggle(k)}
          className="sticky start-2 inline-flex items-center gap-2 rounded-sm px-1 py-1 outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50"
        >
          <ChevronDown className={cn('size-4 text-muted-foreground transition-transform', !open && '-rotate-90 rtl:rotate-90')} aria-hidden="true" />
          <span className="text-11 font-semibold uppercase tracking-wide text-muted-foreground">{erpLabel(field, ctx.locale)}</span>
          {k === '' ? <span className="text-13 text-muted-foreground">{text}</span>
            : <Tag tone={opt ? optionTone(opt.color) : 'neutral'}>{text}</Tag>}
          {n !== undefined && <span className="text-xs tabular-nums text-muted-foreground">{nf.format(n)}</span>}
        </button>
      </td>
    </tr>
  );
}
