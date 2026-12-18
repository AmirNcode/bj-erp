'use client';

import { useCallback, useMemo, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { TableSkeleton } from '@/components/Skeletons';
import { erpTable, saveGridPrefs } from '@/lib/actions/erp';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import { sumFieldOf, totalParts } from '@/lib/erp/tableView';
import { activeFilter, applyPrefsChange, changesRows, visibleFields, type PrefsChange } from '@/lib/erp/prefs';
import { emptyPrefs } from '@/lib/erp/query';
import { isAutomatic, type ErpTable, type GridPrefs } from '@/lib/erp/types';
import { useViewAs } from '../../_components/ViewAsContext';
import { useErpBoot } from './ErpBootContext';
import { Grid } from './grid/Grid';
import { GridToolbar } from './grid/GridToolbar';
import { Pager } from './grid/Pager';
import { PhoneList } from './grid/PhoneList';
import { LinkedTablesContext, type CellPos, type TableCtx } from './grid/types';
import { PAGE_SIZE, useGridData } from './grid/useGridData';
import { useTableExtensions } from './useTableExtensions';
import { NewRecordPanel } from './row/NewRecordPanel';
import { Tag } from './ui/Tag';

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
  const [newOpen, setNewOpen] = useState(false);

  const fields = useMemo(
    () => table.fields.filter((f) => f.active).sort((a, b) => a.position - b.position),
    [table.fields],
  );
  const primaryId = table.primary_field_id;
  const visible = useMemo(() => visibleFields(fields, prefs, primaryId), [fields, prefs, primaryId]);
  const sumField = sumFieldOf(visible);

  const data = useGridData(table.id, prefs, search, page, sumField?.id ?? null);
  const { refetch } = data;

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
    places: boot.places,
    locale,
    selected,
    setSelected,
    canEdit,
    canBuild: table.build && !viewAs,
    hideField: (id) => {
      const f = table.fields.find((x) => x.id === id);
      change({ kind: 'hide_toggle', field: id, automatic: f ? isAutomatic(f.type) : false });
    },
  };
  const ext = useTableExtensions(ctx);

  const filtered = search !== '' || activeFilter(prefs).conds.length > 0;
  const badQuery = data.error?.reason === 'bad_query';
  const empty = !data.initial && !data.loading && !data.error && data.rows.length === 0;
  const n = (v: number) => (locale === 'fa' ? (formatNumber(v, 0, 'fa') as unknown as number) : v);
  const records = t('grid.records', { n: n(data.total) });
  const sum = sumField ? totalParts(sumField, data.totals?.[sumField.id], boot.currencies, locale) : [];
  const newButton = ext.createWith ? (
    <Button type="button" size="sm" onClick={() => setNewOpen(true)} className="ms-1 h-8">
      <Plus aria-hidden="true" />
      {t('grid.newRecord')}
    </Button>
  ) : null;
  const viewOnly = table.access === 'view' || viewAs !== null ? <Tag className="ms-1">{t('grid.viewOnly')}</Tag> : null;

  return (
    <LinkedTablesContext.Provider value={table.linked ?? {}}>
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
        end={<>{newButton}{viewOnly}{ext.headerActions}</>}
      />
      {ext.createWith && (
        <Button type="button" onClick={() => setNewOpen(true)} className="mt-3 h-11 w-full md:hidden">
          <Plus aria-hidden="true" />
          {t('grid.newRecord')}
        </Button>
      )}

      {data.error && (
        <div role="alert" className="flex flex-wrap items-center gap-3 py-3 text-sm text-destructive md:px-5">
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

      {(data.initial || (data.loading && data.rows.length === 0)) && (
        <div className="py-3 md:px-5"><TableSkeleton rows={10} cols={Math.min(6, visible.length || 4)} /></div>
      )}

      {empty && (
        <div className="flex max-w-prose flex-col items-start gap-2 py-6 md:px-5">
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
          <div className="hidden min-h-0 min-w-0 flex-1 flex-col bg-[#FAFBFC] md:flex">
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
            <div className="flex h-9 shrink-0 items-center justify-between gap-4 border-t border-border bg-background px-3 text-xs text-muted-foreground">
              <span className="tabular-nums" aria-live="polite">{records}</span>
              {data.total > PAGE_SIZE && <Pager page={page} pageSize={PAGE_SIZE} total={data.total} locale={locale} onPage={setPage} compact />}
              {sumField && sum.length > 0 ? (
                <span className="tabular-nums">
                  {t('grid.sumOf', { field: erpLabel(sumField, locale) })}{' '}
                  <strong className="font-semibold text-foreground">{sum.join(' · ')}</strong>
                </span>
              ) : <span />}
            </div>
          </div>
          <div className="mt-3 min-w-0 md:hidden" aria-busy={data.loading}>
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
            <p className="mt-3 text-center text-sm tabular-nums text-muted-foreground" aria-live="polite">
              {records}{viewOnly && ` · ${t('grid.viewOnly')}`}
            </p>
            <div className="mt-2"><Pager page={page} pageSize={PAGE_SIZE} total={data.total} locale={locale} onPage={setPage} /></div>
          </div>
        </>
      )}

      {ext.createWith && newOpen && (
        <NewRecordPanel
          open
          onOpenChange={setNewOpen}
          table={table}
          locale={locale}
          people={data.people}
          onPeople={data.addPeople}
          onCreate={ext.createWith}
        />
      )}
      {ext.overlays}
    </LinkedTablesContext.Provider>
  );
}
