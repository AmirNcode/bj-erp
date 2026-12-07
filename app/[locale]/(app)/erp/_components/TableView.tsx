'use client';

import { useCallback, useMemo, useRef, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { TableSkeleton } from '@/components/Skeletons';
import { erpTable, saveGridPrefs } from '@/lib/actions/erp';
import { fieldName } from '@/lib/erp/format';
import { activeFilter, applyPrefsChange, changesRows, type PrefsChange } from '@/lib/erp/prefs';
import { emptyPrefs } from '@/lib/erp/query';
import type { ErpTable, GridPrefs } from '@/lib/erp/types';
import { PageHeader } from '../../_components/PageHeader';
import { useViewAs } from '../../_components/ViewAsContext';
import { useErpBoot } from './ErpBootContext';
import { Grid } from './grid/Grid';
import { GridToolbar } from './grid/GridToolbar';
import { Pager } from './grid/Pager';
import { PhoneList } from './grid/PhoneList';
import { LinkedTablesContext, type CellPos, type TableCtx } from './grid/types';
import { PAGE_SIZE, useGridData } from './grid/useGridData';
import { useTableExtensions } from './useTableExtensions';

export function TableView({ initialTable }: { initialTable: ErpTable }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const viewAs = useViewAs();

  const [table, setTable] = useState(initialTable);
  const [prefs, setPrefs] = useState<GridPrefs>(initialTable.prefs ?? emptyPrefs());
  const prefsRef = useRef(prefs);
  const saveChain = useRef<Promise<unknown>>(Promise.resolve());
  const [search, setSearch] = useState('');
  const [searchEpoch, setSearchEpoch] = useState(0);
  const [page, setPage] = useState(1);
  const [selected, setSelected] = useState<CellPos | null>(null);

  const data = useGridData(table.id, prefs, search, page);
  const { refetch } = data;

  const fields = useMemo(
    () => table.fields.filter((f) => f.active).sort((a, b) => a.position - b.position),
    [table.fields],
  );
  const primaryId = table.primary_field_id;
  const visible = useMemo(() => {
    const primary = fields.find((f) => f.id === primaryId);
    const rest = fields.filter((f) => f.id !== primaryId && !prefs.hidden.includes(f.id));
    return primary ? [primary, ...rest] : rest;
  }, [fields, primaryId, prefs.hidden]);

  const commit = useCallback((next: GridPrefs) => {
    prefsRef.current = next;
    setPrefs(next);
    if (viewAs) return;
    // Saved in order, in the background; a failure only means the view is not remembered.
    const saved = { ...next, filter: activeFilter(next) };
    saveChain.current = saveChain.current.then(() => saveGridPrefs(table.id, saved)).catch(() => undefined);
  }, [table.id, viewAs]);

  const change = useCallback((c: PrefsChange) => {
    if (c.kind === 'hide_toggle' && c.field === primaryId) return;
    const next = applyPrefsChange(prefsRef.current, c);
    if (next === prefsRef.current) return;
    if (changesRows(c)) setPage(1);
    commit(next);
  }, [commit, primaryId]);

  const clearFilters = (alsoSort: boolean) => {
    const cur = prefsRef.current;
    setPage(1);
    setSearch('');
    setSearchEpoch((n) => n + 1);
    commit({ ...cur, sort: alsoSort ? [] : cur.sort, filter: { ...cur.filter, conds: [] } });
  };

  const reloadTable = useCallback(async () => {
    const r = await erpTable(table.id);
    if (r.ok) setTable(r.data);
    refetch();
  }, [table.id, refetch]);

  const canEdit = table.access === 'edit' && !viewAs;
  const ctx: TableCtx = {
    table,
    reloadTable,
    rows: data.rows,
    setRows: data.setRows,
    refetch,
    people: data.people,
    addPeople: data.addPeople,
    currencies: boot.currencies,
    locale,
    selected,
    setSelected,
    canEdit,
    canBuild: table.build && !viewAs,
    hideField: (id) => change({ kind: 'hide_toggle', field: id }),
  };
  const ext = useTableExtensions(ctx);

  const mod = boot.modules.find((m) => m.id === table.module_id);
  const filtered = search !== '' || activeFilter(prefs).conds.length > 0;
  const badQuery = data.error?.reason === 'bad_query';
  const empty = !data.initial && !data.loading && !data.error && data.rows.length === 0;

  return (
    <LinkedTablesContext.Provider value={table.linked ?? {}}>
      <div>
        {mod && (
          <Link
            href={`/${rawLocale}/erp`}
            className="relative mb-2 inline-flex items-center gap-1 rounded-sm text-sm text-primary underline-offset-4 outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50"
          >
            {t('grid.moduleLink', { module: fieldName(mod, locale) })}
            <LinkPending />
          </Link>
        )}
        <PageHeader title={fieldName(table, locale)} action={ext.headerActions} />
      </div>

      <GridToolbar
        fields={fields}
        primaryId={primaryId}
        prefs={prefs}
        onChange={change}
        search={search}
        searchEpoch={searchEpoch}
        onSearch={(s) => { setSearch(s); setPage(1); }}
        total={data.total}
        locale={locale}
        currencies={boot.currencies}
        people={data.people}
        addPeople={data.addPeople}
        ext={ext}
      />

      {data.error && (
        <div role="alert" className="flex flex-wrap items-center gap-3 text-sm text-destructive">
          <span>{badQuery ? t('errors.bad_query') : t('grid.loadError')}</span>
          {badQuery ? (
            <Button type="button" variant="outline" className="max-md:h-11" onClick={() => clearFilters(true)}>
              {t('grid.clearFilters')}
            </Button>
          ) : (
            <Button type="button" variant="outline" className="max-md:h-11" onClick={refetch}>
              {t('grid.retry')}
            </Button>
          )}
        </div>
      )}

      {(data.initial || (data.loading && data.rows.length === 0)) && <TableSkeleton rows={10} cols={Math.min(6, visible.length || 4)} />}

      {empty && (
        <div className="flex max-w-prose flex-col items-start gap-2 py-6">
          {filtered ? (
            <>
              <p className="font-semibold">{t('grid.emptyFiltered')}</p>
              <Button type="button" variant="outline" className="max-md:h-11" onClick={() => clearFilters(false)}>
                {t('grid.clearFilters')}
              </Button>
            </>
          ) : (
            <>
              <p className="font-semibold">{t('grid.emptyTable')}</p>
              <p className="text-sm text-muted-foreground">
                {canEdit ? t('grid.emptyTableEdit') : t('grid.emptyTableView')}
              </p>
            </>
          )}
        </div>
      )}

      {data.rows.length > 0 && (
        <>
          <div className="hidden min-w-0 md:block">
            <Grid
              ctx={ctx}
              ext={ext}
              prefs={prefs}
              fields={visible}
              total={data.total}
              page={page}
              pageSize={PAGE_SIZE}
              loading={data.loading}
            />
          </div>
          <div className="min-w-0 md:hidden" aria-busy={data.loading}>
            <PhoneList
              rows={data.rows}
              fields={visible}
              primaryId={primaryId}
              locale={locale}
              people={data.people}
              currencies={boot.currencies}
              linked={table.linked}
              onOpenRow={ext.onOpenRow}
            />
          </div>
        </>
      )}

      <Pager page={page} pageSize={PAGE_SIZE} total={data.total} locale={locale} onPage={setPage} />
      {ext.overlays}
    </LinkedTablesContext.Provider>
  );
}
