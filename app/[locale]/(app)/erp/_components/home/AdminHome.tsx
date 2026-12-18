'use client';

import { useEffect, useMemo, useState } from 'react';
import Link from 'next/link';
import { usePathname, useRouter, useSearchParams } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { LayoutGrid, List, MoreHorizontal, Plus, Settings, Table2, Zap } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { erpTable, listAutomations, retireAutomation, retireForm, retireModule, retireTable, saveModule, saveTable } from '@/lib/actions/erp';
import { kindTag, triggerText, whenText, doesText } from '@/lib/erp/automationText';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import type { Automation, ErpField, ErpFormSummary, ErpModule, ErpResult, ErpTableSummary } from '@/lib/erp/types';
import { tabClass, tabListClass } from '@/lib/ui/tabs';
import { useErpBoot, useUiPrefs } from '../ErpBootContext';
import { NameDialog, type NameValue } from '../NameDialog';
import { ConfirmDialog } from '../ui/ConfirmDialog';
import { Seg } from '../ui/Seg';
import { Section } from '../ui/Section';
import { Tag } from '../ui/Tag';
import { listRow, listTable, tileClass, tileGrid, tileNo, tileTitle } from '../ui/Tile';

type Dlg =
  | { kind: 'new-module' }
  | { kind: 'rename-module'; m: ErpModule }
  | { kind: 'new-table'; m: ErpModule }
  | { kind: 'rename-table'; x: ErpTableSummary }
  | { kind: 'retire-module'; m: ErpModule }
  | { kind: 'retire-table'; x: ErpTableSummary };

const LAST_MODULE = 'bj-erp-module';

type Rule = Automation & { table: ErpTableSummary; fields: ErpField[] };

const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-secondary data-[highlighted]:text-primary';
const menuBox = 'z-50 min-w-52 rounded-lg border bg-popover p-1 text-popover-foreground';
const kebab = 'absolute end-1.5 top-1.5 size-8 text-muted-foreground data-[state=open]:bg-secondary data-[state=open]:text-primary max-md:static max-md:size-11';

/**
 * ERP home for the admin (docs/ERP-UI.md §4): module tabs, Tile / List switch, and three sections per
 * module (Tables, Forms in …, Automations in …). The admin builds; no "Assigned to me" here.
 */
