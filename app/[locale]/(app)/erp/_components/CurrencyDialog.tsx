'use client';

import { useId, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { retireCurrency, saveCurrency } from '@/lib/actions/erp';
import { rateText, showRate, toCurrencyInput, validateCurrencyForm, type CurrencyForm } from '@/lib/erp/currencyForm';
import { fieldName } from '@/lib/erp/format';
import { normaliseDigits } from '@/lib/erp/query';
import type { ErpCurrency, ErpError, ErpReason } from '@/lib/erp/types';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { ModalContent } from './ErpModal';

type Props = { open: boolean; onOpenChange: (open: boolean) => void; currency: ErpCurrency | null };

/** Add or edit one currency entry. `currency` null = add. */
export function CurrencyDialog({ open, onOpenChange, currency }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent>
        <CurrencyFormBody key={currency?.id ?? 'new'} currency={currency} onClose={() => onOpenChange(false)} />
      </ModalContent>
    </Dialog>
  );
}

function CurrencyFormBody({ currency, onClose }: { currency: ErpCurrency | null; onClose: () => void }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const router = useRouter();
  const id = useId();
  const [form, setForm] = useState<CurrencyForm>({
    iso_code: currency?.iso_code ?? '',
    name_fa: currency?.name_fa ?? '',
    name_en: currency?.name_en ?? '',
    symbol: currency?.symbol ?? '',
    decimals: String(currency?.decimals ?? 0),
    general_rate: rateText(currency?.general_rate ?? null),
  });
  const [errors, setErrors] = useState<Partial<Record<keyof CurrencyForm, string>>>({});
  const [alert, setAlert] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [retiring, setRetiring] = useState(false);
  const [confirm, setConfirm] = useState(false);
  const refs = useRef<Partial<Record<keyof CurrencyForm, HTMLInputElement | null>>>({});
  const set = (k: keyof CurrencyForm) => (e: React.ChangeEvent<HTMLInputElement>) => setForm((f) => ({ ...f, [k]: e.target.value }));

  const locked = !!currency?.used;
  const reasonText = (k: keyof CurrencyForm, r: ErpReason) =>
    r === 'bad_value' ? t(k === 'iso_code' ? 'settings.errIso' : k === 'decimals' ? 'settings.errDecimals' : k === 'general_rate' ? 'settings.errRate' : 'errors.bad_value') : t(`errors.${r}`);
  const generic = (e: ErpError) =>
    t(e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only' ? `errors.${e.code}` : 'errors.unknown');

  const order: (keyof CurrencyForm)[] = ['name_fa', 'name_en', 'iso_code', 'symbol', 'decimals', 'general_rate'];
  function focusFirst(errs: Partial<Record<keyof CurrencyForm, string>>) {
    const k = order.find((x) => errs[x]);
    if (k) refs.current[k]?.focus();
  }

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    setAlert(null);
    const v = validateCurrencyForm(form);
    if (Object.keys(v).length > 0) {
      const errs = Object.fromEntries(Object.entries(v).map(([k, r]) => [k, reasonText(k as keyof CurrencyForm, r)]));
      setErrors(errs);
      focusFirst(errs);
      return;
    }
    setErrors({});
    setPending(true);
    const r = await saveCurrency(toCurrencyInput(form, currency?.id));
    setPending(false);
    if (r.ok) {
      router.refresh();
      return onClose();
    }
    if (r.code === 'invalid' && r.reason && r.reason !== 'cell' && r.reason !== 'schema') {
      const k: keyof CurrencyForm = r.reason === 'iso_locked' ? 'iso_code'
        : r.reason === 'name_taken' || r.reason === 'name_required' || r.reason === 'too_long' ? 'name_fa' : 'general_rate';
      const errs = { [k]: t(`errors.${r.reason}`, { names: (r.names ?? []).join('، '), count: r.count ?? 0 }) };
      setErrors(errs);
      focusFirst(errs);
    } else setAlert(generic(r));
  }

  async function retire() {
    if (!currency) return;
    setRetiring(true);
    const r = await retireCurrency(currency.id, !currency.active);
    setRetiring(false);
    if (r.ok) {
      router.refresh();
      return onClose();
    }
    setConfirm(false);
    setAlert(r.code === 'invalid' && r.reason && r.reason !== 'cell' && r.reason !== 'schema' ? t(`errors.${r.reason}`, { names: '', count: 0 }) : generic(r));
  }

  const field = (k: keyof CurrencyForm, label: string, opts: { hint?: string; dir?: 'ltr'; width: string; readOnly?: boolean; example?: string; inputMode?: 'numeric' | 'decimal'; extra?: React.ReactNode; autoFocus?: boolean }) => {
    const hint = errors[k] ? null : opts.hint;
    const describedBy = [errors[k] ? `${id}-${k}-err` : null, hint ? `${id}-${k}-hint` : null, opts.extra ? `${id}-${k}-extra` : null].filter(Boolean).join(' ') || undefined;
    return (
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-${k}`} className="text-sm font-medium">{label}</label>
        <Input
          id={`${id}-${k}`}
          ref={(el) => { refs.current[k] = el; }}
          value={form[k]}
          onChange={set(k)}
          dir={opts.dir}
          readOnly={opts.readOnly}
          inputMode={opts.inputMode}
          placeholder={opts.example}
          autoFocus={opts.autoFocus}
          autoComplete="off"
          className={opts.readOnly ? `${opts.width} bg-muted text-muted-foreground` : opts.width}
          aria-invalid={errors[k] ? true : undefined}
          aria-describedby={describedBy}
        />
        {errors[k] && <p id={`${id}-${k}-err`} className="text-sm text-destructive">{errors[k]}</p>}
        {hint && <p id={`${id}-${k}-hint`} className="text-sm text-muted-foreground">{hint}</p>}
        {opts.extra && <p id={`${id}-${k}-extra`} className="text-sm text-muted-foreground">{opts.extra}</p>}
      </div>
    );
  };

  const title = currency ? t('settings.editCurrency') : t('settings.addCurrency');
  const savedRate = rateText(currency?.general_rate ?? null);
  const rateChanged = !!currency && savedRate !== '' && normaliseDigits(form.general_rate).trim() !== savedRate;

  if (confirm && currency) {
    const name = fieldName(currency, locale);
    return (
      <div className="grid gap-4">
        <DialogHeader>
          <DialogTitle>{t('settings.retireCurrencyTitle', { name })}</DialogTitle>
          <DialogDescription>{t('settings.retireCurrencyBody')}</DialogDescription>
        </DialogHeader>
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => setConfirm(false)}>{t('common.cancel')}</Button>
          <Button type="button" variant="destructive" pending={retiring} onClick={retire}>{t('settings.retireCurrency')}</Button>
        </DialogFooter>
      </div>
    );
  }

  return (
    <form onSubmit={submit} noValidate className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{title}</DialogTitle>
        <DialogDescription className="sr-only">{title}</DialogDescription>
      </DialogHeader>
      {field('name_fa', t('settings.colNameFa'), { width: FIELD_W.name, example: t('settings.nameExample'), autoFocus: true })}
      {field('name_en', t('settings.colNameEn'), { width: FIELD_W.name, dir: 'ltr' })}
      {field('iso_code', t('settings.colIso'), {
        width: FIELD_W.time, dir: 'ltr', example: t('settings.isoExample'), readOnly: locked,
        hint: locked ? t('settings.isoLocked') : t('settings.isoHint'),
      })}
      {field('symbol', t('settings.colSymbol'), { width: FIELD_W.time, dir: 'ltr', example: t('settings.symbolExample') })}
      {field('decimals', t('settings.colDecimals'), { width: FIELD_W.number, dir: 'ltr', inputMode: 'numeric' })}
      {field('general_rate', t('settings.colRate'), {
        width: FIELD_W.shortSelect, dir: 'ltr', inputMode: 'decimal', hint: t('settings.rateHint'),
        extra: rateChanged ? t('settings.oldRate', { rate: showRate(savedRate, locale) }) : undefined,
      })}
      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      <DialogFooter>
        {currency && (
          currency.active ? (
            <Button type="button" variant="outline" className="text-destructive sm:me-auto" onClick={() => { setAlert(null); setConfirm(true); }}>
              {t('settings.retireCurrency')}
            </Button>
          ) : (
            <Button type="button" variant="outline" className="sm:me-auto" pending={retiring} onClick={retire}>
              {t('settings.restoreCurrency')}
            </Button>
          )
        )}
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="submit" pending={pending}>{t('common.save')}</Button>
      </DialogFooter>
    </form>
  );
}
