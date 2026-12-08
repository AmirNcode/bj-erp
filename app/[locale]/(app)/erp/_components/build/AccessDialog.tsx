'use client';

import { useEffect, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { erpAccess, setAccess } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { fieldName } from '@/lib/erp/format';
import type { Access, AccessRow } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';
import type { TableCtx } from '../grid/types';

type Level = Access | 'none';
type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx };

export function AccessDialog({ open, onOpenChange, ctx }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-2xl">
        <Form ctx={ctx} onClose={() => onOpenChange(false)} />
      </ModalContent>
    </Dialog>
  );
}

function Form({ ctx, onClose }: { ctx: TableCtx; onClose: () => void }) {
  const t = useTranslations('erp');
  const [rows, setRows] = useState<AccessRow[] | null>(null);
  const [levels, setLevels] = useState<Record<string, Level>>({});
  const [alert, setAlert] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const tableId = ctx.table.id;

  useEffect(() => {
    let live = true;
    erpAccess(tableId).then((r) => {
      if (!live) return;
      if (!r.ok) return setAlert(erpErrorText(t, r));
      setRows(r.data);
      setLevels(Object.fromEntries(r.data.map((x) => [x.role_id, x.level ?? 'none'])));
    });
    return () => { live = false; };
  }, [tableId, t]);

  async function save() {
    if (!rows) return;
    setAlert(null);
    setPending(true);
    const r = await setAccess(tableId, rows.flatMap((x) => (levels[x.role_id] && levels[x.role_id] !== 'none'
      ? [{ role_id: x.role_id, level: levels[x.role_id] as Access }] : [])));
    setPending(false);
    if (r.ok) return onClose();
    setAlert(erpErrorText(t, r));
  }

  const name = fieldName(ctx.table, ctx.locale);
  const opts: { v: Level; k: string }[] = [{ v: 'none', k: 'levelNone' }, { v: 'view', k: 'levelView' }, { v: 'form', k: 'levelForm' }, { v: 'edit', k: 'levelEdit' }];

  return (
    <div className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{t('build.accessTitle', { name })}</DialogTitle>
        <DialogDescription className="max-w-prose">{t('build.accessNote')}</DialogDescription>
      </DialogHeader>

      {rows && rows.length === 0 && <p className="max-w-prose text-sm text-muted-foreground">{t('build.noRoles')}</p>}
      {rows && rows.length > 0 && (
        <div className="overflow-x-auto border-b border-border">
          <table className="data-table w-full [&_td]:px-3 [&_td]:py-2 [&_th]:px-3 [&_th]:py-2.5">
            <thead>
              <tr>
                <th scope="col" className="whitespace-nowrap text-start">{t('build.colRole')}</th>
                <th scope="col" className="whitespace-nowrap text-start">{t('build.colLevel')}</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-border">
              {rows.map((x) => (
                <tr key={x.role_id}>
                  <td>
                    <span className="whitespace-nowrap font-medium">{x.name}</span>
                    {!x.erp && <p className="mt-0.5 max-w-prose text-sm text-destructive">{t('build.erpOff')}</p>}
                  </td>
                  <td className="align-top">
                    <div role="radiogroup" aria-label={t('build.levelFor', { role: x.name })} className="inline-flex">
                      {opts.map((o) => {
                        const on = (levels[x.role_id] ?? 'none') === o.v;
                        return (
                          <label key={o.v} className={`relative flex min-h-9 cursor-pointer items-center whitespace-nowrap border px-3 text-sm first:rounded-s-md last:rounded-e-md max-md:min-h-11 [&:not(:first-child)]:-ms-px has-[:focus-visible]:z-10 has-[:focus-visible]:ring-[3px] has-[:focus-visible]:ring-ring/50 ${on ? 'z-[1] border-primary bg-accent font-semibold' : 'border-input'}`}>
                            <input
                              type="radio"
                              name={`lvl-${x.role_id}`}
                              className="sr-only"
                              checked={on}
                              aria-checked={on}
                              onChange={() => setLevels((l) => ({ ...l, [x.role_id]: o.v }))}
                            />
                            {t(`build.${o.k}`)}
                          </label>
                        );
                      })}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <ul className="grid max-w-prose gap-1 text-sm text-muted-foreground">
        {opts.map((o) => <li key={o.v}>{t(`build.${o.k}Hint`)}</li>)}
      </ul>
      {!rows && !alert && <p className="text-sm text-muted-foreground">{t('common.loading')}</p>}

      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="button" pending={pending} onClick={save}>{t('common.save')}</Button>
      </DialogFooter>
    </div>
  );
}
