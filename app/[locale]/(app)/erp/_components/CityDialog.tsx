'use client';

import { useId, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { saveCity } from '@/lib/actions/erp';
import type { City } from '@/lib/erp/types';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { ModalContent } from './ErpModal';

type Props = {
  open: boolean; onOpenChange: (open: boolean) => void;
  /** null = a new city of `province`. */
  city: City | null; province: string; onSaved: (city: City) => void;
};

/** Add a city or rename one (Farsi name required, English optional). */
export function CityDialog({ open, onOpenChange, city, province, onSaved }: Props) {
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent>
        <CityFormBody key={city?.id ?? 'new'} city={city} province={province} onSaved={onSaved} onClose={() => onOpenChange(false)} />
      </ModalContent>
    </Dialog>
  );
}

function CityFormBody({ city, province, onSaved, onClose }: {
  city: City | null; province: string; onSaved: (city: City) => void; onClose: () => void;
}) {
  const t = useTranslations('erp');
  const id = useId();
  const [fa, setFa] = useState(city?.name_fa ?? '');
  const [en, setEn] = useState(city?.name_en ?? '');
  const [error, setError] = useState<string | null>(null);
  const [alert, setAlert] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const title = city ? t('settings.editCity') : t('settings.addCity');

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    setAlert(null);
    if (!fa.trim()) return setError(t('errors.name_required'));
    setError(null);
    setPending(true);
    const r = await saveCity(city
      ? { id: city.id, name_fa: fa.trim(), name_en: en.trim() || null, active: city.active }
      : { province_code: province, name_fa: fa.trim(), name_en: en.trim() || null });
    setPending(false);
    if (r.ok) {
      onSaved(r.data);
      return onClose();
    }
    if (r.code === 'invalid' && (r.reason === 'city_exists' || r.reason === 'name_required' || r.reason === 'too_long')) {
      return setError(t(`errors.${r.reason}`));
    }
    setAlert(t(r.code === 'forbidden' || r.code === 'not_found' || r.code === 'read_only' ? `errors.${r.code}` : 'errors.unknown'));
  }

  return (
    <form onSubmit={submit} noValidate className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{title}</DialogTitle>
        <DialogDescription className="sr-only">{title}</DialogDescription>
      </DialogHeader>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-fa`} className="text-sm font-medium">{t('settings.colNameFa')}</label>
        <Input id={`${id}-fa`} value={fa} onChange={(e) => setFa(e.target.value)} autoFocus autoComplete="off"
          className={FIELD_W.name} aria-invalid={error ? true : undefined} aria-describedby={error ? `${id}-err` : undefined} />
        {error && <p id={`${id}-err`} className="text-sm text-destructive">{error}</p>}
      </div>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-en`} className="text-sm font-medium">{t('settings.colNameEn')}</label>
        <Input id={`${id}-en`} value={en} onChange={(e) => setEn(e.target.value)} dir="ltr" autoComplete="off" className={FIELD_W.name} />
      </div>
      {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="submit" pending={pending}>{t('common.save')}</Button>
      </DialogFooter>
    </form>
  );
}
