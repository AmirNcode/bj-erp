'use client';

import { useEffect, useId, useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { fxStatus, retireCurrency, saveCurrency } from '@/lib/actions/erp';
import { parsePercent, percentPreview, rateText, showRate, toCurrencyInput, validateCurrencyForm, type CurrencyForm } from '@/lib/erp/currencyForm';
import { fieldName } from '@/lib/erp/format';
import { normaliseDigits } from '@/lib/erp/query';
import type { ErpCurrency, ErpError, ErpReason, FxStatus, RateSource } from '@/lib/erp/types';
import { nativeSelectClass } from '@/lib/native-select';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { useErpBoot } from './ErpBootContext';
import { ModalContent } from './ErpModal';
import { ChoiceButtons } from './ui/ChoiceButtons';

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
    rate_source: currency?.rate_source ?? 'manual',
    rate_base_id: currency?.rate_base_id ?? '',
    rate_percent: rateText(currency?.rate_percent ?? null),
  });
  const [errors, setErrors] = useState<Partial<Record<keyof CurrencyForm, string>>>({});
  const [alert, setAlert] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const [retiring, setRetiring] = useState(false);
  const [confirm, setConfirm] = useState(false);
  const refs = useRef<Partial<Record<keyof CurrencyForm, HTMLInputElement | HTMLSelectElement | null>>>({});
  const set = (k: keyof CurrencyForm) => (e: React.ChangeEvent<HTMLInputElement>) => setForm((f) => ({ ...f, [k]: e.target.value }));

  const { currencies } = useErpBoot();
  const isUsd = form.iso_code.trim() === 'USD';
  const [market, setMarket] = useState<FxStatus | null>(null);
  useEffect(() => {
    if (!isUsd) return;
    let alive = true;
    // Without the reading the dialog still works, so a failed call shows nothing.
    fxStatus().then((r) => { if (alive && r.ok) setMarket(r.data); }, () => {});
    return () => { alive = false; };
  }, [isUsd]);
  // The saved base stays listed even when it no longer qualifies, so the picker shows what is stored.
  const bases = currencies.filter((c) => c.id !== currency?.id
    && ((c.active && c.rate_source !== 'percent') || c.id === currency?.rate_base_id));
  const base = bases.find((c) => c.id === form.rate_base_id);
  const preview = base ? percentPreview(base.general_rate, form.rate_percent) : null;

  const locked = !!currency?.used;
  const BAD: Partial<Record<keyof CurrencyForm, string>> = {
    iso_code: 'settings.errIso', decimals: 'settings.errDecimals', general_rate: 'settings.errRate', rate_percent: 'settings.errPercent',
  };
  const reasonText = (k: keyof CurrencyForm, r: ErpReason) =>
    k === 'rate_base_id' ? t('settings.errBase') : t(r === 'bad_value' ? BAD[k] ?? 'errors.bad_value' : `errors.${r}`);
  const refusal = (e: ErpError & { reason: Exclude<ErpError['reason'], 'cell' | 'schema' | undefined> }) =>
    t(`errors.${e.reason}`, { names: (e.names ?? []).join('، '), count: e.count ?? 0 });
  const generic = (e: ErpError) =>
    t(e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only' ? `errors.${e.code}` : 'errors.unknown');

  const order: (keyof CurrencyForm)[] = ['name_fa', 'name_en', 'iso_code', 'symbol', 'decimals', 'general_rate', 'rate_base_id', 'rate_percent'];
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
    if (r.code !== 'invalid' || !r.reason || r.reason === 'cell' || r.reason === 'schema') return setAlert(generic(r));
    const message = refusal({ ...r, reason: r.reason });
    // A rate refusal can come with any source, so it sits above the buttons, where it always shows.
    const k: keyof CurrencyForm | null = r.reason === 'iso_locked' ? 'iso_code'
      : r.reason === 'name_taken' || r.reason === 'name_required' || r.reason === 'too_long' ? 'name_fa'
      : r.reason === 'bad_value' && form.rate_source === 'manual' ? 'general_rate'
      : r.reason === 'bad_value' && form.rate_source === 'percent' ? 'rate_percent' : null;
    if (!k) return setAlert(message);
    setErrors({ [k]: message });
    focusFirst({ [k]: message });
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
    setAlert(r.code === 'invalid' && r.reason && r.reason !== 'cell' && r.reason !== 'schema' ? refusal({ ...r, reason: r.reason }) : generic(r));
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
      <div className="grid gap-1.5">
        <p className="text-sm font-medium">{t('settings.rateSource')}</p>
        <ChoiceButtons<RateSource>
          label={t('settings.rateSource')}
          columns={1}
          value={form.rate_source}
          onChange={(rate_source) => { setErrors({}); setAlert(null); setForm((f) => ({ ...f, rate_source })); }}
          options={[
            { value: 'manual', label: t('settings.sourceManual') },
            // Kept while selected: the database says why a market row cannot leave USD.
            ...(isUsd || form.rate_source === 'market' ? [{
              value: 'market' as const, label: t('settings.sourceMarket'),
              help: [t('settings.sourceMarketHint'), market && (market.rial
                ? t('settings.marketNow', { rate: showRate(market.rial, locale) }) : t('settings.marketNone'))].filter(Boolean).join(' '),
            }] : []),
            { value: 'percent', label: t('settings.sourcePercent') },
          ]}
        />
      </div>
      {form.rate_source === 'manual' && field('general_rate', t('settings.colRate'), {
        width: FIELD_W.shortSelect, dir: 'ltr', inputMode: 'decimal', hint: t('settings.rateHint'),
        extra: rateChanged ? t('settings.oldRate', { rate: showRate(savedRate, locale) }) : undefined,
      })}
      {form.rate_source === 'percent' && (
        <>
          <div className="grid gap-1.5">
            <label htmlFor={`${id}-rate_base_id`} className="text-sm font-medium">{t('settings.baseCurrency')}</label>
            <select
              id={`${id}-rate_base_id`}
              ref={(el) => { refs.current.rate_base_id = el; }}
              value={form.rate_base_id}
              onChange={(e) => setForm((f) => ({ ...f, rate_base_id: e.target.value }))}
              className={`${nativeSelectClass} max-md:h-11 ${FIELD_W.name}`}
              aria-invalid={errors.rate_base_id ? true : undefined}
              aria-describedby={errors.rate_base_id ? `${id}-rate_base_id-err` : undefined}
            >
              <option value="">{t('settings.pickBase')}</option>
              {bases.map((c) => <option key={c.id} value={c.id}>{fieldName(c, locale)}</option>)}
            </select>
            {errors.rate_base_id && <p id={`${id}-rate_base_id-err`} className="text-sm text-destructive">{errors.rate_base_id}</p>}
            {bases.length === 0 && <p className="text-sm text-muted-foreground">{t('settings.noBase')}</p>}
          </div>
          {field('rate_percent', t('settings.percentLabel'), {
            width: FIELD_W.number, dir: 'ltr', hint: t('settings.percentHint'),
            extra: preview ? t('settings.percentResult', { rate: showRate(preview, locale) })
              : base && !base.general_rate && parsePercent(form.rate_percent) !== null ? t('settings.percentNoRate') : undefined,
          })}
        </>
      )}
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
