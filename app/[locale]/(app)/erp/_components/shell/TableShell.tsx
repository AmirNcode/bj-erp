'use client';

import { useState } from 'react';
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { ChevronDown, ChevronRight, FileText, Plus, ShieldCheck, Table2, Zap } from 'lucide-react';
import { LinkPending } from '@/components/LinkPending';
import { saveTable } from '@/lib/actions/erp';
import { erpLabel } from '@/lib/erp/format';
import { MODULE_LEVEL, sectionOf, sectionPath, type Section } from '@/lib/erp/sections';
import type { ErpTableSummary } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { PageRefreshButton } from '../../../_components/PageRefreshButton';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useErpBoot } from '../ErpBootContext';
import { NameDialog, type NameValue } from '../NameDialog';

const ICONS: Record<Section, typeof Table2> = { data: Table2, forms: FileText, automations: Zap, access: ShieldCheck };

const menuItem =
  'flex min-h-10 cursor-pointer items-center gap-2 rounded-sm px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';
const menuContent = 'z-50 min-w-52 rounded-md border border-border bg-popover p-1 text-popover-foreground';

/**
 * The table page frame (docs/ERP-UI.md §5): top bar (ERP › module ▾, the module's sections, updated
 * time), the module's tables as folder tabs (Data and Access only) and, on phones, a module picker
 * plus a section picker. `data-rail` switches the app shell to the 64px icon rail.
 */
