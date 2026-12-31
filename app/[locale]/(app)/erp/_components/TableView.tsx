'use client';

import { useCallback, useMemo, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { ChevronDown, PanelLeft, Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { TableSkeleton } from '@/components/Skeletons';
import { erpTable } from '@/lib/actions/erp';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import { sumFieldOf, totalParts } from '@/lib/erp/tableView';
import { viewLabels } from '@/lib/erp/views';
import { activeFilter, applyPrefsChange, changesRows, visibleFields, type PrefsChange } from '@/lib/erp/prefs';
import { isAutomatic, type ErpTable, type ErpView } from '@/lib/erp/types';
import { Dialog, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { useViewAs } from '../../_components/ViewAsContext';
import { useErpBoot, useUiPrefs } from './ErpBootContext';
import { ModalContent } from './ErpModal';
import { Grid, type GroupBy } from './grid/Grid';
import { GridToolbar } from './grid/GridToolbar';
import { Pager } from './grid/Pager';
import { PhoneList } from './grid/PhoneList';
import { LinkedTablesContext, type CellPos, type TableCtx } from './grid/types';
import { PAGE_SIZE, useGridData } from './grid/useGridData';
import { useTableExtensions } from './useTableExtensions';
import { NewRecordPanel } from './row/NewRecordPanel';
import { Tag } from './ui/Tag';
import { ConfirmDialog } from './ui/ConfirmDialog';
import { CalendarView } from './views/CalendarView';
import { GroupMenu } from './views/GroupMenu';
import { ViewDialog } from './views/ViewDialog';
import { ViewList } from './views/ViewList';
import { useTableViews } from './views/useTableViews';

type ViewDlg = { kind: 'create'; shared: boolean }
  | { kind: 'rename'; view: ErpView; label: string } | { kind: 'delete'; view: ErpView; label: string };

export function TableView({ initialTable }: { initialTable: ErpTable }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale: 'fa' | 'en' = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const viewAs = useViewAs();

  const [table, setTable] = useState(initialTable);
  const canBuild = table.build && !viewAs;
  const views = useTableViews(initialTable, canBuild, viewAs !== null);
  const { prefs, state: viewSt } = views;
  const labels = useMemo(() => viewLabels(views.views, locale, {
    grid: t('views.kindGrid'), group: t('views.kindGroup'), calendar: t('views.kindCalendar'),
  }), [views.views, locale, t]);
  const ui = useUiPrefs();
  const panelOpen = ui.prefs.sections?.['erp-views'] ?? true;
  const [viewDlg, setViewDlg] = useState<ViewDlg | null>(null);
  const [viewsSheet, setViewsSheet] = useState(false);
  const [deleting, setDeleting] = useState(false);
  const [deleteError, setDeleteError] = useState<string | null>(null);
  const [collapsed, setCollapsed] = useState<Set<string>>(new Set());
  const [calEpoch, setCalEpoch] = useState(0);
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

  const calendar = prefs.kind === 'calendar';
  const data = useGridData(table.id, prefs, search, page, sumField?.id ?? null, !calendar);
  const refetch = useCallback(() => { data.refetch(); setCalEpoch((n) => n + 1); }, [data]);

  const { commit } = views;
  const change = useCallback((c: PrefsChange) => {
    if (c.kind === 'hide_toggle' && c.field === primaryId) return;
    const cur = views.prefs;
    const next = applyPrefsChange(cur, c);
    if (next === cur) return;
    if (changesRows(c)) setPage(1);
    if (c.kind === 'group_set') setCollapsed(new Set());
    commit(next);
  }, [commit, primaryId, views.prefs]);

  const pickView = (id: string | null) => {
    views.pick(id);
    setPage(1);
    setCollapsed(new Set());
    setViewsSheet(false);
  };

  const clearFilters = (alsoSort: boolean) => {
    const cur = views.prefs;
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
    canBuild,
    hideField: (id) => {
      const f = table.fields.find((x) => x.id === id);
      change({ kind: 'hide_toggle', field: id, automatic: f ? isAutomatic(f.type) : false });
    },
  };
  const baseExt = useTableExtensions(ctx);
  // Header drag moves the table's own field order; once a view has its own order, Arrange columns does it.
  const ext = prefs.order?.length ? { ...baseExt, moveColumn: undefined } : baseExt;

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
  const viewName = viewSt.view ? labels.get(viewSt.view.id) ?? '' : t('views.allRecords');
  const groupField = prefs.kind === 'group' ? fields.find((f) => f.id === prefs.group) : undefined;
  const group: GroupBy | undefined = groupField ? {
    field: groupField,
    counts: new Map((data.groups ?? []).map((g) => [g.v ?? '', g.n])),
    collapsed,
    onToggle: (k) => setCollapsed((c) => { const n = new Set(c); if (!n.delete(k)) n.add(k); return n; }),
  } : undefined;
  const viewListProps = {
    views: views.views,
    labels,
    current: viewSt.view?.id ?? null,
    canBuild,
    readOnly: viewAs !== null,
    onPick: pickView,
    onCreate: (shared: boolean) => { setViewsSheet(false); setViewDlg({ kind: 'create', shared }); },
    onRename: (v: ErpView) => { setViewsSheet(false); setViewDlg({ kind: 'rename', view: v, label: labels.get(v.id) ?? '' }); },
    onDelete: (v: ErpView) => { setViewsSheet(false); setDeleteError(null); setViewDlg({ kind: 'delete', view: v, label: labels.get(v.id) ?? '' }); },
  };
  const tweak = viewSt.mode === 'staff' && viewSt.tweaked && !viewAs ? (
    <span className="ms-1 flex items-center gap-1">
      <Tag tone="warn">{t('views.changed')}</Tag>
      <Button type="button" variant="ghost" size="sm" className="h-8" onClick={views.reset}>{t('views.reset')}</Button>
      <Button type="button" variant="ghost" size="sm" className="h-8" onClick={() => setViewDlg({ kind: 'create', shared: false })}>{t('views.saveMine')}</Button>
    </span>
  ) : null;
  const start = (
    <>
      <button
        type="button"
        aria-pressed={panelOpen}
        aria-label={t('views.panelToggle')}
        title={t('views.panelToggle')}
        onClick={() => ui.set({ sections: { 'erp-views': !panelOpen } })}
        className="inline-flex size-8 shrink-0 items-center justify-center rounded-sm text-muted-foreground outline-none hover:bg-band hover:text-foreground focus-visible:ring-[3px] focus-visible:ring-ring/50 aria-pressed:text-primary"
      >
        <PanelLeft className="size-4 rtl:-scale-x-100" aria-hidden="true" />
      </button>
      <span className="me-2 max-w-56 truncate text-13 font-semibold">{viewName}</span>
      <span aria-hidden="true" className="me-1 h-5 w-px bg-border" />
    </>
  );
  const viewTools = calendar ? null : (
    <>
      <GroupMenu fields={fields} prefs={prefs} locale={locale} onChange={change} />
    </>
  );

  return (
    <LinkedTablesContext.Provider value={table.linked ?? {}}>
      <GridToolbar
        fields={fields}
        primaryId={primaryId}
        prefs={prefs}
        onChange={change}
        inView={viewSt.mode === 'owner'}
        search={search}
        searchEpoch={searchEpoch}
        onSearch={(s) => { setSearch(s); setPage(1); }}
        total={data.total}
        locale={locale}
        currencies={boot.currencies}
        people={data.people}
        addPeople={data.addPeople}
        ext={{ ...ext, toolbarEnd: <>{viewTools}{ext.toolbarEnd}{tweak}</> }}
        start={start}
        end={<>{newButton}{viewOnly}{ext.headerActions}</>}
      />
      <div className="mt-3 flex flex-col gap-2 md:hidden">
        <Button type="button" variant="outline" className="h-11 w-full justify-between" onClick={() => setViewsSheet(true)}>
          <span className="truncate">{viewName}</span>
          <ChevronDown aria-hidden="true" />
        </Button>
        {tweak && <div className="flex flex-wrap items-center gap-1">{tweak}</div>}
        {ext.onAddField && (
          <Button type="button" variant="outline" onClick={ext.onAddField} className="h-11 w-full">
            <Plus aria-hidden="true" />
            {t('grid.addColumn')}
          </Button>
        )}
        {ext.createWith && (
          <Button type="button" onClick={() => setNewOpen(true)} className="h-11 w-full">
            <Plus aria-hidden="true" />
            {t('grid.newRecord')}
          </Button>
        )}
      </div>

      <div className="flex min-h-0 flex-1">
        {panelOpen && (
          <aside aria-label={t('views.views')} className="hidden w-62 shrink-0 overflow-y-auto border-e border-border bg-background p-2 md:block">
            <ViewList {...viewListProps} />
          </aside>
        )}
        <div className="flex min-h-0 min-w-0 flex-1 flex-col">
      {calendar ? (
        <CalendarView
          tableId={table.id}
          fields={fields}
          primaryId={primaryId}
          prefs={prefs}
          search={search}
          locale={locale}
          currencies={boot.currencies}
          linked={table.linked}
          onChange={change}
          onOpenRow={ext.onOpenRow}
          epoch={calEpoch}
        />
      ) : (
      <>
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
          {ext.onAddField && (
            <Button type="button" variant="outline" onClick={ext.onAddField} className="max-md:hidden">
              <Plus aria-hidden="true" />
              {t('grid.addColumn')}
            </Button>
          )}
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
              group={group}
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

      </>
      )}
        </div>
      </div>

      <Dialog open={viewsSheet} onOpenChange={setViewsSheet}>
        <ModalContent
          aria-describedby={undefined}
          className="inset-x-0 start-0 top-auto bottom-0 max-h-[85dvh] w-full max-w-none translate-x-0 translate-y-0 overflow-y-auto rounded-b-none sm:max-w-none rtl:translate-x-0"
        >
          <DialogHeader><DialogTitle>{t('views.views')}</DialogTitle></DialogHeader>
          <ViewList {...viewListProps} touch />
        </ModalContent>
      </Dialog>
      {viewDlg && viewDlg.kind !== 'delete' && (
        <ViewDialog
          open
          onOpenChange={(o) => { if (!o) setViewDlg(null); }}
          locale={locale}
          fields={fields}
          mode={viewDlg.kind === 'rename' ? viewDlg
            : { kind: 'create', shared: viewDlg.shared, start: { kind: prefs.kind ?? 'grid', group: prefs.group ?? null, date: prefs.date ?? null } }}
          onCreate={async (v) => { const r = await views.create(v); if (r.ok) { setPage(1); setCollapsed(new Set()); } return r; }}
          onRename={views.rename}
        />
      )}
      {viewDlg?.kind === 'delete' && (
        <ConfirmDialog
          open
          onOpenChange={(o) => { if (!o) setViewDlg(null); }}
          title={t('views.deleteTitle', { name: viewDlg.label })}
          intro={viewDlg.view.shared ? t('views.deleteBody') : t('views.deleteMine')}
          confirmLabel={t('views.delete')}
          destructive
          pending={deleting}
          error={deleteError}
          onConfirm={async () => {
            setDeleting(true);
            const r = await views.remove(viewDlg.view.id);
            setDeleting(false);
            if (r.ok) setViewDlg(null);
            else setDeleteError(t('errors.unknown'));
          }}
        />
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
