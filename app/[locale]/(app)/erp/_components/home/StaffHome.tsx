'use client';

import { useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { ChevronRight, FileText, LayoutGrid, List, Table2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { erpWork } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatJalali, formatNumber } from '@/lib/erp/format';
import type { ErpFormSummary, WorkFilter, WorkList, WorkRow } from '@/lib/erp/types';
import { tabClass, tabListClass } from '@/lib/ui/tabs';
import { useErpBoot, useUiPrefs } from '../ErpBootContext';
import { Seg } from '../ui/Seg';
import { Section } from '../ui/Section';
import { Count, Tag } from '../ui/Tag';
import { TileLink, listRow, listTable, tileGrid, tileMeta, tileNo, tileTitle } from '../ui/Tile';

const PAGE = 20;
/** Record numbers are identifiers: Persian digits in Farsi, never a thousands separator. */
const digits = (s: string, locale: 'fa' | 'en') => (locale === 'fa' ? s.replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)]) : s);

type Tab = 'assigned' | 'created';

/**
 * ERP home for people who work records (docs/ERP-UI.md §4): Assigned to me / Created by me with quick
 * filters and a Tile / List switch, then Forms. Phone: Records / Forms switch and lists.
 */
export function StaffHome({ initial }: { initial: WorkList | null }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const { prefs, set } = useUiPrefs();
  const layout = prefs.home ?? 'tiles';
  const [tab, setTab] = useState<Tab>('assigned');
  const [only, setOnly] = useState<WorkFilter | null>(null);
  const [data, setData] = useState<WorkList | null>(initial);
  const [rows, setRows] = useState<WorkRow[]>(initial?.rows ?? []);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [phone, setPhone] = useState<'records' | 'forms'>('records');

  const load = async (nextTab: Tab, nextOnly: WorkFilter | null) => {
    setTab(nextTab);
    setOnly(nextOnly);
    setPending(true);
    const r = await erpWork(0, PAGE, nextOnly, nextTab === 'created');
    setPending(false);
    if (!r.ok) { setError(erpErrorText(t, r, undefined, locale)); return; }
    setError(null);
    setData(r.data);
    setRows(r.data.rows);
  };

  const more = async () => {
    setPending(true);
    const r = await erpWork(rows.length, PAGE, only, tab === 'created');
    setPending(false);
    if (!r.ok) { setError(erpErrorText(t, r, undefined, locale)); return; }
    const seen = new Set(rows.map((x) => x.id));
    setRows([...rows, ...r.data.rows.filter((x) => !seen.has(x.id))]);
    setData(r.data);
  };

  const n = (v: number) => formatNumber(v, 0, locale);
  const tableOf = (id: string) => boot.tables.find((x) => x.id === id);
  const tableName = (id: string) => { const x = tableOf(id); return x ? erpLabel(x, locale) : ''; };
  const href = (r: WorkRow) => `/${rawLocale}/erp/t/${r.table_id}?row=${r.id}`;
  const no = (r: WorkRow) => digits(r.no ?? '', locale);
  const due = (r: WorkRow) => (r.due ? formatJalali(r.due.date, locale) : '—');
  const tags = (r: WorkRow) => (
    <>
      {r.due?.state === 'overdue' && <Tag tone="danger">{t('work.overdue')}</Tag>}
      {r.due?.state === 'due_soon' && <Tag tone="warn">{t('work.due_soon')}</Tag>}
      {r.new && <Tag tone="open">{t('work.new')}</Tag>}
    </>
  );

  const counts = data?.tabs ?? { assigned: tab === 'assigned' ? data?.totals.all ?? 0 : 0, created: tab === 'created' ? data?.totals.all ?? 0 : 0 };
  const totals = data?.totals ?? { all: 0, new: 0, due_soon: 0, overdue: 0 };
  const forms: ErpFormSummary[] = boot.forms.filter((f) => f.active && boot.tables.some((x) => x.id === f.table_id && !x.retired));
  const tables = boot.tables.filter((x) => !x.retired && boot.modules.some((m) => m.id === x.module_id && !m.retired));
  const total = only ? (only === 'new' ? totals.new : totals[only]) : totals.all;

  const quick: { k: WorkFilter; label: string; n: number }[] = [
    { k: 'overdue', label: t('ui.overdueN', { n: n(totals.overdue) }), n: totals.overdue },
    { k: 'due_soon', label: t('ui.dueSoonN', { n: n(totals.due_soon) }), n: totals.due_soon },
    { k: 'new', label: t('ui.newN', { n: n(totals.new) }), n: totals.new },
  ];

  const workTabs = (
    <nav className={tabListClass} aria-label={t('ui.workTabs')}>
      {(['assigned', 'created'] as Tab[]).map((k) => (
        <button key={k} type="button" aria-current={tab === k ? 'page' : undefined} className={tabClass(tab === k)}
          onClick={() => void load(k, null)}>
          {t(k === 'assigned' ? 'ui.assignedToMe' : 'ui.createdByMe')} <Count n={n(counts[k])} />
        </button>
      ))}
    </nav>
  );

  const empty = (
    <p className="py-6 text-sm text-muted-foreground">
      {only ? t('ui.nothingFiltered') : t(tab === 'assigned' ? 'ui.nothingAssigned' : 'ui.nothingCreated')}
    </p>
  );

  const moreBtn = rows.length < total && (
    <div className="pt-3">
      <Button type="button" variant="outline" className="max-md:h-11 max-md:w-full" pending={pending} onClick={() => void more()}>
        {t('work.loadMore')}
      </Button>
    </div>
  );

  const workDesktop = (
    <div className="flex flex-col gap-3.5 max-md:hidden">
      {workTabs}
      <div className="flex flex-wrap items-center justify-between gap-3">
        <div role="group" aria-label={t('ui.quickFilters')} className="flex flex-wrap gap-2">
          {quick.map((q) => (
            <Button key={q.k} type="button" variant="outline" aria-pressed={only === q.k}
              className={only === q.k ? 'border-primary bg-secondary text-primary hover:bg-secondary' : ''}
              onClick={() => void load(tab, only === q.k ? null : q.k)}>
              {q.label}
            </Button>
          ))}
        </div>
        <Seg label={t('ui.viewSwitch')} value={layout} onChange={(v) => set({ home: v })}
          options={[
            { value: 'tiles', label: t('ui.tiles'), icon: <LayoutGrid aria-hidden="true" className="size-4" /> },
            { value: 'list', label: t('ui.list'), icon: <List aria-hidden="true" className="size-4" /> },
          ]} />
      </div>
      <div aria-busy={pending || undefined} className={pending ? 'opacity-60' : ''}>
        {rows.length === 0 ? empty : layout === 'tiles' ? (
          <div className={tileGrid}>
            {rows.map((r) => (
              <TileLink key={r.id} href={href(r)}>
                <span className={tileNo}>{[no(r), tableName(r.table_id)].filter(Boolean).join(' · ')}</span>
                <span className={tileTitle}>{r.title || '—'}</span>
                <span className={tileMeta}>
                  <span className={r.due ? 'text-foreground/80' : ''}>{t('ui.due', { date: due(r) })}</span>
                  {tags(r)}
                </span>
              </TileLink>
            ))}
          </div>
        ) : (
          <div className="overflow-x-auto">
            <table className={listTable}>
              <thead>
                <tr>
                  <th scope="col" className="text-start">{t('ui.colNo')}</th>
                  <th scope="col" className="text-start">{t('ui.colName')}</th>
                  <th scope="col" className="text-start">{t('ui.colTable')}</th>
                  <th scope="col" className="text-start">{t('ui.colDue')}</th>
                  <th scope="col" className="text-start">{t('ui.colStatus')}</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.id}>
                    <td className="tabular-nums">{no(r)}</td>
                    <td>
                      <Link href={href(r)} className="relative font-medium outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
                        {r.title || '—'}<LinkPending />
                      </Link>
                    </td>
                    <td>{tableName(r.table_id)}</td>
                    <td className="tabular-nums">{due(r)}</td>
                    <td><span className="flex gap-1.5">{tags(r)}</span></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {moreBtn}
      </div>
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
    </div>
  );

  const workPhone = (
    <div className="flex flex-col gap-3 md:hidden">
      {workTabs}
      <div role="group" aria-label={t('ui.quickFilters')} className="flex gap-2 overflow-x-auto pb-1">
        {quick.map((q) => (
          <Button key={q.k} type="button" variant="outline" aria-pressed={only === q.k}
            className={`h-11 shrink-0 ${only === q.k ? 'border-primary bg-secondary text-primary hover:bg-secondary' : ''}`}
            onClick={() => void load(tab, only === q.k ? null : q.k)}>
            {q.label}
          </Button>
        ))}
      </div>
      <div aria-busy={pending || undefined} className={`rounded-md border border-border ${pending ? 'opacity-60' : ''}`}>
        {rows.length === 0 ? <div className="px-4">{empty}</div> : rows.map((r) => (
          <Link key={r.id} href={href(r)} className={listRow}>
            <span className="flex min-w-0 flex-1 flex-col gap-1">
              <span className="flex items-center justify-between gap-2 text-xs text-muted-foreground tabular-nums">
                <span className="truncate">{[no(r), tableName(r.table_id)].filter(Boolean).join(' · ')}</span>
                <span>{due(r)}</span>
              </span>
              <span className="truncate text-15 font-semibold">{r.title || '—'}</span>
              <span className="flex flex-wrap gap-1.5 empty:hidden">{tags(r)}</span>
            </span>
            <LinkPending />
          </Link>
        ))}
      </div>
      {moreBtn}
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
    </div>
  );

  const formLink = (f: ErpFormSummary) => `/${rawLocale}/erp/f/${f.id}`;
  const formsBody = forms.length === 0 ? (
    <p className="py-2 text-sm text-muted-foreground">{t('ui.noForms')}</p>
  ) : layout === 'tiles' ? (
    <div className={tileGrid}>
      {forms.map((f) => (
        <TileLink key={f.id} href={formLink(f)} className="min-h-[4.75rem] flex-row items-center gap-3">
          <span aria-hidden="true" className="inline-flex size-9 shrink-0 items-center justify-center rounded-md bg-secondary text-primary">
            <FileText className="size-4" />
          </span>
          <span className="flex min-w-0 flex-col gap-0.5">
            <span className={tileTitle}>{erpLabel(f, locale)}</span>
            <span className={tileNo}>{tableName(f.table_id)}</span>
          </span>
        </TileLink>
      ))}
    </div>
  ) : (
    <div className="overflow-x-auto">
      <table className={listTable}>
        <thead>
          <tr>
            <th scope="col" className="text-start">{t('ui.colForm')}</th>
            <th scope="col" className="text-start">{t('ui.colTable')}</th>
            <th scope="col" className="text-end"><span className="sr-only">{t('ui.open')}</span></th>
          </tr>
        </thead>
        <tbody>
          {forms.map((f) => (
            <tr key={f.id}>
              <td className="font-medium">{erpLabel(f, locale)}</td>
              <td>{tableName(f.table_id)}</td>
              <td className="text-end">
                <Link href={formLink(f)} className="relative font-medium text-primary outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
                  {t('ui.open')}<LinkPending />
                </Link>
              </td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );

  const formsPhone = (
    <div className="rounded-md border border-border md:hidden">
      {forms.length === 0 ? <p className="px-4 py-4 text-sm text-muted-foreground">{t('ui.noForms')}</p> : forms.map((f) => (
        <Link key={f.id} href={formLink(f)} className={listRow}>
          <span className="flex min-w-0 flex-1 flex-col gap-0.5">
            <span className="truncate text-15 font-semibold">{erpLabel(f, locale)}</span>
            <span className="truncate text-xs text-muted-foreground">{tableName(f.table_id)}</span>
          </span>
          <ChevronRight aria-hidden="true" className="size-5 shrink-0 text-muted-foreground rtl:rotate-180" />
          <LinkPending />
        </Link>
      ))}
    </div>
  );

  // Not in the canvas: people with access but nothing assigned still need a way to each table.
  const tablesBody = (
    <div className={tileGrid}>
      {tables.map((x) => (
        <TileLink key={x.id} href={`/${rawLocale}/erp/t/${x.id}`} className="min-h-[4.75rem]">
          <span className="inline-flex items-center gap-2 text-primary">
            <Table2 aria-hidden="true" className="size-4" />
            <span className={`${tileTitle} text-foreground`}>{erpLabel(x, locale)}</span>
          </span>
          {x.counts && <span className={tileNo}>{t('ui.recordsN', { count: x.counts.rows, n: n(x.counts.rows) })}</span>}
        </TileLink>
      ))}
    </div>
  );

  return (
    <div className="flex w-full flex-col gap-5">
      <h1 className="text-xl font-bold max-md:sr-only">{t('title')}</h1>

      <div className="md:hidden">
        <Seg full label={t('ui.recordsForms')} value={phone} onChange={setPhone}
          options={[
            { value: 'records', label: t('ui.records'), count: <Count n={n(counts.assigned)} /> },
            { value: 'forms', label: t('ui.forms'), count: <Count n={n(forms.length)} /> },
          ]} />
      </div>

      <section aria-label={t('ui.work')} className={phone === 'records' ? '' : 'max-md:hidden'}>
        {workDesktop}
        {workPhone}
      </section>

      <div className={`flex flex-col gap-10 ${phone === 'forms' ? '' : 'max-md:hidden'}`}>
        <div className="max-md:hidden">
          <Section prefKey="home.forms" title={t('ui.forms')} defaultOpen>{formsBody}</Section>
        </div>
        {formsPhone}
        {tables.length > 0 && (
          <div className="max-md:hidden">
            <Section prefKey="home.tables" title={t('ui.tables')} defaultOpen>{tablesBody}</Section>
          </div>
        )}
      </div>
    </div>
  );
}
