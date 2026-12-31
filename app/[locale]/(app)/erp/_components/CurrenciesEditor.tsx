'use client';

import { useEffect, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { Pencil, Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { erpRates } from '@/lib/actions/erp';
import { rateText, showPercent, showRate } from '@/lib/erp/currencyForm';
import { erpDay, fieldName, formatJalali, formatNumber } from '@/lib/erp/format';
import type { ErpCurrency } from '@/lib/erp/types';
import { PageHeader } from '../../_components/PageHeader';
import { useViewAs } from '../../_components/ViewAsContext';
import { CurrencyDialog } from './CurrencyDialog';
import { useErpBoot } from './ErpBootContext';
import { MarketRateLine } from './MarketRateLine';

const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs';
const muted = <span className="text-muted-foreground">—</span>;

/** Settings › Currencies: one row per entry (several may share an ISO code). `tabs` = the tab bar. */
export function CurrenciesEditor({ tabs }: { tabs: React.ReactNode }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const canEdit = boot.caps.build && !viewAs;
  const [dlg, setDlg] = useState<{ currency: ErpCurrency | null } | null>(null);
  const router = useRouter();
  const list = [...boot.currencies].sort((a, b) => a.position - b.position);
  const marketRow = list.some((c) => c.active && c.rate_source === 'market');

  // The list was read when ERP was opened; a market rate may have come since. Asked once per visit.
  const opened = useRef(boot.currencies);
  useEffect(() => {
    let alive = true;
    erpRates().then((r) => {
      if (alive && r.ok && opened.current.some((c) => rateText(r.data[c.id] ?? null) !== rateText(c.general_rate))) router.refresh();
    }, () => {});
    return () => { alive = false; };
  }, [router]);

  const add = (
    <Button onClick={() => setDlg({ currency: null })} className="max-md:h-11 max-md:w-full">
      <Plus aria-hidden="true" />
      {t('settings.addCurrency')}
    </Button>
  );
  const edit = (c: ErpCurrency) => !canEdit ? null : (
    <Button
      variant="ghost"
      size="icon"
      aria-label={t('settings.editCurrencyFor', { name: fieldName(c, locale) })}
      onClick={() => setDlg({ currency: c })}
      className="max-md:size-11"
    >
      <Pencil aria-hidden="true" />
    </Button>
  );
  const rate = (c: ErpCurrency) =>
    c.general_rate ? <span dir="ltr">{showRate(c.general_rate, locale)}</span> : <span className="text-muted-foreground">{t('settings.noRate')}</span>;
  const sourceTag = (c: ErpCurrency) => {
    if (c.rate_source === 'market') return <span className={tag}>{t('settings.tagMarket')}</span>;
    if (c.rate_source !== 'percent') return null;
    const base = boot.currencies.find((b) => b.id === c.rate_base_id);
    return (
      <span className={tag}>
        {t('settings.tagPercent', { name: base ? fieldName(base, locale) : '', percent: showPercent(c.rate_percent ?? '0', locale) })}
      </span>
    );
  };
  const waiting = (c: ErpCurrency) =>
    c.rate_waiting ? <span className="text-xs text-warning-tag-foreground">{t('settings.rateWaiting')}</span> : null;
  const updated = (c: ErpCurrency) => {
    if (!c.rate_updated_at) return null;
    const by = c.rate_updated_by_name
      ?? (c.rate_source === 'market' ? t('settings.byMarket') : c.rate_source === 'percent' ? t('settings.byAuto') : '');
    return t('settings.rateUpdatedBy', { date: formatJalali(erpDay(c.rate_updated_at), locale), name: by }).replace(/[،,]\s*$/, '');
  };
  const status = (c: ErpCurrency) => <span className={tag}>{t(c.active ? 'settings.active' : 'common.retired')}</span>;

  return (
    <div className="flex w-full flex-col gap-4">
      <PageHeader title={t('settings.title')} action={canEdit ? <div className="w-full sm:w-auto">{add}</div> : undefined} />
      {tabs}
      {boot.caps.build && marketRow && <MarketRateLine canEdit={canEdit} onDone={() => router.refresh()} />}

      {list.length === 0 ? (
        <div className="max-w-prose py-6">
          <p className="text-sm text-muted-foreground">{t('settings.emptyCurrencies')}</p>
          {canEdit && <div className="mt-4 md:w-fit">{add}</div>}
        </div>
      ) : (
        <>
          <div className="hidden overflow-x-auto border-b border-border md:block">
            <table className="data-table w-full">
              <thead>
                <tr>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colNameFa')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colNameEn')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colIso')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colSymbol')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-end">{t('settings.colDecimals')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-end">{t('settings.colRate')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colRateUpdated')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colActive')}</th>
                  <th scope="col" className="w-0 px-3 py-2.5"><span className="sr-only">{t('common.edit')}</span></th>
                </tr>
              </thead>
              <tbody className="divide-y divide-border">
                {list.map((c) => (
                  <tr key={c.id} className={c.active ? '' : 'text-muted-foreground'}>
                    <td className="whitespace-nowrap px-3 py-2">{c.name_fa}</td>
                    <td className="whitespace-nowrap px-3 py-2" dir="ltr">{c.name_en || muted}</td>
                    <td className="whitespace-nowrap px-3 py-2" dir="ltr">{c.iso_code}</td>
                    <td className="whitespace-nowrap px-3 py-2">{c.symbol || muted}</td>
                    <td className="whitespace-nowrap px-3 py-2 text-end tabular-nums">{formatNumber(c.decimals, 0, locale)}</td>
                    <td className="whitespace-nowrap px-3 py-2 text-end tabular-nums">
                      <div className="flex flex-col items-end gap-0.5">
                        <span className="inline-flex items-center gap-2">{sourceTag(c)}{rate(c)}</span>
                        {waiting(c)}
                      </div>
                    </td>
                    <td className="whitespace-nowrap px-3 py-2">{updated(c) ?? muted}</td>
                    <td className="whitespace-nowrap px-3 py-2">{status(c)}</td>
                    <td className="whitespace-nowrap px-3 py-2">{edit(c)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>

          <ul className="divide-y divide-border border-b border-border md:hidden">
            {list.map((c) => (
              <li key={c.id} className={`flex items-center gap-3 py-2 ${c.active ? '' : 'text-muted-foreground'}`}>
                <div className="min-w-0 flex-1">
                  <p className="font-medium">{fieldName(c, locale)}</p>
                  <p className="text-sm text-muted-foreground">
                    <span dir="ltr">{c.iso_code}</span>
                    {' · '}
                    <span className="tabular-nums">{rate(c)}</span>
                  </p>
                  {c.rate_source !== 'manual' && <p className="mt-1 flex flex-wrap items-center gap-2">{sourceTag(c)}{waiting(c)}</p>}
                </div>
                {status(c)}
                {edit(c)}
              </li>
            ))}
          </ul>
        </>
      )}

      <CurrencyDialog
        key={dlg?.currency?.id ?? 'new'}
        open={dlg !== null}
        onOpenChange={(o) => { if (!o) setDlg(null); }}
        currency={dlg?.currency ?? null}
      />
    </div>
  );
}
