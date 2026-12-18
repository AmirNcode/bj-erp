'use client';

import { useCallback, useEffect, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { listAutomations, retireAutomation } from '@/lib/actions/erp';
import { isMoment } from '@/lib/erp/automationForm';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel } from '@/lib/erp/format';
import type { Automation } from '@/lib/erp/types';
import { useErpBoot } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';
import type { TableCtx } from '../grid/types';
import { AutomationDialog } from './AutomationDialog';

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx };

const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs';

/** Table menu › Automations: this table's rules, on / off, new and edit (FR-105 §5.1). */
export function AutomationsList({ open, onOpenChange, ctx }: Props) {
  const t = useTranslations('erp');
  const boot = useErpBoot();
  const locale = ctx.locale;
  const [rules, setRules] = useState<Automation[] | null>(null);
  const [failed, setFailed] = useState<string | null>(null);
  const [alert, setAlert] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [editing, setEditing] = useState<Automation | 'new' | null>(null);
  const fields = ctx.table.fields;

  const load = useCallback(async () => {
    const r = await listAutomations(ctx.table.id);
    if (r.ok) { setRules([...r.data].sort((x, y) => x.position - y.position)); setFailed(null); }
    else setFailed(erpErrorText(t, r));
  }, [ctx.table.id, t]);

  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect
    void load();
  }, [load]);

  const fieldName = (id: string) => {
    const f = fields.find((x) => x.id === id);
    return f ? erpLabel(f, locale) : '';
  };
  const optName = (o: { name_fa: string; name_en: string | null }) => (locale === 'en' ? o.name_en || o.name_fa : o.name_fa);
  const when = (r: Automation) => {
    const f = fields.find((x) => x.id === r.trigger.field_id);
    const field = fieldName(r.trigger.field_id);
    if (isMoment(r.trigger.values)) return t(`auto.when_${r.trigger.values}`, { field });
    const values = typeof r.trigger.values === 'boolean'
      ? t(r.trigger.values ? 'common.yes' : 'common.no')
      : (f?.config?.options ?? []).filter((o) => (r.trigger.values as string[]).includes(o.id)).map(optName).join(locale === 'fa' ? '، ' : ', ');
    return t('auto.whenIs', { field, values });
  };
  const does = (r: Automation) => {
    if (r.kind === 'fill') return t('auto.doesFill', { fields: r.action.fills.map((x) => fieldName(x.field_id)).join(locale === 'fa' ? '، ' : ', ') });
    const target = boot.tables.find((x) => x.id === r.action.target_table_id);
    const table = target ? erpLabel(target, locale) : '';
    if (r.kind === 'update') return t('auto.doesUpdate', { table });
    return r.action.names_field_id
      ? t('auto.doesCreateNames', { table, field: fieldName(r.action.names_field_id) })
      : t('auto.doesCreate', { table });
  };

  async function toggle(r: Automation) {
    setBusy(r.id);
    setAlert(null);
    const res = await retireAutomation(r.id, !r.active);
    setBusy(null);
    if (res.ok) await load();
    else setAlert(erpErrorText(t, res, fields, locale));
  }

  return (
    <>
      <Dialog open={open} onOpenChange={onOpenChange}>
        <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-4xl">
          <DialogHeader>
            <DialogTitle>{t('auto.title', { name: erpLabel(ctx.table, locale) })}</DialogTitle>
            <DialogDescription className="sr-only">{t('auto.title', { name: erpLabel(ctx.table, locale) })}</DialogDescription>
          </DialogHeader>
          {failed && <p role="alert" className="text-sm text-destructive">{failed}</p>}
          {rules && rules.length === 0 && <p className="max-w-prose text-sm text-muted-foreground">{t('auto.empty')}</p>}
          {rules && rules.length > 0 && (
            <div className="overflow-x-auto">
              <table className="data-table w-full text-sm">
                <thead>
                  <tr>
                    <th scope="col" className="text-start">{t('work.colName')}</th>
                    <th scope="col" className="text-start">{t('auto.when')}</th>
                    <th scope="col" className="text-start">{t('auto.do')}</th>
                    <th scope="col" className="text-start"><span className="sr-only">{t('auto.on')} / {t('auto.off')}</span></th>
                    <th scope="col" className="text-end"><span className="sr-only">{t('common.edit')}</span></th>
                  </tr>
                </thead>
                <tbody>
                  {rules.map((r) => {
                    const name = erpLabel(r, locale);
                    return (
                      <tr key={r.id} className={r.active ? undefined : 'text-muted-foreground'}>
                        <td className="font-medium">{name}</td>
                        <td>{when(r)}</td>
                        <td>{does(r)}</td>
                        <td>
                          <span className={tag}>{t(r.active ? 'auto.on' : 'auto.off')}</span>
                          {r.warnings.map((w, i) => (
                            <p key={i} className="mt-1 text-xs text-warning">
                              {t('auto.warnInactive', { names: w.names.join(locale === 'fa' ? '، ' : ', ') })}
                            </p>
                          ))}
                        </td>
                        <td>
                          <div className="flex flex-wrap items-center justify-end gap-1">
                            <Button type="button" variant="outline" className="max-md:h-11" aria-label={t('auto.editFor', { name })}
                              onClick={() => setEditing(r)}>
                              {t('common.edit')}
                            </Button>
                            <Button type="button" variant="outline" className="max-md:h-11" pending={busy === r.id}
                              aria-label={t(r.active ? 'auto.turnOffFor' : 'auto.turnOnFor', { name })}
                              onClick={() => void toggle(r)}>
                              {t(r.active ? 'auto.turnOff' : 'auto.turnOn')}
                            </Button>
                          </div>
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          )}
          {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
          <DialogFooter>
            <Button type="button" variant="outline" onClick={() => onOpenChange(false)}>{t('common.close')}</Button>
            <Button type="button" onClick={() => setEditing('new')}>
              <Plus aria-hidden="true" />
              {t('auto.new')}
            </Button>
          </DialogFooter>
        </ModalContent>
      </Dialog>

      {editing && (
        <AutomationDialog
          key={editing === 'new' ? 'new' : editing.id}
          open
          onOpenChange={(o) => { if (!o) setEditing(null); }}
          ctx={ctx}
          rule={editing === 'new' ? undefined : editing}
          onSaved={() => void load()}
        />
      )}
    </>
  );
}
