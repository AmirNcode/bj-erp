'use client';

import { useCallback, useRef } from 'react';
import { usePathname, useRouter, useSearchParams } from 'next/navigation';
import type { TableCtx } from '../grid/types';
import { RowPanel } from './RowPanel';

/**
 * The open row lives in the URL (`?row=<id>`), so the browser's back button closes the panel.
 * Closing goes back when this page opened it, else drops the param in place.
 */
export function useRowPanel(ctx: TableCtx): { open: (rowId: string) => void; openLinked: (rowId: string, tableId: string) => void; sheet: React.ReactNode } {
  const router = useRouter();
  const pathname = usePathname();
  const params = useSearchParams();
  const rowId = params.get('row');
  const pushed = useRef(false);

  const url = useCallback((id: string | null) => {
    const next = new URLSearchParams(params.toString());
    if (id) next.set('row', id);
    else next.delete('row');
    const qs = next.toString();
    return qs ? `${pathname}?${qs}` : pathname;
  }, [params, pathname]);

  const open = useCallback((id: string) => {
    pushed.current = true;
    router.push(url(id), { scroll: false });
  }, [router, url]);

  const close = useCallback(() => {
    if (pushed.current) {
      pushed.current = false;
      router.back();
    } else router.replace(url(null), { scroll: false });
  }, [router, url]);

  // A linked row opens the same way, whatever its table: the panel learns the table from the row.
  const openLinked = useCallback((id: string) => open(id), [open]);

  return { open, openLinked, sheet: rowId ? <RowPanel key={rowId} ctx={ctx} rowId={rowId} onClose={close} /> : null };
}
