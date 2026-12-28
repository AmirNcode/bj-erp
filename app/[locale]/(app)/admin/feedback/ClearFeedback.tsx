'use client';

import { useTranslations } from 'next-intl';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
  AlertDialogTrigger,
} from '@/components/ui/alert-dialog';
import { Button } from '@/components/ui/button';

/** "Clear unsaved (n)" behind a confirmation. */
export function ClearFeedback({ count, pending, onConfirm }: { count: number; pending: boolean; onConfirm: () => void }) {
  const t = useTranslations('admin.feedback');
  return (
    <AlertDialog>
      <AlertDialogTrigger asChild>
        <Button variant="outline" size="sm" disabled={pending || count === 0} data-testid="feedback-clear">
          {t('clear', { count })}
        </Button>
      </AlertDialogTrigger>
      <AlertDialogContent size="sm" lang="en">
        {/* Portaled out of the panel's LTR wrapper; see SignedInList. */}
        <div dir="ltr" className="contents">
          <AlertDialogHeader>
            <AlertDialogTitle>{t('clearTitle')}</AlertDialogTitle>
            <AlertDialogDescription>{t('clearQuestion', { count })}</AlertDialogDescription>
          </AlertDialogHeader>
          <AlertDialogFooter>
            <AlertDialogCancel>{t('cancel')}</AlertDialogCancel>
            <AlertDialogAction variant="destructive" onClick={onConfirm} data-testid="feedback-clear-confirm">
              {t('clearConfirm')}
            </AlertDialogAction>
          </AlertDialogFooter>
        </div>
      </AlertDialogContent>
    </AlertDialog>
  );
}
