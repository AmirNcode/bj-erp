'use client';

import { erpLabel } from '@/lib/erp/format';
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { ArrowLeft, ArrowRight } from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { FormSkeleton } from '@/components/Skeletons';
import { LinkPending } from '@/components/LinkPending';
import { erpRow, erpSeen } from '@/lib/actions/erp';
import { popPanel, pushPanel, topPanel, type PanelEntry } from '@/lib/erp/panelStack';
import type { ErpRow, RowDetail } from '@/lib/erp/types';
import { tabClass, tabListClass } from '@/lib/ui/tabs';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useErpBoot } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';
import type { TableCtx } from '../grid/types';
import { RowFields, rowTitle } from './RowFields';
import { RowHistory } from './RowHistory';
import { linkedCtx } from './linkedCtx';

type Tab = 'fields' | 'history';
type Load = { id: string; detail: RowDetail } | { id: string; failed: true } | null;

/**
 * Side sheet for one row (spec §8). The grid stays mounted underneath, so its scroll position
 * survives. Each tab keeps its own scroll while hidden.
 */
export function RowPanel({ ctx, rowId, onClose }: { ctx: TableCtx; rowId: string; onClose: () => void }) {
  const t = useTranslations('erp');
  const tc = useTranslations('erp.common');
  const rawLocale = useLocale();
  const viewAs = useViewAs();
  const boot = useErpBoot();
  const [stack, setStack] = useState<PanelEntry[]>(() => [{ rowId, tableId: '' }]);
  const top = topPanel(stack) ?? { rowId, tableId: '' };
  const topId = top.rowId;
  const [load, setLoad] = useState<Load>(null);
  const [nonce, setNonce] = useState(0);
  const [tab, setTab] = useState<Tab>('fields');
  const [visited, setVisited] = useState<Set<Tab>>(() => new Set(['fields']));
  const scrolls = useRef<Record<Tab, number>>({ fields: 0, history: 0 });
  const bodies = useRef<Record<Tab, HTMLDivElement | null>>({ fields: null, history: null });
  const [dirty, setDirty] = useState(false);
  const cb = useRef({ addPeople: ctx.addPeople, onClose, refetch: ctx.refetch, dirty });
  useEffect(() => { cb.current = { addPeople: ctx.addPeople, onClose, refetch: ctx.refetch, dirty }; });

  // A save in a row of another table leaves the grid's own rows stale: refetch once when the panel closes.
  useEffect(() => () => { if (cb.current.dirty) cb.current.refetch(); }, []);

  useEffect(() => {
    let live = true;
    void erpRow(topId).then((r) => {
      if (!live) return;
      if (r.ok) {
        cb.current.addPeople(r.data.people);
        setLoad({ id: topId, detail: r.data });
      } else if (r.code === 'not_found') {
        toast.error(t('errors.not_found'));
        setStack((s) => {
          if (s.length > 1) return popPanel(s);
          cb.current.onClose();
          return s;
        });
      } else setLoad({ id: topId, failed: true });
    });
    return () => { live = false; };
  }, [topId, nonce, t]);

  useLayoutEffect(() => {
    const el = bodies.current[tab];
    if (el) el.scrollTop = scrolls.current[tab];
  }, [tab, load]);

  const current = load && load.id === topId ? load : null;
  const detail = current && 'detail' in current ? current.detail : null;
  const row = detail ? detail.row : null;
  const failed = current !== null && 'failed' in current;

  // Opening a row counts as seeing it (assigned work): once per row, never under View as; the answer is ignored.
  const seenRows = useRef<Set<string>>(new Set());
  const rowId0 = row?.id;
  useEffect(() => {
    if (!rowId0 || viewAs !== null || seenRows.current.has(rowId0)) return;
    seenRows.current.add(rowId0);
    void Promise.resolve(erpSeen(rowId0)).catch(() => {});
  }, [rowId0, viewAs]);

  const onSaved = useCallback(() => setDirty(true), []);
  const reload = useCallback(async () => { setNonce((n) => n + 1); }, []);
  const ectx = useMemo(
    () => (detail ? linkedCtx(ctx, detail, viewAs !== null, { onSaved, reload }) : null),
    [ctx, detail, viewAs, onSaved, reload],
  );
  const foreign = detail !== null && detail.table.id !== ctx.table.id;

  const onRow = useCallback((next: ErpRow) => {
    setLoad((cur) => (cur && 'detail' in cur && cur.id === next.id ? { id: next.id, detail: { ...cur.detail, row: next } } : cur));
    if (ectx) ectx.setRows((rows) => rows.map((r) => (r.id === next.id ? next : r)));
  }, [ectx]);

  const resetView = () => {
    scrolls.current = { fields: 0, history: 0 };
    setTab('fields');
    setVisited(new Set(['fields']));
  };
  const openLinked = useCallback((id: string, tableId: string) => {
    resetView();
    setStack((s) => pushPanel(s, { rowId: id, tableId }));
  }, []);
  const back = () => {
    resetView();
    setStack((s) => popPanel(s));
  };
  const deleted = () => {
    if (stack.length > 1) back();
    else onClose();
  };

  const tableName = detail ? erpLabel(detail.table, ctx.locale) : '';
  const rowName = row && ectx ? rowTitle(ectx, row) || t('row.untitled') : t('row.untitled');
  const title = foreign ? `${tableName} · ${rowName}` : rowName;
  const BackIcon = rawLocale === 'fa' ? ArrowRight : ArrowLeft;
  const rowTable = detail ? boot.tables.find((x) => x.id === detail.table.id) : undefined;
  // Form holders may update only rows they created or are assigned to (SQL erp_row_mine); edit holders any row.
  const mine = !!row && !!detail && ((row.created_by === boot.me && !row.by_rule) || detail.table.fields.some((f) => {
    if (f.type !== 'person' || !f.active || !f.config?.assign) return false;
    const v = row.cells[f.id];
    return v === boot.me || (Array.isArray(v) && (v as string[]).includes(boot.me));
  }));
  const updateForms = row && detail && viewAs === null
    && (boot.caps.build || rowTable?.access === 'edit' || (rowTable?.access === 'form' && mine))
    ? boot.forms.filter((f) => f.table_id === detail.table.id && f.active && f.kind === 'update').sort((a, b) => a.position - b.position)
    : [];
  const canOpenTable = foreign && detail !== null && boot.tables.some((x) => x.id === detail.table.id);

  const pick = (next: Tab) => {
    const el = bodies.current[tab];
    if (el) scrolls.current[tab] = el.scrollTop;
    setVisited((v) => new Set(v).add(next));
    setTab(next);
  };

  const tabs: { id: Tab; label: string }[] = [
    { id: 'fields', label: t('row.tabFields') },
    { id: 'history', label: t('row.tabHistory') },
  ];

  return (
    <Dialog open onOpenChange={(o) => { if (!o) onClose(); }}>
      <ModalContent
        closeLabel={t('row.close')}
        aria-describedby={undefined}
        className="inset-y-0 end-0 start-auto top-0 flex h-dvh w-full max-w-none translate-x-0 translate-y-0 flex-col gap-0 rounded-none border-0 border-s border-border p-0 shadow-none rtl:translate-x-0 sm:max-w-none md:max-w-lg data-[state=closed]:zoom-out-100 data-[state=open]:zoom-in-100"
      >
        <DialogHeader className="gap-1 px-4 pb-3 pe-12 pt-4 text-start">
          {(stack.length > 1 || canOpenTable || updateForms.length > 0) && (
            <div className="flex flex-wrap items-center gap-2">
              {stack.length > 1 && (
                <Button type="button" variant="outline" size="sm" className="max-md:h-11" onClick={back}>
                  <BackIcon className="size-4" aria-hidden="true" />
                  {tc('back')}
                </Button>
              )}
              {canOpenTable && detail && (
                <Button asChild variant="outline" size="sm" className="max-md:h-11">
                  <Link href={`/${rawLocale}/erp/t/${detail.table.id}`}>
                    {t('links.openTable')}
                    <LinkPending />
                  </Link>
                </Button>
              )}
              {row && updateForms.length > 0 && (
                <DropdownMenu.Root>
                  <DropdownMenu.Trigger asChild>
                    <Button type="button" variant="outline" size="sm" className="max-md:h-11">{t('forms.updateWith')}</Button>
                  </DropdownMenu.Trigger>
                  <DropdownMenu.Portal>
                    <DropdownMenu.Content align="start" sideOffset={4} className="z-[60] min-w-48 rounded-lg border bg-popover p-1 text-popover-foreground">
                      {updateForms.map((f) => (
                        <DropdownMenu.Item key={f.id} asChild>
                          <Link
                            href={`/${rawLocale}/erp/f/${f.id}?row=${row.id}`}
                            className="flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground"
                          >
                            {erpLabel(f, ctx.locale)}
                          </Link>
                        </DropdownMenu.Item>
                      ))}
                    </DropdownMenu.Content>
                  </DropdownMenu.Portal>
                </DropdownMenu.Root>
              )}
            </div>
          )}
          <DialogTitle className="break-words text-lg">{title}</DialogTitle>
          <DialogDescription className="sr-only">{foreign ? tableName : erpLabel(ctx.table, ctx.locale)}</DialogDescription>
          {detail && !detail.can_edit && <p className="text-sm text-muted-foreground">{t('links.readOnly')}</p>}
        </DialogHeader>
        <div role="tablist" aria-label={title} className={`${tabListClass} px-4`}>
          {tabs.map((x) => (
            <button
              key={x.id}
              type="button"
              role="tab"
              id={`row-tab-${x.id}`}
              aria-selected={tab === x.id}
              aria-controls={`row-panel-${x.id}`}
              className={tabClass(tab === x.id)}
              onClick={() => pick(x.id)}
            >
              {x.label}
            </button>
          ))}
        </div>

        {failed && (
          <div className="grid gap-3 px-4 py-4">
            <p role="alert" className="text-sm text-destructive">{t('row.loadError')}</p>
            <Button type="button" variant="outline" className="justify-self-start max-md:h-11" onClick={() => { setLoad(null); setNonce((n) => n + 1); }}>
              {t('grid.retry')}
            </Button>
          </div>
        )}
        {!failed && !(row && ectx) && <div className="px-4 py-4"><FormSkeleton /></div>}
        {row && ectx && (
          <>
            <div
              role="tabpanel"
              id="row-panel-fields"
              aria-labelledby="row-tab-fields"
              hidden={tab !== 'fields'}
              ref={(el) => { bodies.current.fields = el; }}
              onScroll={(e) => { scrolls.current.fields = e.currentTarget.scrollTop; }}
              className="min-h-0 flex-1 overflow-y-auto px-4 py-4"
            >
              {ectx && <RowFields ctx={ectx} row={row} onRow={onRow} onDeleted={deleted} onOpenLinked={openLinked} />}
            </div>
            {visited.has('history') && (
              <div
                role="tabpanel"
                id="row-panel-history"
                aria-labelledby="row-tab-history"
                hidden={tab !== 'history'}
                ref={(el) => { bodies.current.history = el; }}
                onScroll={(e) => { scrolls.current.history = e.currentTarget.scrollTop; }}
                className="min-h-0 flex-1 overflow-y-auto px-4 py-4"
              >
                <RowHistory ctx={ectx} rowId={row.id} version={row.version} />
              </div>
            )}
          </>
        )}
      </ModalContent>
    </Dialog>
  );
}
