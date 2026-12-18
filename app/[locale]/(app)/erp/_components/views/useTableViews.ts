'use client';

import { useCallback, useRef, useState } from 'react';
import { deleteView, saveGridPrefs, saveView } from '@/lib/actions/erp';
import { activeFilter } from '@/lib/erp/prefs';
import { emptyPrefs } from '@/lib/erp/query';
import { personalPrefs, viewConfig, viewState, type ViewState } from '@/lib/erp/views';
import type { ErpResult, ErpTable, ErpView, GridPrefs, ViewKind } from '@/lib/erp/types';

export type NewView = { shared: boolean; name_en: string; name_fa: string | null; kind: ViewKind; group: string | null; date: string | null };

const clean = (p: GridPrefs): GridPrefs => ({ ...p, filter: activeFilter(p) });

/**
 * Saved views of one table (docs/ERP-UI.md §5.4) and where each change is saved:
 * - no view: the person's own settings, as before views;
 * - their own view, or a shared view for a builder: into the view (everyone using it sees the change);
 * - a shared view for staff: their own copy (`tweaked`), with Reset / Save as my view.
 * Under View as nothing is saved.
 */
export function useTableViews(table: ErpTable, canBuild: boolean, readOnly: boolean) {
  const [views, setViews] = useState<ErpView[]>(table.views ?? []);
  const [st, setSt] = useState<ViewState>(() => viewState(table, canBuild));
  const stRef = useRef(st);
  const chain = useRef<Promise<unknown>>(Promise.resolve());
  const queue = (fn: () => Promise<unknown>) => {
    if (readOnly) return;
    // In order, in the background; a failure only means the choice is not remembered.
    chain.current = chain.current.then(fn).catch(() => undefined);
  };
  const put = (next: ViewState) => { stRef.current = next; setSt(next); };

  const commit = useCallback((next: GridPrefs) => {
    const cur = stRef.current;
    if (cur.mode === 'default') {
      put({ ...cur, prefs: next });
      queue(() => saveGridPrefs(table.id, clean(next)));
    } else if (cur.mode === 'owner' && cur.view) {
      const view = { ...cur.view, config: viewConfig(clean(next)) };
      put({ ...cur, view, prefs: next });
      setViews((vs) => vs.map((v) => (v.id === view.id ? view : v)));
      queue(() => saveView({ id: view.id, config: view.config }));
    } else {
      put({ ...cur, tweaked: true, prefs: next });
      queue(() => saveGridPrefs(table.id, personalPrefs(cur, clean(next), true)));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [table.id, readOnly]);

  const pickIn = useCallback((list: ErpView[], id: string | null) => {
    const own: GridPrefs = id ? { ...emptyPrefs(), view_id: id } : emptyPrefs();
    put(viewState({ prefs: own, views: list }, canBuild));
    queue(() => saveGridPrefs(table.id, own));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [table.id, canBuild, readOnly]);

  const pick = useCallback((id: string | null) => pickIn(views, id), [pickIn, views]);

  /** A new view starts from what the page shows now. */
  const create = useCallback(async (v: NewView): Promise<ErpResult<ErpView>> => {
    const config = { ...viewConfig(clean(stRef.current.prefs)), kind: v.kind, group: v.group, date: v.date };
    const r = await saveView({ table_id: table.id, shared: v.shared, name_en: v.name_en, name_fa: v.name_fa, config });
    if (r.ok) {
      const list = [...views, r.data];
      setViews(list);
      pickIn(list, r.data.id);
    }
    return r;
  }, [table.id, views, pickIn]);

  const rename = useCallback(async (id: string, name_en: string, name_fa: string | null) => {
    const r = await saveView({ id, name_en, name_fa });
    if (r.ok) {
      setViews((vs) => vs.map((v) => (v.id === id ? r.data : v)));
      if (stRef.current.view?.id === id) put({ ...stRef.current, view: r.data });
    }
    return r;
  }, []);

  const remove = useCallback(async (id: string) => {
    const r = await deleteView(id);
    if (r.ok) {
      const list = views.filter((v) => v.id !== id);
      setViews(list);
      if (stRef.current.view?.id === id) pickIn(list, null);
    }
    return r;
  }, [views, pickIn]);

  const reset = useCallback(() => { if (stRef.current.view) pick(stRef.current.view.id); }, [pick]);

  return { views, state: st, prefs: st.prefs, commit, pick, create, rename, remove, reset };
}