export function AdminHome() {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const router = useRouter();
  const boot = useErpBoot();
  const { prefs, set } = useUiPrefs();
  const layout = prefs.home ?? 'tiles';
  const [dlg, setDlg] = useState<Dlg | null>(null);
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);

  const modules = useMemo(() => [...boot.modules]
    .sort((a, b) => Number(a.retired) - Number(b.retired) || a.position - b.position), [boot.modules]);
  // The open module lives in the URL (?m=), so Back from a table, form or automation returns to it.
  const pathname = usePathname();
  const search = useSearchParams();
  const picked = search.get('m');
  const setPicked = (id: string) => {
    const q = new URLSearchParams(search.toString());
    q.set('m', id);
    try { sessionStorage.setItem(LAST_MODULE, id); } catch { /* private mode */ }
    router.replace(`${pathname}?${q.toString()}`, { scroll: false });
  };
  // Plain /erp (the "ERP" link in the bar or side panel): reopen the module last used in this tab.
  useEffect(() => {
    if (picked) return;
    let last: string | null = null;
    try { last = sessionStorage.getItem(LAST_MODULE); } catch { /* private mode */ }
    if (last && last !== modules.find((m) => !m.retired)?.id && modules.some((m) => m.id === last)) setPicked(last);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [picked]);
  const mod = modules.find((m) => m.id === picked) ?? modules.find((m) => !m.retired) ?? modules[0] ?? null;
  const tables = useMemo(() => (mod ? boot.tables.filter((x) => x.module_id === mod.id)
    .sort((a, b) => Number(a.retired) - Number(b.retired) || a.position - b.position) : []), [boot.tables, mod]);
  const liveTables = tables.filter((x) => !x.retired);
  const forms = boot.forms
    .filter((f) => f.active && liveTables.some((x) => x.id === f.table_id))
    .sort((a, b) => liveTables.findIndex((x) => x.id === a.table_id) - liveTables.findIndex((x) => x.id === b.table_id) || a.position - b.position);

  // Automations of this module: loaded per table (their trigger text needs the table's fields).
  const [rules, setRules] = useState<Rule[] | null>(null);
  const [rulesFor, setRulesFor] = useState<string | null>(null);
  const [nonce, setNonce] = useState(0);
  const withRules = liveTables.filter((x) => (x.counts?.automations ?? 1) > 0).map((x) => x.id).join(',');
  useEffect(() => {
    let live = true;
    const ids = withRules ? withRules.split(',') : [];
    void Promise.all(ids.map(async (id) => {
      const [tb, rs] = await Promise.all([erpTable(id), listAutomations(id)]);
      if (!tb.ok || !rs.ok) return [] as Rule[];
      const table = boot.tables.find((x) => x.id === id)!;
      return rs.data.map((r) => ({ ...r, table, fields: tb.data.fields }));
    })).then((all) => {
      if (!live) return;
      setRules(all.flat().sort((a, b) => ids.indexOf(a.table.id) - ids.indexOf(b.table.id) || a.position - b.position));
      setRulesFor(withRules + nonce);
    });
    return () => { live = false; };
  }, [withRules, boot.tables, nonce]);
  const rulesReady = rules !== null && rulesFor === withRules + nonce;

  const n = (v: number) => formatNumber(v, 0, locale);
  const tableName = (id: string) => { const x = boot.tables.find((y) => y.id === id); return x ? erpLabel(x, locale) : ''; };
  const done = async (r: ErpResult<unknown>) => { if (r.ok) router.refresh(); return r; };
  const tableHref = (x: ErpTableSummary, tail = '') => `/${rawLocale}/erp/t/${x.id}${tail}`;
  const modName = mod ? erpLabel(mod, locale) : '';
  const firstTable = liveTables[0];

  const counts = (x: ErpTableSummary) => {
    const c = x.counts;
    if (!c) return '';
    return [t('ui.formsN', { count: c.forms, n: n(c.forms) }), t('ui.automationsN', { count: c.automations ?? 0, n: n(c.automations ?? 0) })].join(' · ');
  };

  async function toggleRule(r: Rule) {
    setAlert(null);
    const res = await retireAutomation(r.id, !r.active);
    if (res.ok) setNonce((v) => v + 1);
    else setAlert(erpErrorText(t, res, r.fields, locale));
  }
  async function dropForm(f: ErpFormSummary) {
    setAlert(null);
    const res = await retireForm(f.id, false);
    if (res.ok) router.refresh(); else setAlert(erpErrorText(t, res, undefined, locale));
  }

  const tableMenu = (x: ErpTableSummary) => (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger asChild>
        <Button variant="ghost" size="icon" className={kebab} aria-label={t('ui.tableMenu', { name: erpLabel(x, locale) })}>
          <MoreHorizontal aria-hidden="true" />
        </Button>
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="end" sideOffset={4} className={menuBox}>
          <DropdownMenu.Item className={menuItem} onSelect={() => setDlg({ kind: 'rename-table', x })}>{t('ui.renameTable')}</DropdownMenu.Item>
          {!x.retired && (
            <>
              <DropdownMenu.Item className={menuItem} onSelect={() => router.push(tableHref(x, '/access'))}>{t('ui.accessMenu')}</DropdownMenu.Item>
              <DropdownMenu.Item className={menuItem} onSelect={() => router.push(tableHref(x, '/forms'))}>{t('ui.formsMenu')}</DropdownMenu.Item>
              <DropdownMenu.Item className={menuItem} onSelect={() => router.push(tableHref(x, '/automations'))}>{t('ui.automationsMenu')}</DropdownMenu.Item>
              <DropdownMenu.Item className={menuItem} onSelect={() => router.push(tableHref(x, '?tool=work'))}>{t('ui.assignedWorkMenu')}</DropdownMenu.Item>
              <DropdownMenu.Item className={menuItem} onSelect={() => router.push(tableHref(x, '?tool=retired-fields'))}>{t('ui.retiredFieldsMenu')}</DropdownMenu.Item>
            </>
          )}
          <DropdownMenu.Separator className="my-1 h-px bg-border" />
          {x.retired ? (
            <DropdownMenu.Item className={menuItem} onSelect={async () => { await done(await retireTable(x.id, false)); }}>{t('ui.restoreTable')}</DropdownMenu.Item>
          ) : (
            <DropdownMenu.Item className={`${menuItem} text-destructive data-[highlighted]:text-destructive`} onSelect={() => setDlg({ kind: 'retire-table', x })}>
              {t('ui.retireTable')}
            </DropdownMenu.Item>
          )}
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );

  const formMenu = (f: ErpFormSummary) => (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger asChild>
        <Button variant="ghost" size="icon" className={kebab} aria-label={t('ui.formMenu', { name: erpLabel(f, locale) })}>
          <MoreHorizontal aria-hidden="true" />
        </Button>
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="end" sideOffset={4} className={menuBox}>
          <DropdownMenu.Item className={menuItem} onSelect={() => router.push(`/${rawLocale}/erp/forms/${f.id}/edit`)}>{t('ui.editForm')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => router.push(`/${rawLocale}/erp/f/${f.id}`)}>{t('ui.openForm')}</DropdownMenu.Item>
          <DropdownMenu.Separator className="my-1 h-px bg-border" />
          <DropdownMenu.Item className={`${menuItem} text-destructive data-[highlighted]:text-destructive`} onSelect={() => void dropForm(f)}>{t('ui.retireForm')}</DropdownMenu.Item>
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );

  const ruleMenu = (r: Rule) => (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger asChild>
        <Button variant="ghost" size="icon" className={kebab} aria-label={t('ui.automationMenu', { name: erpLabel(r, locale) })}>
          <MoreHorizontal aria-hidden="true" />
        </Button>
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="end" sideOffset={4} className={menuBox}>
          <DropdownMenu.Item className={menuItem} onSelect={() => router.push(ruleHref(r))}>{t('common.edit')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => void toggleRule(r)}>{t(r.active ? 'ui.turnOff' : 'ui.turnOn')}</DropdownMenu.Item>
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );

  const newTableBtn = mod && !mod.retired && (
    <Button variant="outline" className="max-md:h-11" onClick={() => setDlg({ kind: 'new-table', m: mod })}>
      <Plus aria-hidden="true" />{t('home.newTable')}
    </Button>
  );
  const newFormBtn = firstTable && (
    <Button variant="outline" className="max-md:h-11" asChild>
      <Link href={tableHref(firstTable, '/forms')}><Plus aria-hidden="true" />{t('ui.newForm')}<LinkPending /></Link>
    </Button>
  );
  const newRuleBtn = firstTable && (
    <Button variant="outline" className="max-md:h-11" asChild>
      <Link href={tableHref(firstTable, '/automations')}><Plus aria-hidden="true" />{t('ui.newAutomation')}<LinkPending /></Link>
    </Button>
  );

  // ---------------------------------------------------------------- Tables
  const tablesDesktop = layout === 'tiles' ? (
    <div className={tileGrid}>
      {tables.map((x) => (
        <div key={x.id} className={`${tileClass} min-h-26 ${x.retired ? 'bg-band/50' : ''}`}>
          <Link href={tableHref(x)} className="relative flex flex-col gap-1.5 pe-8 outline-none after:absolute after:inset-0 focus-visible:underline">
            <span className="inline-flex items-center gap-2 text-primary">
              <Table2 aria-hidden="true" className="size-4 shrink-0" />
              <span className={`${tileTitle} ${x.retired ? 'text-muted-foreground' : 'text-foreground'}`}>{erpLabel(x, locale)}</span>
            </span>
            {x.counts && <span className="text-13 text-muted-foreground tabular-nums">{t('ui.recordsN', { count: x.counts.rows, n: n(x.counts.rows) })}</span>}
            <LinkPending />
          </Link>
          <span className="mt-auto flex flex-wrap items-center gap-1.5 text-xs text-muted-foreground">
            {x.retired ? <Tag>{t('common.retired')}</Tag> : counts(x)}
          </span>
          {tableMenu(x)}
        </div>
      ))}
    </div>
  ) : (
    <div className="overflow-x-auto">
      <table className={listTable}>
        <thead>
          <tr>
            <th scope="col" className="text-start">{t('ui.colTable')}</th>
            <th scope="col" className="text-end">{t('ui.colRecords')}</th>
            <th scope="col" className="text-end">{t('ui.colForms')}</th>
            <th scope="col" className="text-end">{t('ui.colAutomations')}</th>
            <th scope="col" className="w-12"><span className="sr-only">{t('ui.colMenu')}</span></th>
          </tr>
        </thead>
        <tbody>
          {tables.map((x) => (
            <tr key={x.id} className={x.retired ? 'text-muted-foreground' : undefined}>
              <td>
                <Link href={tableHref(x)} className="relative font-medium outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
                  {erpLabel(x, locale)}<LinkPending />
                </Link>
                {x.retired && <Tag className="ms-2">{t('common.retired')}</Tag>}
              </td>
              <td className="text-end tabular-nums">{x.counts ? n(x.counts.rows) : ''}</td>
              <td className="text-end tabular-nums">{x.counts ? n(x.counts.forms) : ''}</td>
              <td className="text-end tabular-nums">{x.counts ? n(x.counts.automations ?? 0) : ''}</td>
              <td className="relative">{tableMenu(x)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
  const tablesPhone = tables.map((x) => (
    <div key={x.id} className={`${listRow} pe-1`}>
      <Link href={tableHref(x)} className="relative flex min-w-0 flex-1 flex-col gap-0.5 outline-none">
        <span className={`truncate text-15 font-semibold ${x.retired ? 'text-muted-foreground' : ''}`}>{erpLabel(x, locale)}</span>
        <span className="truncate text-xs text-muted-foreground">
          {x.retired ? t('common.retired') : [x.counts ? t('ui.recordsN', { count: x.counts.rows, n: n(x.counts.rows) }) : '', counts(x)].filter(Boolean).join(' · ')}
        </span>
        <LinkPending />
      </Link>
      {tableMenu(x)}
    </div>
  ));

  // ---------------------------------------------------------------- Forms
  const kindLabel = (f: ErpFormSummary) => t(f.kind === 'update' ? 'ui.formUpdate' : 'ui.formCreate');
  const formsDesktop = layout === 'tiles' ? (
    <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
      {forms.map((f) => (
        <div key={f.id} className={`${tileClass} min-h-21`}>
          <Link href={`/${rawLocale}/erp/forms/${f.id}/edit`} className="relative flex flex-col gap-1.5 pe-8 outline-none after:absolute after:inset-0 focus-visible:underline">
            <span className={tileTitle}>{erpLabel(f, locale)}</span>
            <span className={tileNo}>{tableName(f.table_id)}</span>
            <LinkPending />
          </Link>
          <span className="mt-auto flex flex-wrap items-center gap-1.5 text-xs"><Tag>{kindLabel(f)}</Tag></span>
          {formMenu(f)}
        </div>
      ))}
    </div>
  ) : (
    <div className="overflow-x-auto">
      <table className={listTable}>
        <thead>
          <tr>
            <th scope="col" className="text-start">{t('ui.colForm')}</th>
            <th scope="col" className="text-start">{t('ui.colTable')}</th>
            <th scope="col" className="text-start">{t('ui.colKind')}</th>
            <th scope="col" className="w-12"><span className="sr-only">{t('ui.colMenu')}</span></th>
          </tr>
        </thead>
        <tbody>
          {forms.map((f) => (
            <tr key={f.id}>
              <td>
                <Link href={`/${rawLocale}/erp/forms/${f.id}/edit`} className="relative font-medium outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
                  {erpLabel(f, locale)}<LinkPending />
                </Link>
              </td>
              <td>{tableName(f.table_id)}</td>
              <td><Tag>{kindLabel(f)}</Tag></td>
              <td className="relative">{formMenu(f)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
  const formsPhone = forms.map((f) => (
    <div key={f.id} className={`${listRow} pe-1`}>
      <Link href={`/${rawLocale}/erp/forms/${f.id}/edit`} className="relative flex min-w-0 flex-1 flex-col gap-0.5 outline-none">
        <span className="truncate text-15 font-semibold">{erpLabel(f, locale)}</span>
        <span className="truncate text-xs text-muted-foreground">{tableName(f.table_id)} · {kindLabel(f)}</span>
        <LinkPending />
      </Link>
      {formMenu(f)}
    </div>
  ));

  // ---------------------------------------------------------------- Automations
  const shown = rulesReady ? rules! : [];
  const ruleTags = (r: Rule) => (
    <>
      <Tag tone="kind">{kindTag(t, r, boot.tables, locale)}</Tag>
      <Tag tone={r.active ? 'success' : 'neutral'}>{t(r.active ? 'ui.on' : 'ui.off')}</Tag>
    </>
  );
  const ruleHref = (r: Rule) => tableHref(r.table, `/automations/${r.id}`);
  const rulesDesktop = !rulesReady ? (
    <p className="text-sm text-muted-foreground">{t('common.loading')}</p>
  ) : layout === 'tiles' ? (
    <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
      {shown.map((r) => (
        <div key={r.id} className={`${tileClass} min-h-24`}>
          <Link href={ruleHref(r)} className="relative flex flex-col gap-1.5 pe-8 outline-none after:absolute after:inset-0 focus-visible:underline">
            <span className="inline-flex items-center gap-2">
              <Zap aria-hidden="true" className="size-4 shrink-0 text-warning" />
              <span className={tileTitle}>{erpLabel(r, locale)}</span>
            </span>
            <span className={tileNo}>{erpLabel(r.table, locale)} · {triggerText(t, r, r.fields, locale)}</span>
            <LinkPending />
          </Link>
          <span className="mt-auto flex flex-wrap items-center gap-1.5 text-xs">{ruleTags(r)}</span>
          {ruleMenu(r)}
        </div>
      ))}
    </div>
  ) : (
    <div className="overflow-x-auto">
      <table className={listTable}>
        <thead>
          <tr>
            <th scope="col" className="text-start">{t('ui.colAutomation')}</th>
            <th scope="col" className="text-start">{t('ui.colWhen')}</th>
            <th scope="col" className="text-start">{t('ui.colDoes')}</th>
            <th scope="col" className="text-start">{t('ui.colState')}</th>
            <th scope="col" className="w-12"><span className="sr-only">{t('ui.colMenu')}</span></th>
          </tr>
        </thead>
        <tbody>
          {shown.map((r) => (
            <tr key={r.id}>
              <td>
                <Link href={ruleHref(r)} className="relative font-medium outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
                  {erpLabel(r, locale)}<LinkPending />
                </Link>
              </td>
              <td title={whenText(t, r, r.fields, locale)}>{erpLabel(r.table, locale)} · {triggerText(t, r, r.fields, locale)}</td>
              <td title={doesText(t, r, r.fields, boot.tables, locale)}><Tag tone="kind">{kindTag(t, r, boot.tables, locale)}</Tag></td>
              <td><Tag tone={r.active ? 'success' : 'neutral'}>{t(r.active ? 'ui.on' : 'ui.off')}</Tag></td>
              <td className="relative">{ruleMenu(r)}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
  const rulesPhone = !rulesReady
    ? <p className="px-4 py-4 text-sm text-muted-foreground">{t('common.loading')}</p>
    : shown.map((r) => (
      <div key={r.id} className={`${listRow} pe-1`}>
        <Link href={ruleHref(r)} className="relative flex min-w-0 flex-1 flex-col gap-1 outline-none">
          <span className="flex items-center gap-2 text-15 font-semibold">
            <Zap aria-hidden="true" className="size-4 shrink-0 text-warning" />
            <span className="truncate">{erpLabel(r, locale)}</span>
          </span>
          <span className="truncate text-xs text-muted-foreground">{erpLabel(r.table, locale)} · {triggerText(t, r, r.fields, locale)}</span>
          <span className="flex flex-wrap gap-1.5">{ruleTags(r)}</span>
          <LinkPending />
        </Link>
        {ruleMenu(r)}
      </div>
    ));

  const both = (desktop: React.ReactNode, phone: React.ReactNode, empty: string, has: boolean) => (
    !has ? <p className="text-sm text-muted-foreground max-md:p-3">{empty}</p> : (
      <>
        <div className="max-md:hidden">{desktop}</div>
        <div className="overflow-hidden rounded-b-md md:hidden">{phone}</div>
      </>
    )
  );

  return (
    <div className="flex w-full flex-col gap-5">
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h1 className="text-xl font-bold max-md:sr-only">{t('title')}</h1>
        <div className="flex w-full gap-2 md:w-auto">
          <Button variant="outline" className="max-md:h-11 max-md:flex-1" asChild>
            <Link href={`/${rawLocale}/erp/settings`}><Settings aria-hidden="true" />{t('home.settings')}<LinkPending /></Link>
          </Button>
          <Button className="max-md:hidden" onClick={() => setDlg({ kind: 'new-module' })}>
            <Plus aria-hidden="true" />{t('home.newModule')}
          </Button>
        </div>
      </div>

      {modules.length === 0 ? (
        <div className="max-w-prose py-6">
          <h2 className="text-base font-semibold">{t('home.emptyBuilderTitle')}</h2>
          <p className="mt-1 text-sm text-muted-foreground">{t('home.emptyBuilderBody')}</p>
          <Button className="mt-4 max-md:h-11 max-md:w-full" onClick={() => setDlg({ kind: 'new-module' })}>
            <Plus aria-hidden="true" />{t('home.newModule')}
          </Button>
        </div>
      ) : (
        <>
          <div className="flex items-end gap-4 border-b border-border">
            <nav className={`${tabListClass} min-w-0 flex-1 border-b-0`} aria-label={t('ui.moduleTabs')}>
              {modules.map((m) => (
                <button key={m.id} type="button" aria-current={mod?.id === m.id ? 'page' : undefined}
                  className={`${tabClass(mod?.id === m.id)} ${m.retired ? 'italic' : ''}`} onClick={() => setPicked(m.id)}>
                  {m.retired ? t('ui.retiredName', { name: erpLabel(m, locale) }) : erpLabel(m, locale)}
                </button>
              ))}
            </nav>
            <div className="flex shrink-0 items-center gap-2 pb-1.5">
              {mod && (
                <DropdownMenu.Root>
                  <DropdownMenu.Trigger asChild>
                    <Button variant="ghost" size="icon" className="text-muted-foreground max-md:size-11" aria-label={t('home.moduleMenu', { name: modName })}>
                      <MoreHorizontal aria-hidden="true" />
                    </Button>
                  </DropdownMenu.Trigger>
                  <DropdownMenu.Portal>
                    <DropdownMenu.Content align="end" sideOffset={4} className={menuBox}>
                      <DropdownMenu.Item className={menuItem} onSelect={() => setDlg({ kind: 'rename-module', m: mod })}>{t('home.rename')}</DropdownMenu.Item>
                      <DropdownMenu.Item className={`${menuItem} md:hidden`} onSelect={() => setDlg({ kind: 'new-module' })}>{t('home.newModule')}</DropdownMenu.Item>
                      <DropdownMenu.Separator className="my-1 h-px bg-border" />
                      {mod.retired ? (
                        <DropdownMenu.Item className={menuItem} onSelect={async () => { await done(await retireModule(mod.id, false)); }}>{t('home.restoreModule')}</DropdownMenu.Item>
                      ) : (
                        <DropdownMenu.Item className={`${menuItem} text-destructive data-[highlighted]:text-destructive`} onSelect={() => setDlg({ kind: 'retire-module', m: mod })}>
                          {t('home.retireModule')}
                        </DropdownMenu.Item>
                      )}
                    </DropdownMenu.Content>
                  </DropdownMenu.Portal>
                </DropdownMenu.Root>
              )}
              <div className="max-md:hidden">
                <Seg label={t('ui.viewSwitch')} value={layout} onChange={(v) => set({ home: v })}
                  options={[
                    { value: 'tiles', label: t('ui.tiles'), icon: <LayoutGrid aria-hidden="true" className="size-4" /> },
                    { value: 'list', label: t('ui.list'), icon: <List aria-hidden="true" className="size-4" /> },
                  ]} />
              </div>
            </div>
          </div>

          {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}

          {mod && (
            <div className="flex flex-col gap-10 max-md:gap-4">
              <Section prefKey="admin.tables" title={t('ui.tables')} count={n(tables.length)} action={newTableBtn} defaultOpen flush>
                {both(tablesDesktop, tablesPhone, t('home.emptyModuleBuilder'), tables.length > 0)}
              </Section>
              <Section prefKey="admin.forms" title={t('ui.formsIn', { module: modName })} count={n(forms.length)} action={newFormBtn} flush>
                {both(formsDesktop, formsPhone, t('ui.emptyForms'), forms.length > 0)}
              </Section>
              <Section prefKey="admin.automations" title={t('ui.automationsIn', { module: modName })}
                count={rulesReady ? n(shown.length) : '…'} action={newRuleBtn} flush>
                {both(rulesDesktop, rulesPhone, t('ui.emptyAutomations'), !rulesReady || shown.length > 0)}
              </Section>
            </div>
          )}
        </>
      )}

      <NameDialog
        key={dlg?.kind === 'rename-module' ? dlg.m.id : dlg?.kind === 'rename-table' ? dlg.x.id : dlg?.kind ?? 'none'}
        open={dlg?.kind === 'new-module' || dlg?.kind === 'rename-module' || dlg?.kind === 'new-table' || dlg?.kind === 'rename-table'}
        onOpenChange={(o) => { if (!o) setDlg(null); }}
        title={
          dlg?.kind === 'rename-module' ? t('home.renameModuleTitle')
            : dlg?.kind === 'rename-table' ? t('home.renameTableTitle')
              : dlg?.kind === 'new-table' ? t('home.newTableTitle', { module: erpLabel(dlg.m, locale) })
                : t('home.newModuleTitle')
        }
        submitLabel={dlg?.kind === 'rename-module' || dlg?.kind === 'rename-table' ? t('common.save') : t('home.create')}
        initial={dlg?.kind === 'rename-module' ? { name_fa: dlg.m.name_fa, name_en: dlg.m.name_en }
          : dlg?.kind === 'rename-table' ? { name_fa: dlg.x.name_fa, name_en: dlg.x.name_en } : undefined}
        example={dlg?.kind === 'new-table' || dlg?.kind === 'rename-table' ? t('home.tableExample') : t('home.moduleExample')}
        onSubmit={(v: NameValue) => {
          if (dlg?.kind === 'rename-module') return saveModule({ id: dlg.m.id, ...v }).then(done);
          if (dlg?.kind === 'rename-table') return saveTable({ id: dlg.x.id, module_id: dlg.x.module_id, ...v }).then(done);
          if (dlg?.kind === 'new-table') return saveTable({ module_id: dlg.m.id, ...v }).then(done);
          return saveModule(v).then((r) => { if (r.ok) setPicked(r.data.id); return done(r); });
        }}
      />

      <ConfirmDialog
        open={dlg?.kind === 'retire-module' || dlg?.kind === 'retire-table'}
        onOpenChange={(o) => { if (!o) { setDlg(null); setAlert(null); } }}
        title={dlg?.kind === 'retire-module' ? t('home.retireModuleTitle', { name: erpLabel(dlg.m, locale) })
          : dlg?.kind === 'retire-table' ? t('ui.retireTableTitle', { name: erpLabel(dlg.x, locale) }) : ''}
        intro={dlg?.kind === 'retire-module' ? t('home.retireModuleBody') : t('ui.retireTableBody')}
        confirmLabel={t('common.retire')}
        destructive
        pending={pending}
        error={alert}
        onConfirm={async () => {
          if (!dlg || (dlg.kind !== 'retire-module' && dlg.kind !== 'retire-table')) return;
          setPending(true);
          const r = dlg.kind === 'retire-module' ? await retireModule(dlg.m.id, true) : await retireTable(dlg.x.id, true);
          setPending(false);
          if (r.ok) { setDlg(null); router.refresh(); } else setAlert(erpErrorText(t, r, undefined, locale));
        }}
      />
    </div>
  );
}
