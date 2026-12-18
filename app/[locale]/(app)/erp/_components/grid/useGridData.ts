'use client';

import { useCallback, useEffect, useMemo, useState } from 'react';
import { erpRows } from '@/lib/actions/erp';
import { activeFilter } from '@/lib/erp/prefs';
import { rowsPrefs } from '@/lib/erp/views';
import { toQuery } from '@/lib/erp/query';
import type { ErpError, ErpRow, GridPrefs, Person } from '@/lib/erp/types';

export const PAGE_SIZE = 100;

type Loaded = { key: string; rows: ErpRow[]; total: number; totals?: Record<string, Record<string, number>>; groups?: { v: string | null; n: number }[] };
type Failed = { key: string; error: Pick<ErpError, 'code' | 'reason'> };

/**
 * One page of rows for the current prefs / search / page. The previous rows stay in `rows`
 * while the next ones load (`loading`), so the grid never blanks or loses its scroll position.
 */
/**
 * `sumField`: a number / money field summed over the whole filtered set (grid footer). A grouped view
 * sorts by its group field first and asks for the group counts. `enabled` false (calendar) loads nothing.
 */
export function useGridData(tableId: string, prefs: GridPrefs, search: string, page: number, sumField: string | null = null, enabled = true) {
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const [failed, setFailed] = useState<Failed | null>(null);
  const [people, setPeople] = useState<Record<string, Person>>({});
  const [nonce, setNonce] = useState(0);

  const group = prefs.kind === 'group' && prefs.group ? prefs.group : null;
  const query = useMemo(
    () => ({
      ...toQuery(rowsPrefs({ ...prefs, filter: activeFilter(prefs) }), search, page, PAGE_SIZE),
      ...(sumField ? { totals: [sumField] } : {}),
      ...(group ? { group } : {}),
    }),
    // Hidden columns do not change which rows come back.
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [prefs.sort, prefs.filter, search, page, sumField, group],
  );
  const key = useMemo(() => JSON.stringify([tableId, query, nonce]), [tableId, query, nonce]);

  useEffect(() => {
    if (!enabled) return;
    let live = true;
    void erpRows(tableId, query).then((r) => {
      if (!live) return;
      if (r.ok) {
        setLoaded({ key, rows: r.data.rows, total: r.data.total, totals: r.data.totals, groups: r.data.groups });
        setPeople((p) => ({ ...p, ...r.data.people }));
        setFailed(null);
      } else {
        setFailed({ key, error: { code: r.code, reason: r.reason } });
      }
    });
    return () => { live = false; };
  }, [key, tableId, query, enabled]);

  const addPeople = useCallback((p: Record<string, Person>) => setPeople((cur) => ({ ...cur, ...p })), []);
  const setRows = useCallback(
    // A row added or removed here also changes the total, or the count and pager stay behind.
    (fn: (rows: ErpRow[]) => ErpRow[]) => setLoaded((d) => {
      if (!d) return d;
      const rows = fn(d.rows);
      return { ...d, rows, total: d.total + rows.length - d.rows.length };
    }),
    [],
  );
  const refetch = useCallback(() => setNonce((n) => n + 1), []);

  const error = failed?.key === key ? failed.error : null;
  return {
    rows: loaded?.rows ?? [],
    total: loaded?.total ?? 0,
    totals: loaded?.totals,
    groups: loaded?.groups,
    people,
    addPeople,
    setRows,
    refetch,
    error,
    /** First load: nothing to show yet. */
    initial: loaded === null && !error,
    /** A request for the current key is in flight (previous rows still shown). */
    loading: loaded?.key !== key && !error,
  };
}
