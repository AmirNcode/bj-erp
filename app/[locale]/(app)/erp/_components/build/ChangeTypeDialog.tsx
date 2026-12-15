'use client';

import { useId, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { changeType } from '@/lib/actions/erp';
import { erpErrorText, typeTargets } from '@/lib/erp/fieldForm';
import { displayCell, erpLabel } from '@/lib/erp/format';
import { nativeSelectClass } from '@/lib/native-select';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import type { ErpField, FieldConfig, FieldType, TypeChangePreview } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';
import { useErpBoot } from '../ErpBootContext';
import type { TableCtx } from '../grid/types';
import { CurrencyFieldPicker, DecimalsSelect, PercentDecimalsSelect, RatingMaxSelect } from './FieldDialog';

type Props = { open: boolean; onOpenChange: (o: boolean) => void; ctx: TableCtx; field: ErpField; onOpenRow?: (rowId: string) => void };

export function ChangeTypeDialog({ open, onOpenChange, ...rest }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-2xl">
        <Form onClose={() => onOpenChange(false)} {...rest} />
      </ModalContent>
    </Dialog>
  );
}

function Form({ ctx, field, onClose, onOpenRow }: Omit<Props, 'open' | 'onOpenChange'> & { onClose: () => void }) {
  const t = useTranslations('erp');
  const { places } = useErpBoot();
  const id = useId();
  const name = erpLabel(field, ctx.locale);
  const targets = typeTargets(field, field.id === ctx.table.primary_field_id);
  const [target, setTarget] = useState<FieldType>(targets[0]);
  const [decimals, setDecimals] = useState(field.config.decimals ?? (targets[0] === 'money' ? 2 : 0));
  const [ratingMax, setRatingMax] = useState(5);
  const [currencyId, setCurrencyId] = useState('');
  const [showRial, setShowRial] = useState(false);
  const [extra, setExtra] = useState<ErpField[]>([]);
  const [checked, setChecked] = useState<{ key: string; res: TypeChangePreview } | null>(null);
  const [checking, setChecking] = useState(false);
  const [pending, setPending] = useState(false);
  const [note, setNote] = useState<string | null>(null); // inline message next to the buttons
  const [alert, setAlert] = useState<string | null>(null);

  const fields = [...ctx.table.fields, ...extra.filter((x) => !ctx.table.fields.some((f) => f.id === x.id))];
  const config = (): FieldConfig => {
    if (target === 'number' || target === 'percent') return { decimals };
    if (target === 'rating') return { max: ratingMax };
    if (target === 'money') return { decimals, currency_field_id: currencyId || undefined, show_rial: showRial };
    return {};
  };
  const key = JSON.stringify([target, config()]);
  const current = checked && checked.key === key ? checked.res : null; // any setting change voids the check

  async function check() {
    setChecking(true);
    setNote(null);
    setAlert(null);
    const r = await changeType(field.id, target, config(), true);
    setChecking(false);
    if (r.ok) setChecked({ key, res: r.data as TypeChangePreview });
    else setAlert(erpErrorText(t, r));
  }

  async function change() {
    setAlert(null);
    if (!current || current.failing_count > 0) return;
    setNote(null);
    setPending(true);
    const r = await changeType(field.id, target, config(), false);
    if (r.ok) await ctx.reloadTable();
    setPending(false);
    if (r.ok) return onClose();
    setNote(erpErrorText(t, r));
  }

  const primary = fields.find((f) => f.id === ctx.table.primary_field_id);
  const rowLabel = (rowId: string) => {
    const row = ctx.rows.find((r) => r.id === rowId);
    const v = primary && row ? displayCell(primary, row.cells[primary.id], { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places, cells: row.cells }) : '';
    return v || rowId.slice(0, 8);
  };
  const cellText = (v: unknown) => {
    const s = displayCell(field, v as never, { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places });
    return s || (typeof v === 'object' ? JSON.stringify(v) : String(v));
  };
  const openRow = (rowId: string) => {
    onClose();
    onOpenRow?.(rowId);
  };

  return (
    <div className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{t('build.changeTypeTitle', { name })}</DialogTitle>
        <DialogDescription className="sr-only">{t('build.changeTypeTitle', { name })}</DialogDescription>
      </DialogHeader>

      {targets.length === 0 ? (
        <>
          <p className="max-w-prose text-sm">{t('build.noTargets')}</p>
          <DialogFooter><Button type="button" variant="outline" onClick={onClose}>{t('common.close')}</Button></DialogFooter>
        </>
      ) : (
        <>
          <div className="grid gap-1.5">
            <label htmlFor={`${id}-t`} className="text-sm font-medium">{t('build.targetType')}</label>
            <select id={`${id}-t`} value={target} onChange={(e) => setTarget(e.target.value as FieldType)}
              className={`${nativeSelectClass} ${FIELD_W.shortSelect} max-md:h-11`}>
              {targets.map((x) => <option key={x} value={x}>{t(`types.${x}`)}</option>)}
            </select>
          </div>
          {(target === 'number' || target === 'money') && <DecimalsSelect id={`${id}-d`} value={decimals} onChange={setDecimals} />}
          {target === 'percent' && <PercentDecimalsSelect id={`${id}-pd`} value={decimals} onChange={setDecimals} />}
          {target === 'rating' && <RatingMaxSelect id={`${id}-rm`} value={ratingMax} onChange={setRatingMax} />}
          {target === 'money' && (
            <>
              <CurrencyFieldPicker id={`${id}-c`} tableId={ctx.table.id} fields={fields} value={currencyId} onChange={setCurrencyId}
                onCreated={(f) => setExtra((x) => [...x, f])} />
              <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
                <input type="checkbox" className="size-4 accent-primary" checked={showRial} onChange={(e) => setShowRial(e.target.checked)} />
                {t('build.showRial')}
              </label>
            </>
          )}

          <div className="grid gap-2">
            <Button type="button" variant="outline" pending={checking} onClick={check} className="max-md:h-11 max-md:w-full md:w-fit">
              {t('build.check')}
            </Button>
            {current && (
              <div role="status" className="grid gap-2">
                <p className="text-sm">
                  {current.failing_count === 0
                    ? t('build.allConvert', { n: current.convertible })
                    : t('build.checkResult', { n: current.convertible, m: current.failing_count })}
                </p>
                {current.failing.length > 0 && (
                  <>
                    <p className="text-sm font-medium">{t('build.changeFails', { count: current.failing_count })}</p>
                    <ul className="grid max-h-64 gap-2 overflow-auto border-b border-border pb-2">
                      {current.failing.slice(0, 50).map((f) => (
                        <li key={f.row_id} className="flex flex-wrap items-baseline gap-x-2 text-sm">
                          <button type="button" onClick={() => openRow(f.row_id)}
                            className="min-h-9 font-medium text-primary underline-offset-2 hover:underline max-md:min-h-11">
                            {f.name || rowLabel(f.row_id)}
                          </button>
                          <span>{t(`build.failReason.${f.reason}`, { value: cellText(f.value), max: target === 'rating' ? ratingMax : 5 })}</span>
                        </li>
                      ))}
                    </ul>
                  </>
                )}
              </div>
            )}
          </div>

          {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
          {note && <p role="alert" className="text-sm text-destructive">{note}</p>}
          <DialogFooter>
            <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
            <Button type="button" pending={pending} disabled={!current || current.failing_count > 0} onClick={change}>{t('build.doChange')}</Button>
          </DialogFooter>
        </>
      )}
    </div>
  );
}
