'use client';

/**
 * FR-103: HR cancels an approved leave of someone else on any date (the employee came to work).
 * One dialog: what goes back (the paid part; unpaid time is just removed), a reason and the
 * canceller's signature. `app_hr_cancel_request` re-checks everything and writes the correction.
 */

import { useState, useTransition } from 'react';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import {
  AlertDialog, AlertDialogCancel, AlertDialogContent, AlertDialogDescription, AlertDialogFooter,
  AlertDialogHeader, AlertDialogTitle, AlertDialogTrigger,
} from '@/components/ui/alert-dialog';
import { hrCancelRequest } from '@/lib/actions/leave/edit';
import { formatDuration } from '@/lib/leave/duration';
import { durationLabelsFrom } from '@/lib/leave/durationLabels';
import { signatureLabelsFrom } from '@/lib/leave/signatureLabels';
import { cn } from '@/lib/utils';
import { RequestSignatureFields } from '../../request/_components/RequestSignature';

export function HrCancelRequestDialog({ requestId, requestedMinutes, unpaidMinutes, hoursPerDay, locale, buttonClassName }: {
  requestId: string;
  requestedMinutes: number;
  unpaidMinutes: number;
  hoursPerDay: number;
  locale: string;
  buttonClassName?: string;
}) {
  const t = useTranslations('requestHrCancel');
  const tLeave = useTranslations('leave');
  const tc = useTranslations('common');
  const tSignature = useTranslations('signature');
  const router = useRouter();
  const signatureLabels = signatureLabelsFrom(tSignature, 'approverTitle');
  const labels = durationLabelsFrom(tLeave);
  const amount = (m: number) => formatDuration(m, hoursPerDay, locale, labels);

  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState('');
  const [signatureData, setSignatureData] = useState('');
  const [signatureAuthorized, setSignatureAuthorized] = useState(false);
  const [error, setError] = useState('');
  const [pending, startTransition] = useTransition();

  const reset = () => { setReason(''); setSignatureData(''); setSignatureAuthorized(false); setError(''); };
  const ready = reason.trim() !== '' && !!signatureData && signatureAuthorized;

  const submit = () => {
    setError('');
    if (!reason.trim()) { setError(t('reasonRequired')); return; }
    if (!signatureData) { setError(signatureLabels.validationSignature); return; }
    if (!signatureAuthorized) { setError(signatureLabels.validationAuthorization); return; }
    startTransition(async () => {
      const res = await hrCancelRequest({ requestId, reason: reason.trim(), signatureData, signatureAuthorized });
      if (!res.ok) { setError(res.error); return; }
      setOpen(false);
      toast.success(t('done'));
      router.refresh();
    });
  };

  return (
    <AlertDialog open={open} onOpenChange={(next) => { setOpen(next); if (next) reset(); }}>
      <AlertDialogTrigger asChild>
        <Button size="sm" variant="outline" data-testid={`hr-cancel-${requestId}`}
          className={cn('text-destructive hover:text-destructive', buttonClassName)}>
          {t('open')}
        </Button>
      </AlertDialogTrigger>
      <AlertDialogContent size="default" className="max-h-[90vh] overflow-y-auto">
        <AlertDialogHeader>
          <AlertDialogTitle>{t('title')}</AlertDialogTitle>
          <AlertDialogDescription>{t('body')}</AlertDialogDescription>
        </AlertDialogHeader>
        <div className="space-y-1 text-sm">
          <p>{t('paidBack', { amount: amount(Math.max(0, requestedMinutes - unpaidMinutes)) })}</p>
          {unpaidMinutes > 0 && <p>{t('unpaidDropped', { amount: amount(unpaidMinutes) })}</p>}
        </div>
        <div className="space-y-1.5">
          <Label htmlFor={`hr-cancel-reason-${requestId}`}>{t('reason')}</Label>
          <Textarea id={`hr-cancel-reason-${requestId}`} maxLength={1000} value={reason}
            onChange={(e) => setReason(e.target.value)} data-testid="hr-cancel-reason" />
        </div>
        <RequestSignatureFields
          idPrefix={`hr-cancel-${requestId}`}
          value={signatureData}
          onChange={setSignatureData}
          authorized={signatureAuthorized}
          onAuthorizedChange={setSignatureAuthorized}
          labels={signatureLabels}
        />
        {error && <p role="alert" className="text-sm text-destructive" data-testid="hr-cancel-error">{error}</p>}
        <AlertDialogFooter>
          <AlertDialogCancel>{tc('dismiss')}</AlertDialogCancel>
          <Button variant="destructive" pending={pending} disabled={pending || !ready} onClick={submit} data-testid="hr-cancel-submit">
            {t('submit')}
          </Button>
        </AlertDialogFooter>
      </AlertDialogContent>
    </AlertDialog>
  );
}
