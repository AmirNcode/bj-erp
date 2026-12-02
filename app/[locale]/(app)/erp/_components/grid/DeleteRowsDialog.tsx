'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import type { ErpError, ErpResult } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';

/** Confirms deleting rows. `onConfirm` returns the action result; the dialog closes itself on success. */
export function DeleteRowsDialog({ open, onOpenChange, count, onConfirm }: {
  open: boolean; onOpenChange: (open: boolean) => void; count: number; onConfirm: () => Promise<ErpResult<unknown>>;
}) {
  const t = useTranslations('erp');
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);

  const message = (e: ErpError) =>
    e.reason && e.reason !== 'cell' && e.reason !== 'schema' ? t(`errors.${e.reason}`)
      : e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only' ? t(`errors.${e.code}`)
        : t('errors.unknown');

  async function confirm() {
    setPending(true);
    setAlert(null);
    const r = await onConfirm();
    setPending(false);
    if (r.ok) onOpenChange(false);
    else setAlert(message(r));
  }

  return (
    <Dialog open={open} onOpenChange={(o) => { if (!pending) { setAlert(null); onOpenChange(o); } }}>
      <ModalContent>
        <DialogHeader>
          <DialogTitle>{t('edit.deleteRowsTitle', { n: count })}</DialogTitle>
          <DialogDescription>{t('edit.deleteRowsBody')}</DialogDescription>
        </DialogHeader>
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => onOpenChange(false)} disabled={pending}>
            {t('common.cancel')}
          </Button>
          <Button type="button" variant="destructive" pending={pending} onClick={confirm}>
            {t('edit.deleteRows')}
          </Button>
        </DialogFooter>
      </ModalContent>
    </Dialog>
  );
}