export function TableShell({ tableId, updatedAt, children }: { tableId: string; updatedAt: string; children: React.ReactNode }) {
  const t = useTranslations('erp.shell');
  const th = useTranslations('erp.home');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const router = useRouter();
  const pathname = usePathname();
  const [adding, setAdding] = useState(false);

  const table = boot.tables.find((x) => x.id === tableId);
  const frame = (body: React.ReactNode) => (
    <div data-rail data-wide className="flex min-h-0 flex-1 flex-col bg-background">{body}</div>
  );
  // An unknown table: the page itself answers 404.
  if (!table) return frame(children);

  const build = boot.caps.build && viewAs === null;
  const section = sectionOf(pathname);
  const byPos = (a: ErpTableSummary, b: ErpTableSummary) => a.position - b.position;
  const visible = (x: ErpTableSummary) => !x.retired || x.id === tableId;
  const tables = boot.tables.filter((x) => x.module_id === table.module_id && visible(x)).sort(byPos);
  const mod = boot.modules.find((m) => m.id === table.module_id);
  const moduleTables = new Set(tables.map((x) => x.id));
  const hasForms = boot.forms.some((f) => f.active && moduleTables.has(f.table_id));
  const sections: Section[] = build ? ['data', 'forms', 'automations', 'access'] : hasForms ? ['data', 'forms'] : ['data'];
  const modules = boot.modules
    .filter((m) => !m.retired || m.id === table.module_id)
    .map((m) => ({ m, first: boot.tables.filter((x) => x.module_id === m.id && !x.retired).sort(byPos)[0] }))
    .filter((x) => x.first || x.m.id === table.module_id)
    .sort((a, b) => a.m.position - b.m.position);
  const href = (id: string, s: Section) => `/${rawLocale}${sectionPath(id, s)}`;
  // Another module keeps a module-level section; a table section falls back to Data there.
  const moduleHref = (first: ErpTableSummary) => href(first.id, MODULE_LEVEL.includes(section) ? section : 'data');
  const tableHref = (id: string) => href(id, section === 'access' ? 'access' : 'data');
  const label = (s: Section) => t(s);
  const showTables = section === 'data' || section === 'access';

  const moduleMenu = (big: boolean) => (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger asChild>
        <button
          type="button"
          aria-label={t('switchModule')}
          className={cn(
            'inline-flex items-center gap-1 rounded-sm px-1.5 font-bold text-foreground outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50',
            big ? 'h-10 text-lg' : 'h-11 text-base',
          )}
        >
          <span className="truncate">{mod ? erpLabel(mod, locale) : ''}</span>
          <ChevronDown className="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
        </button>
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="start" sideOffset={4} className={menuContent}>
          {modules.map(({ m, first }) => (
            <DropdownMenu.Item key={m.id} asChild disabled={!first}>
              {first ? (
                <Link href={moduleHref(first)} aria-current={m.id === table.module_id ? 'page' : undefined}
                  className={cn(menuItem, m.id === table.module_id && 'font-semibold text-primary')}>
                  {erpLabel(m, locale)}
                </Link>
              ) : <span className={cn(menuItem, 'text-muted-foreground')}>{erpLabel(m, locale)}</span>}
            </DropdownMenu.Item>
          ))}
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );

  return frame(
    <>
      {/* Desktop top bar */}
      <header className="hidden h-14 shrink-0 items-stretch justify-between gap-4 border-b border-border bg-background px-5 md:flex">
        <div className="flex min-w-0 items-center gap-1.5">
          <Link href={`/${rawLocale}/erp`} className="relative rounded-sm text-sm text-muted-foreground outline-none hover:text-foreground focus-visible:ring-[3px] focus-visible:ring-ring/50">
            {t('erp')}
            <LinkPending />
          </Link>
          <ChevronRight className="size-4 shrink-0 text-muted-foreground rtl:rotate-180" aria-hidden="true" />
          {moduleMenu(true)}
        </div>
        <nav aria-label={t('sections')} className="flex items-stretch gap-7">
          {sections.map((s) => {
            const Icon = ICONS[s];
            const on = s === section;
            return (
              <Link
                key={s}
                href={href(tableId, s)}
                aria-current={on ? 'page' : undefined}
                className={cn(
                  'relative inline-flex items-center gap-1.5 whitespace-nowrap border-b-[3px] text-sm outline-none transition-colors focus-visible:ring-[3px] focus-visible:ring-ring/50 has-[[data-pending=true]]:animate-pulse',
                  on ? 'border-primary font-semibold text-foreground' : 'border-transparent text-muted-foreground hover:text-foreground',
                )}
              >
                <Icon className="size-4" aria-hidden="true" />
                {label(s)}
                <LinkPending className="hidden" />
              </Link>
            );
          })}
        </nav>
        <div className="flex items-center">
          <PageRefreshButton initialUpdatedAt={updatedAt} className="border-0 text-muted-foreground" />
        </div>
      </header>

      {/* Phone: module picker at the start, section picker at the end */}
      <div className="flex items-center justify-between gap-2 md:hidden">
        {moduleMenu(false)}
        {sections.length > 1 && (
          <DropdownMenu.Root>
            <DropdownMenu.Trigger asChild>
              <button
                type="button"
                aria-label={t('section')}
                className="inline-flex h-11 items-center gap-1.5 rounded-sm border border-input px-3 text-sm font-medium outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50"
              >
                {label(section)}
                <ChevronDown className="size-4 text-muted-foreground" aria-hidden="true" />
              </button>
            </DropdownMenu.Trigger>
            <DropdownMenu.Portal>
              <DropdownMenu.Content align="end" sideOffset={4} className={menuContent}>
                {sections.map((s) => {
                  const Icon = ICONS[s];
                  return (
                    <DropdownMenu.Item key={s} asChild>
                      <Link href={href(tableId, s)} aria-current={s === section ? 'page' : undefined}
                        className={cn(menuItem, 'min-h-11', s === section && 'font-semibold text-primary')}>
                        <Icon className="size-4" aria-hidden="true" />
                        {label(s)}
                      </Link>
                    </DropdownMenu.Item>
                  );
                })}
              </DropdownMenu.Content>
            </DropdownMenu.Portal>
          </DropdownMenu.Root>
        )}
      </div>

      {showTables && (
        <nav
          aria-label={t('tables')}
          className="flex h-[42px] shrink-0 items-end gap-0.5 overflow-x-auto overflow-y-hidden border-b border-border bg-band px-3 [scrollbar-width:none] max-md:-mx-4 max-md:mt-2"
        >
          {tables.map((x) => {
            const on = x.id === tableId;
            return (
              <Link
                key={x.id}
                href={tableHref(x.id)}
                aria-current={on ? 'page' : undefined}
                className={cn(
                  'relative -mb-px inline-flex h-[34px] shrink-0 items-center whitespace-nowrap rounded-t-sm border border-b-0 px-3.5 text-13 outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 has-[[data-pending=true]]:animate-pulse max-md:h-10',
                  on ? 'border-border bg-background font-semibold text-foreground' : 'border-transparent text-neutral-tag-foreground hover:text-foreground',
                  x.retired && 'italic',
                )}
              >
                {erpLabel(x, locale)}
                <LinkPending className="hidden" />
              </Link>
            );
          })}
          {build && mod && (
            <>
              <span aria-hidden="true" className="mx-3 mb-2 h-[18px] w-px shrink-0 bg-input" />
              <button
                type="button"
                onClick={() => setAdding(true)}
                className="mb-0 inline-flex h-[34px] shrink-0 items-center gap-1.5 self-end rounded-sm px-2.5 text-13 font-medium text-primary outline-none hover:bg-secondary focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-10"
              >
                <Plus className="size-4" aria-hidden="true" />
                {t('addTable')}
              </button>
            </>
          )}
        </nav>
      )}

      {children}

      {build && mod && (
        <NameDialog
          open={adding}
          onOpenChange={setAdding}
          title={t('addTable')}
          submitLabel={t('addTable')}
          example={th('tableExample')}
          onSubmit={async (v: NameValue) => {
            const r = await saveTable({ module_id: mod.id, ...v });
            if (r.ok) {
              router.push(href(r.data.id, 'data'));
              router.refresh();
            }
            return r;
          }}
        />
      )}
    </>,
  );
}
