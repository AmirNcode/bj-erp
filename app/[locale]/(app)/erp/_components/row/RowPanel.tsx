'use client';

import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { FormSkeleton } from '@/components/Skeletons';
import { erpRow } from '@/lib/actions/erp';
import type { ErpRow } from '@/lib/erp/types';
import { tabClass, tabListClass } from '@/lib/ui/tabs';
import { ModalContent } from '../ErpModal';
import type { TableCtx } from '../grid/types';
import { RowFields, rowTitle } from './RowFields';
import { RowHistory } from './RowHistory';

type Tab = 'fields' | 'history';
type Load = { id: string; row: ErpRow } | { id: string; failed: true } | null;

/**
 * Side sheet for one row (spec §8). The grid stays mounted underneath, so its scroll position
 * survives. Each tab keeps its own scroll while hidden.
 */
export function RowPanel({ ctx, rowId, onClose }: { ctx: TableCtx; rowId: string; onClose: () => void }) {
  const t = useTranslations('erp');
  const [load, setLoad] = useState<Load>(null);
  const [nonce, setNonce] = useState(0);
  const [tab, setTab] = useState<Tab>('fields');
  const [visited, setVisited] = useState<Set<Tab>>(() => new Set(['fields']));
  const scrolls = useRef<Record<Tab, number>>({ fields: 0, history: 0 });
  const bodies = useRef<Record<Tab, HTMLDivElement | null>>({ fields: null, history: null });
  const cb = useRef({ addPeople: ctx.addPeople, onClose });
  useEffect(() => { cb.current = { addPeople: ctx.addPeople, onClose }; });

  useEffect(() => {
    let live = true;
    void erpRow(rowId).then((r) => {
      if (!live) return;
      if (r.ok) {
        cb.current.addPeople(r.data.people);
        setLoad({ id: rowId, row: r.data.row });
      } else if (r.code === 'not_found') {
        toast.error(t('errors.not_found'));
        cb.current.onClose();
      } else setLoad({ id: rowId, failed: true });
    });
    return () => { live = false; };
  }, [rowId, nonce, t]);

  useLayoutEffect(() => {
    const el = bodies.current[tab];
    if (el) el.scrollTop = scrolls.current[tab];
  }, [tab, load]);

  const onRow = useCallback((row: ErpRow) => {
    setLoad((cur) => (cur && 'row' in cur && cur.id === row.id ? { id: row.id, row } : cur));
    ctx.setRows((rows) => rows.map((r) => (r.id === row.id ? row : r)));
  }, [ctx]);

  const current = load && load.id === rowId ? load : null;
  const row = current && 'row' in current ? current.row : null;
  const failed = current !== null && 'failed' in current;
  const title = row ? rowTitle(ctx, row) || t('row.untitled') : t('row.untitled');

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
          <DialogTitle className="break-words text-lg">{title}</DialogTitle>
          <DialogDescription className="sr-only">{ctx.table.name_fa}</DialogDescription>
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
        {!failed && !row && <div className="px-4 py-4"><FormSkeleton /></div>}
        {row && (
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
              <RowFields ctx={ctx} row={row} onRow={onRow} onDeleted={onClose} />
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
                <RowHistory ctx={ctx} rowId={row.id} version={row.version} />
              </div>
            )}
          </>
        )}
      </ModalContent>
    </Dialog>
  );
}
