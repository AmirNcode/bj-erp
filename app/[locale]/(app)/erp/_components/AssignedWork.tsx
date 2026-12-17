'use client';

import { useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { erpWork } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatJalali } from '@/lib/erp/format';
import type { WorkList, WorkRow } from '@/lib/erp/types';
import { useErpBoot } from './ErpBootContext';

const PAGE = 20;
/** Inquiry numbers are identifiers: Persian digits, never a thousands separator. */
const toFaDigits = (s: string) => s.replace(/\d/g, (d) => '۰۱۲۳۴۵۶۷۸۹'[Number(d)]);
const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs font-medium';
const urgent = 'rounded-sm bg-destructive/10 px-1.5 py-0.5 text-xs font-medium text-destructive';

/** "Assigned to me" (FR-105 §6.3): rows assigned to the caller, most urgent first, as served. Hidden when empty. */
export function AssignedWork({ initial }: { initial: WorkList }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const [rows, setRows] = useState<WorkRow[]>(initial.rows);
  const [total, setTotal] = useState(initial.totals.all);
  const [pending, setPending] = useState(false);
  const [error, setError] = useState<string | null>(null);

  if (rows.length === 0) return null;

  const tableName = (id: string) => {
    const x = boot.tables.find((tb) => tb.id === id);
    return x ? erpLabel(x, locale) : '';
  };
  const more = async () => {
    setPending(true);
    setError(null);
    const r = await erpWork(rows.length, PAGE);
    setPending(false);
    if (!r.ok) { setError(erpErrorText(t, r, undefined, locale)); return; }
    const seen = new Set(rows.map((x) => x.id));
    setRows([...rows, ...r.data.rows.filter((x) => !seen.has(x.id))]);
    setTotal(r.data.totals.all);
  };

  return (
    <section aria-labelledby="erp-work" className="flex flex-col gap-2">
      <h2 id="erp-work" className="text-lg font-semibold">{t('work.title')}</h2>
      <div className="overflow-x-auto border-b border-border">
        <table className="data-table w-full [&_td]:px-3 [&_td]:py-2 [&_th]:px-3 [&_th]:py-2.5 max-md:block max-md:[&_tbody]:block">
          <thead className="max-md:sr-only">
            <tr>
              <th scope="col" className="text-start">{t('work.colNo')}</th>
              <th scope="col" className="text-start">{t('work.colName')}</th>
              <th scope="col" className="text-start">{t('work.colTable')}</th>
              <th scope="col" className="text-start">{t('work.colDue')}</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-border">
            {rows.map((r) => (
              <tr key={r.id} className="max-md:flex max-md:flex-col max-md:gap-1 max-md:px-3 max-md:py-2 max-md:[&_td]:p-0">
                <td className="tabular-nums text-muted-foreground">{r.no ? <bdi>{locale === 'fa' ? toFaDigits(r.no) : r.no}</bdi> : null}</td>
                <td>
                  <Link
                    href={`/${rawLocale}/erp/t/${r.table_id}?row=${r.id}`}
                    className="relative inline-flex min-h-6 items-center gap-1 rounded-sm font-medium outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:min-h-11"
                  >
                    {r.title || '—'}
                    <LinkPending />
                  </Link>
                  {r.new && <span className={`${tag} ms-2`}>{t('work.new')}</span>}
                </td>
                <td className="text-muted-foreground">{tableName(r.table_id)}</td>
                <td>
                  {r.due && (
                    <span className="inline-flex flex-wrap items-center gap-2">
                      <span>{formatJalali(r.due.date, locale)}</span>
                      <span className={r.due.state === 'overdue' ? urgent : tag}>{t(`work.${r.due.state}`)}</span>
                    </span>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      {rows.length < total && (
        <Button variant="outline" pending={pending} onClick={more} className="max-md:h-11 max-md:w-full md:w-fit">
          {t('work.loadMore')}
        </Button>
      )}
    </section>
  );
}
