'use client';

import { useCallback, useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import Link from 'next/link';
import { useTranslations } from 'next-intl';
import { ArrowDown, ArrowUp } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { LinkPending } from '@/components/LinkPending';
import { listForms, retireForm, saveForm } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { fieldName } from '@/lib/erp/format';
import type { ErpFormDef, FormKind } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { ModalContent } from '../ErpModal';
import { NameDialog, type NameValue } from '../NameDialog';
import type { TableCtx } from '../grid/types';

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx };

/** Table menu › Forms: the table's forms, their order, retire / restore, and the two "new form" doors. */
export function FormsList({ open, onOpenChange, ctx }: Props) {
  const t = useTranslations('erp');
  const router = useRouter();
  const [forms, setForms] = useState<ErpFormDef[] | null>(null);
  const [failed, setFailed] = useState<string | null>(null);
  const [alert, setAlert] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [creating, setCreating] = useState<FormKind | null>(null);
  const [retiring, setRetiring] = useState<ErpFormDef | null>(null);
  const tableId = ctx.table.id;

  const load = useCallback(async () => {
    const r = await listForms(tableId);
    if (r.ok) { setForms(r.data); setFailed(null); }
    else setFailed(erpErrorText(t, r));
  }, [tableId, t]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    void load();
  }, [load]);

  async function move(from: number, to: number) {
    if (!forms) return;
    if (from === to || to < 0 || to >= forms.length) return;
    const next = [...forms];
    next.splice(to, 0, ...next.splice(from, 1));
    const changed = next.filter((f, i) => f.position !== i);
    if (changed.length === 0) return;
    setForms(next.map((f, i) => ({ ...f, position: i })));
    setAlert(null);
    for (const f of changed) {
      const i = next.indexOf(f);
      const r = await saveForm({ id: f.id, position: i });
      if (!r.ok) { setAlert(erpErrorText(t, r)); break; }
    }
    await load();
  }

  async function restore(f: ErpFormDef) {
    setBusy(f.id);
    setAlert(null);
    const r = await retireForm(f.id, true);
    setBusy(null);
    if (r.ok) await load();
    else setAlert(erpErrorText(t, r));
  }

  const nameOf = (f: ErpFormDef) => fieldName(f, ctx.locale);

  return (
    <>
      <Dialog open={open} onOpenChange={onOpenChange}>
        <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-3xl">
          <DialogHeader>
            <DialogTitle>{t('forms.title')}</DialogTitle>
            <DialogDescription className="sr-only">{t('forms.title')}</DialogDescription>
          </DialogHeader>
          {failed && <p role="alert" className="text-sm text-destructive">{failed}</p>}
          {forms && forms.length === 0 && <p className="max-w-prose text-sm text-muted-foreground">{t('forms.empty')}</p>}
          {forms && forms.length > 0 && (
            <div className="overflow-x-auto">
              <table className="data-table w-full text-sm">
                <thead>
                  <tr>
                    <th scope="col" className="text-start">{t('common.nameFa')}</th>
                    <th scope="col" className="text-start"><span className="sr-only">{t('forms.title')}</span></th>
                    <th scope="col" className="text-end"><span className="sr-only">{t('common.edit')}</span></th>
                  </tr>
                </thead>
                <tbody>
                  {forms.map((f, i) => (
                    <tr
                      key={f.id}
                      tabIndex={0}
                      onKeyDown={(e) => {
                        if (!e.altKey || e.target !== e.currentTarget) return;
                        if (e.key === 'ArrowUp') { e.preventDefault(); void move(i, i - 1); }
                        else if (e.key === 'ArrowDown') { e.preventDefault(); void move(i, i + 1); }
                      }}
                      aria-keyshortcuts="Alt+ArrowUp Alt+ArrowDown"
                      className={f.active ? undefined : 'text-muted-foreground'}
                    >
                      <td className="font-medium">{nameOf(f)}</td>
                      <td>
                        <span className="inline-flex flex-wrap gap-1">
                          <span className="rounded-sm bg-secondary px-1.5 py-0.5 text-xs">
                            {f.kind === 'create' ? t('forms.kindCreate') : t('forms.kindUpdate')}
                          </span>
                          {!f.active && <span className="rounded-sm bg-secondary px-1.5 py-0.5 text-xs">{t('common.retired')}</span>}
                        </span>
                      </td>
                      <td>
                        <div className="flex flex-wrap items-center justify-end gap-1">
                          <Button type="button" variant="ghost" size="icon" disabled={i === 0} className="max-md:size-11"
                            aria-label={`${t('build.moveUp')}: ${nameOf(f)}`} onClick={() => void move(i, i - 1)}>
                            <ArrowUp aria-hidden="true" />
                          </Button>
                          <Button type="button" variant="ghost" size="icon" disabled={i === forms.length - 1} className="max-md:size-11"
                            aria-label={`${t('build.moveDown')}: ${nameOf(f)}`} onClick={() => void move(i, i + 1)}>
                            <ArrowDown aria-hidden="true" />
                          </Button>
                          <Button asChild variant="outline" className="max-md:h-11">
                            <Link className="relative" href={`/${ctx.locale}/erp/forms/${f.id}/edit`} aria-label={`${t('forms.edit')}: ${nameOf(f)}`}>
                              {t('common.edit')}
                              <LinkPending />
                            </Link>
                          </Button>
                          {f.active ? (
                            <Button type="button" variant="outline" className="text-destructive max-md:h-11"
                              aria-label={`${t('common.retire')}: ${nameOf(f)}`} onClick={() => setRetiring(f)}>
                              {t('common.retire')}
                            </Button>
                          ) : (
                            <Button type="button" variant="outline" pending={busy === f.id} className="max-md:h-11"
                              aria-label={`${t('common.restore')}: ${nameOf(f)}`} onClick={() => void restore(f)}>
                              {t('common.restore')}
                            </Button>
                          )}
                        </div>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>{t('common.close')}</Button>
            <Button type="button" variant="outline" onClick={() => setCreating('update')}>{t('forms.newUpdate')}</Button>
            <Button type="button" onClick={() => setCreating('create')}>{t('forms.newCreate')}</Button>
          </DialogFooter>
        </ModalContent>
      </Dialog>

      <NameDialog
        key={creating ?? 'none'}
        open={creating !== null}
        onOpenChange={(o) => { if (!o) setCreating(null); }}
        title={creating === 'update' ? t('forms.newUpdate') : t('forms.newCreate')}
        submitLabel={t('home.create')}
        example={t('forms.nameExample')}
        onSubmit={async (v: NameValue) => {
          const id = newId();
          const r = await saveForm({ id, table_id: tableId, kind: creating ?? 'create', ...v });
          if (r.ok) router.push(`/${ctx.locale}/erp/forms/${id}/edit`);
          return r;
        }}
      />

      <Dialog open={retiring !== null} onOpenChange={(o) => { if (!o) setRetiring(null); }}>
        <ModalContent>
          <DialogHeader>
            <DialogTitle>{retiring ? t('forms.retireTitle', { name: nameOf(retiring) }) : ''}</DialogTitle>
            <DialogDescription>{t('forms.retireBody')}</DialogDescription>
          </DialogHeader>
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => setRetiring(null)}>{t('common.cancel')}</Button>
            <Button
              type="button"
              variant="destructive"
              pending={busy === retiring?.id}
              onClick={async () => {
                if (!retiring) return;
                setBusy(retiring.id);
                const r = await retireForm(retiring.id, false);
                setBusy(null);
                setRetiring(null);
                if (r.ok) await load();
                else setAlert(erpErrorText(t, r));
              }}
            >
              {t('common.retire')}
            </Button>
          </DialogFooter>
        </ModalContent>
      </Dialog>
    </>
  );
}
