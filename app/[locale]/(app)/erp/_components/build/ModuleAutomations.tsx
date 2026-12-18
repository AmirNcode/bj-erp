'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { Plus, Search } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { erpTable, listAutomations, retireAutomation } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatJalali, formatNumber } from '@/lib/erp/format';
import type { Automation, ErpField, ErpTableSummary } from '@/lib/erp/types';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useErpBoot } from '../ErpBootContext';
import { Section } from '../ui/Section';
import { Switch } from '../ui/Switch';
import { Tag } from '../ui/Tag';
import { ruleDoes, ruleWhen } from './automationText';
import { roomyTable } from '../ui/Tile';

type Loaded = { rules: Automation[]; fields: ErpField[] };

/**
 * Automations tab of a module (docs/ERP-UI.md §7): one section per table with "+ New automation" on its title row;
 * each rule in words, when it last ran and an on / off switch. Builders only (the route refuses anyone else).
 */
export function ModuleAutomations({ tableId }: { tableId: string }) {
  const t = useTranslations('erp');
  const tu = useTranslations('erp.autoUi');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const here = boot.tables.find((x) => x.id === tableId);
  const mod = boot.modules?.find((m) => m.id === here?.module_id);
  const tables = here ? boot.tables.filter((x) => x.module_id === here.module_id && !x.retired).sort((a, b) => a.position - b.position) : [];
  const tableIds = tables.map((x) => x.id).join(',');
  const [data, setData] = useState<Record<string, Loaded> | null>(null);
  const [alert, setAlert] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [tick, setTick] = useState(0);
  const [q, setQ] = useState('');

  useEffect(() => {
    let live = true;
    const ids = tableIds.split(',').filter(Boolean);
    void Promise.all(ids.map(async (id) => {
      const [r, tb] = await Promise.all([listAutomations(id), erpTable(id)]);
      return { id, r, tb };
    })).then((all) => {
      if (!live) return;
      const out: Record<string, Loaded> = {};
      for (const { id, r, tb } of all) {
        out[id] = { rules: r.ok ? [...r.data].sort((x, y) => x.position - y.position) : [], fields: tb.ok ? tb.data.fields : [] };
      }
      setData(out);
      const bad = all.find((x) => !x.r.ok)?.r;
      setAlert(bad && !bad.ok ? erpErrorText(t, bad) : null);
    });
    return () => { live = false; };
  }, [tableIds, t, tick]);

  async function toggle(r: Automation, fields: ErpField[]) {
    setBusy(r.id);
    setAlert(null);
    const res = await retireAutomation(r.id, !r.active);
    setBusy(null);
    if (res.ok) setTick((n) => n + 1);
    else setAlert(erpErrorText(t, res, fields, locale));
  }

  const key = q.trim().toLowerCase();
  const match = (r: Automation) => !key || `${r.name_en} ${r.name_fa ?? ''}`.toLowerCase().includes(key);
  const nf = (n: number) => formatNumber(n, 0, locale);
  const total = Object.values(data ?? {}).reduce((n, d) => n + d.rules.length, 0);
  const href = (table: ErpTableSummary, ruleId: string) => `/${rawLocale}/erp/t/${table.id}/automations/${ruleId}`;

  const body = (table: ErpTableSummary, d: Loaded | undefined) => {
    if (!d) return <p className="py-4 text-sm text-muted-foreground">…</p>;
    if (d.rules.length === 0) return <p className="max-w-prose py-4 text-sm text-muted-foreground max-md:px-3">{tu('empty', { table: erpLabel(table, locale) })}</p>;
    const shown = d.rules.filter(match);
    return (
      <div className="overflow-x-auto">
        <table className={roomyTable}>
          <thead>
            <tr>
              <th scope="col" className="text-start">{tu('colAutomation')}</th>
              <th scope="col" className="text-start max-md:hidden">{tu('colWhen')}</th>
              <th scope="col" className="text-start max-md:hidden">{tu('colDoes')}</th>
              <th scope="col" className="text-start max-md:hidden">{tu('colLastRun')}</th>
              <th scope="col" className="text-end">{tu('colOn')}</th>
            </tr>
          </thead>
          <tbody>
            {shown.map((r) => {
              const name = erpLabel(r, locale);
              return (
                <tr key={r.id} className={r.active ? undefined : 'text-muted-foreground'}>
                  <td>
                    <Link href={href(table, r.id)} className="relative font-medium hover:underline" aria-label={t('auto.editFor', { name })}>
                      {name}<LinkPending />
                    </Link>
                    <p className="text-xs text-muted-foreground md:hidden">{ruleWhen(t, r, d.fields, locale)}</p>
                    {r.warnings.map((w, i) => (
                      <p key={i} className="mt-1 text-xs text-warning">{t('auto.warnInactive', { names: w.names.join(locale === 'fa' ? '، ' : ', ') })}</p>
                    ))}
                  </td>
                  <td className="max-md:hidden">{ruleWhen(t, r, d.fields, locale)}</td>
                  <td className="max-md:hidden">{ruleDoes(t, r, d.fields, boot.tables, locale)}</td>
                  <td className="tabular-nums max-md:hidden">{r.last_run ? formatJalali(r.last_run.slice(0, 10), locale) : '—'}</td>
                  <td className="text-end">
                    <Switch checked={r.active} disabled={!!viewAs} pending={busy === r.id}
                      label={r.active ? t('auto.turnOffFor', { name }) : tu('turnOnFor', { name })}
                      onChange={() => void toggle(r, d.fields)} />
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    );
  };

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <div className="mx-auto flex w-full max-w-6xl flex-col gap-2 px-4 py-5 md:px-6">
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="text-xl font-semibold">{tu('title', { module: mod ? erpLabel(mod, locale) : '' })}</h1>
          <Tag tone="open">{nf(total)}</Tag>
          <div className="relative ms-auto w-full sm:w-64">
            <Search className="pointer-events-none absolute start-2.5 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
            <input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder={tu('find')} aria-label={tu('find')}
              className="h-9 w-full rounded-md border border-input bg-background ps-8 pe-2 text-sm outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-11" />
          </div>
        </div>
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        {tables.map((table) => (
          <Section
            key={table.id}
            prefKey={`autos-${table.id}`}
            title={erpLabel(table, locale)}
            count={nf(data?.[table.id]?.rules.length ?? 0)}
            action={!viewAs && (
              <Button asChild variant="outline" size="sm" className="max-md:h-11">
                <Link href={`/${rawLocale}/erp/t/${table.id}/automations/new`} className="relative">
                  <Plus aria-hidden="true" />{tu('newAutomation')}<LinkPending />
                </Link>
              </Button>
            )}
            defaultOpen={table.id === tableId}
            flush
          >
            {body(table, data?.[table.id])}
          </Section>
        ))}
      </div>
    </div>
  );
}
