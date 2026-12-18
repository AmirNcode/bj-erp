'use client';

import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { ArrowDown, ArrowUp, Pencil, Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { retireModule, saveModule } from '@/lib/actions/erp';
import { erpLabel } from '@/lib/erp/format';
import type { ErpModule, ErpResult } from '@/lib/erp/types';
import { PageHeader } from '../../_components/PageHeader';
import { useViewAs } from '../../_components/ViewAsContext';
import { useErpBoot } from './ErpBootContext';
import { ModalContent } from './ErpModal';
import { NameDialog, type NameValue } from './NameDialog';

type Dlg = { kind: 'new' } | { kind: 'rename'; m: ErpModule } | { kind: 'retire'; m: ErpModule };

const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs';

/** Settings › Modules: order, rename, retire. `tabs` = the tab bar. */
export function ModulesEditor({ tabs }: { tabs: React.ReactNode }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const router = useRouter();
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const canEdit = boot.caps.build && !viewAs;
  const [dlg, setDlg] = useState<Dlg | null>(null);
  const [moving, setMoving] = useState<string | null>(null);
  const [alert, setAlert] = useState<string | null>(null);
  const list = [...boot.modules].sort((a, b) => a.position - b.position);

  const done = async (r: ErpResult<unknown>) => {
    if (r.ok) router.refresh();
    return r;
  };

  /** Moves `m` one place; the neighbour takes its position (kept distinct when both were equal). */
  async function move(i: number, dir: -1 | 1) {
    const a = list[i];
    const b = list[i + dir];
    setMoving(`${a.id}:${dir === -1 ? 'up' : 'down'}`);
    setAlert(null);
    const bPos = a.position !== b.position ? a.position : dir === -1 ? b.position + 1 : b.position - 1;
    const r1 = await saveModule({ id: a.id, name_fa: a.name_fa, name_en: a.name_en, position: b.position });
    const r2 = r1.ok ? await saveModule({ id: b.id, name_fa: b.name_fa, name_en: b.name_en, position: bPos }) : r1;
    setMoving(null);
    if (!r2.ok) setAlert(t(r2.code === 'forbidden' || r2.code === 'not_found' || r2.code === 'read_only' ? `errors.${r2.code}` : 'errors.unknown'));
    router.refresh();
  }

  const add = (
    <Button onClick={() => setDlg({ kind: 'new' })} className="max-md:h-11 max-md:w-full">
      <Plus aria-hidden="true" />
      {t('home.newModule')}
    </Button>
  );
  const iconBtn = 'max-md:size-11';

  /** Move / rename / retire buttons for one module; shared by the table and the phone list. */
  const actions = (m: ErpModule, i: number) => {
    const name = erpLabel(m, locale);
    return (
      <>
        {/* Both arrow slots always take their place (hidden when not available), so the buttons line up row to row. */}
        <Button variant="ghost" size="icon" className={`${iconBtn} ${i > 0 ? '' : 'invisible'}`} pending={moving === `${m.id}:up`} disabled={moving !== null || i === 0} aria-hidden={i === 0 || undefined} aria-label={t('settings.moveUp', { name })} onClick={() => move(i, -1)}>
          <ArrowUp aria-hidden="true" />
        </Button>
        <Button variant="ghost" size="icon" className={`${iconBtn} ${i < list.length - 1 ? '' : 'invisible'}`} pending={moving === `${m.id}:down`} disabled={moving !== null || i === list.length - 1} aria-hidden={i === list.length - 1 || undefined} aria-label={t('settings.moveDown', { name })} onClick={() => move(i, 1)}>
          <ArrowDown aria-hidden="true" />
        </Button>
        <Button variant="outline" onClick={() => setDlg({ kind: 'rename', m })} className="max-md:h-11">
          <Pencil aria-hidden="true" />
          {t('home.rename')}
        </Button>
        {m.retired ? (
          <Button variant="outline" className="max-md:h-11" onClick={async () => { const r = await done(await retireModule(m.id, false)); if (!r.ok) setAlert(t('errors.unknown')); }}>
            {t('home.restoreModule')}
          </Button>
        ) : (
          <Button variant="outline" className="text-destructive md:ms-3 max-md:h-11" onClick={() => setDlg({ kind: 'retire', m })}>
            {t('home.retireModule')}
          </Button>
        )}
      </>
    );
  };

  return (
    <div className="flex w-full flex-col gap-4">
      <PageHeader title={t('settings.title')} action={canEdit ? <div className="w-full sm:w-auto">{add}</div> : undefined} />
      {tabs}
      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}

      {list.length === 0 ? (
        <div className="max-w-prose py-6">
          <p className="text-sm text-muted-foreground">{t('settings.emptyModules')}</p>
          {canEdit && <div className="mt-4 md:w-fit">{add}</div>}
        </div>
      ) : (
        <>
          <div className="hidden overflow-x-auto border-b border-border md:block">
            <table className="data-table w-full">
              <thead>
                <tr>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colModule')}</th>
                  <th scope="col" className="whitespace-nowrap px-3 py-2.5 text-start">{t('settings.colStatus')}</th>
                  <th scope="col" className="w-0 px-3 py-2.5"><span className="sr-only">{t('common.more')}</span></th>
                </tr>
              </thead>
              <tbody className="divide-y divide-border">
                {list.map((m, i) => (
                  <tr key={m.id} className={m.retired ? 'text-muted-foreground' : ''}>
                    <td className="whitespace-nowrap px-3 py-2 font-medium">{erpLabel(m, locale)}</td>
                    <td className="whitespace-nowrap px-3 py-2">
                      <span className={tag}>{t(m.retired ? 'common.retired' : 'settings.active')}</span>
                    </td>
                    <td className="whitespace-nowrap px-3 py-2">
                      {canEdit && <div className="flex items-center justify-end gap-1">{actions(m, i)}</div>}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <ul className="divide-y divide-border border-b border-border md:hidden">
            {list.map((m, i) => (
              <li key={m.id} className={`flex flex-col gap-2.5 py-3.5 ${m.retired ? 'text-muted-foreground' : ''}`}>
                <div className="flex items-center gap-2">
                  <span className="min-w-0 break-words font-medium">{erpLabel(m, locale)}</span>
                  <span className={tag}>{t(m.retired ? 'common.retired' : 'settings.active')}</span>
                </div>
                {canEdit && <div className="flex flex-wrap items-center gap-1.5">{actions(m, i)}</div>}
              </li>
            ))}
          </ul>
        </>
      )}

      <NameDialog
        key={dlg?.kind === 'rename' ? dlg.m.id : dlg?.kind ?? 'none'}
        open={dlg?.kind === 'new' || dlg?.kind === 'rename'}
        onOpenChange={(o) => { if (!o) setDlg(null); }}
        title={dlg?.kind === 'rename' ? t('home.renameModuleTitle') : t('home.newModuleTitle')}
        submitLabel={dlg?.kind === 'rename' ? t('common.save') : t('home.create')}
        initial={dlg?.kind === 'rename' ? { name_fa: dlg.m.name_fa, name_en: dlg.m.name_en } : undefined}
        example={t('home.moduleExample')}
        onSubmit={(v: NameValue) =>
          (dlg?.kind === 'rename' ? saveModule({ id: dlg.m.id, position: dlg.m.position, ...v }) : saveModule(v)).then(done)}
      />

      <RetireDialog module={dlg?.kind === 'retire' ? dlg.m : null} onClose={() => setDlg(null)} onRetire={async (m) => done(await retireModule(m.id, true))} />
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
