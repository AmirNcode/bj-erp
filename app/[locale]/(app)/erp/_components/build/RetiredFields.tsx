'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { retireField } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel } from '@/lib/erp/format';
import { ModalContent } from '../ErpModal';
import type { TableCtx } from '../grid/types';

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx };

export function RetiredFields({ open, onOpenChange, ctx }: Props) {
  const t = useTranslations('erp');
  const [busy, setBusy] = useState<string | null>(null);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const retired = ctx.table.fields.filter((f) => !f.active);

  async function restore(id: string) {
    setBusy(id);
    setErrors((e) => { const { [id]: _drop, ...rest } = e; void _drop; return rest; });
    const r = await retireField(id, true);
    if (r.ok) await ctx.reloadTable();
    setBusy(null);
    if (!r.ok) setErrors((e) => ({ ...e, [id]: restoreError(id, r) }));
  }

  /** A formula refused because a field it reads is retired names those fields (the generic `retired` text does not). */
  function restoreError(id: string, r: Parameters<typeof erpErrorText>[1]): string {
    const fields = ctx.table.fields;
    const f = fields.find((x) => x.id === id);
    if (r.reason === 'retired' && f?.type === 'formula') {
      const off = (f.config.reads ?? []).map((rid) => fields.find((x) => x.id === rid)).filter((x) => x && !x.active);
      if (off.length > 0) {
        return t('formulas.err_restore_retired', {
          names: off.map((x) => erpLabel(x!, ctx.locale)).join(ctx.locale === 'fa' ? '، ' : ', '),
        });
      }
    }
    return erpErrorText(t, r, fields, ctx.locale);
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-xl">
        <DialogHeader>
          <DialogTitle>{t('build.retiredFieldsTitle')}</DialogTitle>
          <DialogDescription className="max-w-prose">{t('build.retiredIntro')}</DialogDescription>
        </DialogHeader>
        {retired.length === 0 ? (
          <p className="max-w-prose text-sm text-muted-foreground">{t('build.noRetiredFields')}</p>
        ) : (
          <ul className="grid gap-2">
            {retired.map((f) => {
              const name = erpLabel(f, ctx.locale);
              return (
                <li key={f.id} className="grid gap-1 rounded-md border border-border px-3 py-2">
                  <div className="flex items-center justify-between gap-3">
                    <span className="grid min-w-0 text-sm">
                      <span className="truncate font-medium">{name}</span>
                      <span className="text-xs text-muted-foreground">
                        {t(`types.${f.type}`)}{f.type === 'link' && ` ${t('build.bothSides')}`}
                      </span>
                    </span>
                    <Button type="button" variant="outline" pending={busy === f.id} aria-label={t('build.restoreField', { name })}
                      onClick={() => restore(f.id)} className="max-md:h-11">
                      {t('common.restore')}
                    </Button>
                  </div>
                  {errors[f.id] && <p role="alert" className="text-sm text-destructive">{errors[f.id]}</p>}
                </li>
              );
            })}
          </ul>
        )}
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>{t('common.close')}</Button>
        </DialogFooter>
      </ModalContent>
    </Dialog>
  );
}
