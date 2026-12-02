'use client';

import { useId, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import type { ErpError, ErpResult } from '@/lib/erp/types';
import { ModalContent } from './ErpModal';

export type NameValue = { name_fa: string; name_en: string | null };

type Props = {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  title: string;
  submitLabel: string;
  initial?: NameValue;
  example: string;
  onSubmit: (v: NameValue) => Promise<ErpResult<unknown>>;
};

/** One dialog for creating or renaming a module or a table. */
export function NameDialog({ open, onOpenChange, ...rest }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent>
        <NameForm onClose={() => onOpenChange(false)} {...rest} />
      </ModalContent>
    </Dialog>
  );
}

function NameForm({ title, submitLabel, initial, example, onSubmit, onClose }: Omit<Props, 'open' | 'onOpenChange'> & { onClose: () => void }) {
  const t = useTranslations('erp');
  const id = useId();
  const [fa, setFa] = useState(initial?.name_fa ?? '');
  const [en, setEn] = useState(initial?.name_en ?? '');
  const faRef = useRef<HTMLInputElement>(null);
  const [pending, setPending] = useState(false);
  const [faError, setFaError] = useState<string | null>(null);
  const [alert, setAlert] = useState<string | null>(null);

  const message = (e: ErpError) => {
    if (e.reason && e.reason !== 'cell' && e.reason !== 'schema') {
      return t(`errors.${e.reason}`, { names: (e.names ?? []).join('، '), count: e.count ?? 0 });
    }
    if (e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only') return t(`errors.${e.code}`);
    return t('errors.unknown');
  };

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    const name_fa = fa.trim();
    setAlert(null);
    const bad = !name_fa ? t('errors.name_required') : name_fa.length > 80 || en.trim().length > 80 ? t('errors.too_long') : null;
    if (bad) {
      setFaError(bad);
      faRef.current?.focus();
      return;
    }
    setFaError(null);
    setPending(true);
    const r = await onSubmit({ name_fa, name_en: en.trim() || null });
    setPending(false);
    if (r.ok) return onClose();
    if (r.reason && r.reason !== 'cell' && r.reason !== 'schema') {
      setFaError(message(r));
      faRef.current?.focus();
    }
    else setAlert(message(r));
  }

  return (
    <form onSubmit={submit} noValidate className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{title}</DialogTitle>
        <DialogDescription className="sr-only">{title}</DialogDescription>
      </DialogHeader>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-fa`} className="text-sm font-medium">{t('common.nameFa')}</label>
        <Input
          id={`${id}-fa`}
          ref={faRef}
          value={fa}
          onChange={(e) => setFa(e.target.value)}
          placeholder={example}
          autoFocus
          aria-invalid={faError ? true : undefined}
          aria-describedby={faError ? `${id}-fa-err` : undefined}
        />
        {faError && <p id={`${id}-fa-err`} className="text-sm text-destructive">{faError}</p>}
      </div>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-en`} className="text-sm font-medium">{t('common.nameEn')}</label>
        <Input id={`${id}-en`} dir="ltr" value={en} onChange={(e) => setEn(e.target.value)} aria-describedby={`${id}-en-hint`} />
        <p id={`${id}-en-hint`} className="text-sm text-muted-foreground">{t('common.nameEnHint')}</p>
      </div>
      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="submit" pending={pending}>{submitLabel}</Button>
      </DialogFooter>
    </form>
  );
}
