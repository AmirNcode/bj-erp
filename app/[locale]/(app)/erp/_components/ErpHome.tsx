'use client';

import { useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { ChevronDown, MoreHorizontal, Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { LinkPending } from '@/components/LinkPending';
import { retireModule, saveModule, saveTable } from '@/lib/actions/erp';
import { erpLabel, formatNumber } from '@/lib/erp/format';
import type { ErpModule, ErpResult, WorkList } from '@/lib/erp/types';
import { PageHeader } from '../../_components/PageHeader';
import { useViewAs } from '../../_components/ViewAsContext';
import { AssignedWork } from './AssignedWork';
import { useErpBoot } from './ErpBootContext';
import { ModalContent } from './ErpModal';
import { NameDialog, type NameValue } from './NameDialog';

type Dlg =
  | { kind: 'new-module' }
  | { kind: 'rename-module'; m: ErpModule }
  | { kind: 'new-table'; m: ErpModule }
  | { kind: 'retire-module'; m: ErpModule };

const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs';
const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';

export function ErpHome({ hasSales, work = null }: { hasSales: boolean; work?: WorkList | null }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const router = useRouter();
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const build = boot.caps.build && !viewAs;
  const [dlg, setDlg] = useState<Dlg | null>(null);

  const modules = [...boot.modules]
    .filter((m) => build || (!m.retired && boot.tables.some((x) => x.module_id === m.id && !x.retired)))
    .sort((a, b) => Number(a.retired) - Number(b.retired) || a.position - b.position);
  const active = modules.filter((m) => !m.retired);
  const retired = modules.filter((m) => m.retired);
  const tablesOf = (m: ErpModule) =>
    boot.tables.filter((x) => x.module_id === m.id && (build || !x.retired)).sort((a, b) => a.position - b.position);

  const formsOf = (tableId: string) =>
    boot.forms
      .filter((f) => f.table_id === tableId && f.active)
      .sort((a, b) => Number(a.kind === 'update') - Number(b.kind === 'update') || a.position - b.position);

  const done = async (r: ErpResult<unknown>) => {
    if (r.ok) router.refresh();
    return r;
  };
  const newModule = (
    <Button onClick={() => setDlg({ kind: 'new-module' })} className="max-md:h-11 max-md:w-full">
      <Plus aria-hidden="true" />
      {t('home.newModule')}
    </Button>
  );

  const renderModule = (m: ErpModule) => {
      const tables = tablesOf(m);
      const name = erpLabel(m, locale);
      return (
        <section key={m.id} aria-labelledby={`m-${m.id}`} className="flex flex-col gap-2">
          <div className="flex items-center gap-2">
            <h2 id={`m-${m.id}`} className={`text-lg font-semibold ${m.retired ? 'text-muted-foreground' : ''}`}>{name}</h2>
            {m.retired && <span className={tag}>{t('common.retired')}</span>}
            {build && (
              <DropdownMenu.Root>
                <DropdownMenu.Trigger asChild>
                  <Button variant="ghost" size="icon" aria-label={t('home.moduleMenu', { name })} className="max-md:size-11">
                    <MoreHorizontal aria-hidden="true" />
                  </Button>
                </DropdownMenu.Trigger>
                <DropdownMenu.Portal>
                  <DropdownMenu.Content align="start" sideOffset={4} className="z-50 min-w-48 rounded-lg border bg-popover p-1 text-popover-foreground">
                    <DropdownMenu.Item className={menuItem} onSelect={() => setDlg({ kind: 'rename-module', m })}>{t('home.rename')}</DropdownMenu.Item>
                    {!m.retired && (
                      <DropdownMenu.Item className={menuItem} onSelect={() => setDlg({ kind: 'new-table', m })}>{t('home.newTable')}</DropdownMenu.Item>
                    )}
                    <DropdownMenu.Separator className="my-1 h-px bg-border" />
                    {m.retired ? (
                      <DropdownMenu.Item className={menuItem} onSelect={async () => { await done(await retireModule(m.id, false)); }}>
                        {t('home.restoreModule')}
                      </DropdownMenu.Item>
                    ) : (
                      <DropdownMenu.Item className={`${menuItem} text-destructive`} onSelect={() => setDlg({ kind: 'retire-module', m })}>
                        {t('home.retireModule')}
                      </DropdownMenu.Item>
                    )}
                  </DropdownMenu.Content>
                </DropdownMenu.Portal>
              </DropdownMenu.Root>
            )}
          </div>

          {tables.length > 0 ? (
            <div className="overflow-x-auto border-b border-border">
              <table className="data-table w-full table-fixed [&_td]:px-3 [&_td]:py-2 [&_th]:px-3 [&_th]:py-2.5">
                <thead>
                  <tr>
                    <th scope="col" className="whitespace-nowrap text-start">{t('home.colTable')}</th>
                    <th scope="col" className="w-40 whitespace-nowrap text-start">{t('home.colAccess')}</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-border">
                  {tables.map((x) => (
                    <tr key={x.id}>
                      <td className={`whitespace-nowrap ${x.retired ? 'text-muted-foreground' : ''}`}>
                        <Link href={`/${rawLocale}/erp/t/${x.id}`} className="relative inline-flex items-center gap-1 rounded-sm font-medium outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
                          {erpLabel(x, locale)}
                          <LinkPending />
                        </Link>
                        {x.retired && <span className={`${tag} ms-2`}>{t('common.retired')}</span>}
                        {formsOf(x.id).length > 0 && (
                          <div role="group" aria-label={t('home.forms')} className="mt-1 flex flex-wrap gap-1.5">
                            {formsOf(x.id).map((f) => (
                              <Link
                                key={f.id}
                                href={`/${rawLocale}/erp/f/${f.id}`}
                                className="relative inline-flex h-7 items-center rounded-md border border-input bg-background px-2.5 text-xs font-medium outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-9"
                              >
                                {erpLabel(f, locale)}
                                <LinkPending />
                              </Link>
                            ))}
                          </div>
                        )}
                      </td>
                      <td className="w-40 whitespace-nowrap">
                        <span className={tag}>{t(x.access === 'edit' ? 'home.accessEdit' : x.access === 'form' ? 'home.accessForm' : 'home.accessView')}</span>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          ) : (
            build && (
              <div className="max-w-prose py-2">
                <p className="text-sm text-muted-foreground">{t('home.emptyModuleBuilder')}</p>
                {!m.retired && (
                  <Button variant="outline" className="mt-2 max-md:h-11 max-md:w-full" onClick={() => setDlg({ kind: 'new-table', m })}>
                    <Plus aria-hidden="true" />
                    {t('home.newTable')}
                  </Button>
                )}
              </div>
            )
          )}
        </section>
      );
    };

  return (
    <div className="flex w-full flex-col gap-4">
      <PageHeader
        section
        title={t('title')}
        action={build ? (
          <div className="flex w-full flex-col-reverse gap-2 sm:w-auto sm:flex-row">
            <Link
              href={`/${rawLocale}/erp/settings`}
              className="relative inline-flex h-9 items-center justify-center gap-2 rounded-md border border-input bg-background px-4 text-sm font-medium outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-11"
            >
              {t('home.settings')}
              <LinkPending />
            </Link>
            {newModule}
          </div>
        ) : undefined}
      />

      {hasSales && (
        <p className="text-sm">
          <Link href={`/${rawLocale}/sales`} className="relative inline-flex items-center gap-1 rounded-sm text-primary underline-offset-4 outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50">
            {t('home.salesCurrent')}
            <LinkPending />
          </Link>
        </p>
      )}

      {work && <AssignedWork initial={work} />}

      {modules.length === 0 && (
        <div className="max-w-prose py-6">
          <h2 className="text-base font-semibold">{t(build ? 'home.emptyBuilderTitle' : 'home.emptyOtherTitle')}</h2>
          <p className="mt-1 text-sm text-muted-foreground">{t(build ? 'home.emptyBuilderBody' : 'home.emptyOtherBody')}</p>
          {build && <div className="mt-4 md:w-fit">{newModule}</div>}
        </div>
      )}

      {active.map(renderModule)}
      {retired.length > 0 && (
        <details className="group border-t border-border">
          <summary className="flex min-h-11 cursor-pointer list-none items-center gap-2 rounded-sm text-sm font-medium text-muted-foreground outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 md:min-h-9 [&::-webkit-details-marker]:hidden">
            {/* Closed: points to the reading end (right in en, left in fa); open: down. */}
            <ChevronDown aria-hidden="true" className={`size-4 transition-transform group-open:rotate-0! ${locale === 'fa' ? 'rotate-90' : '-rotate-90'}`} />
            {t('home.retiredGroup', { n: formatNumber(retired.length, 0, locale) })}
          </summary>
          <div className="mt-2 flex flex-col gap-4">{retired.map(renderModule)}</div>
        </details>
      )}

      <NameDialog
        key={dlg?.kind === 'rename-module' ? dlg.m.id : dlg?.kind ?? 'none'}
        open={dlg?.kind === 'new-module' || dlg?.kind === 'rename-module' || dlg?.kind === 'new-table'}
        onOpenChange={(o) => { if (!o) setDlg(null); }}
        title={
          dlg?.kind === 'rename-module' ? t('home.renameModuleTitle')
            : dlg?.kind === 'new-table' ? t('home.newTableTitle', { module: erpLabel(dlg.m, locale) })
              : t('home.newModuleTitle')
        }
        submitLabel={dlg?.kind === 'rename-module' ? t('common.save') : t('home.create')}
        initial={dlg?.kind === 'rename-module' ? { name_fa: dlg.m.name_fa, name_en: dlg.m.name_en } : undefined}
        example={dlg?.kind === 'new-table' ? t('home.tableExample') : t('home.moduleExample')}
        onSubmit={(v: NameValue) => {
          if (dlg?.kind === 'rename-module') return saveModule({ id: dlg.m.id, ...v }).then(done);
          if (dlg?.kind === 'new-table') return saveTable({ module_id: dlg.m.id, ...v }).then(done);
          return saveModule(v).then(done);
        }}
      />

      <RetireDialog
        module={dlg?.kind === 'retire-module' ? dlg.m : null}
        onClose={() => setDlg(null)}
        onRetire={async (m) => done(await retireModule(m.id, true))}
      />
    </div>
  );
}

function RetireDialog({ module: m, onClose, onRetire }: {
  module: ErpModule | null; onClose: () => void; onRetire: (m: ErpModule) => Promise<ErpResult<unknown>>;
}) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);
  return (
    <Dialog open={m !== null} onOpenChange={(o) => { if (!o) { setAlert(null); onClose(); } }}>
      <ModalContent>
        {m && (
          <>
            <DialogHeader>
              <DialogTitle>{t('home.retireModuleTitle', { name: erpLabel(m, locale) })}</DialogTitle>
              <DialogDescription>{t('home.retireModuleBody')}</DialogDescription>
            </DialogHeader>
            {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
            <DialogFooter>
              <Button variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
              <Button
                variant="destructive"
                pending={pending}
                onClick={async () => {
                  setPending(true);
                  const r = await onRetire(m);
                  setPending(false);
                  if (r.ok) onClose();
                  else setAlert(t(r.code === 'forbidden' || r.code === 'not_found' || r.code === 'read_only' ? `errors.${r.code}` : 'errors.unknown'));
                }}
              >
                {t('common.retire')}
              </Button>
            </DialogFooter>
          </>
        )}
      </ModalContent>
    </Dialog>
  );
}
