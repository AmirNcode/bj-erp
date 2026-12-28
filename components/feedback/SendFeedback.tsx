'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { FEEDBACK_ICON } from '@/app/[locale]/(app)/_components/nav-icons';
import { useViewAs } from '@/app/[locale]/(app)/_components/ViewAsContext';
import { cn } from '@/lib/utils';
import { FeedbackDialog } from './FeedbackDialog';

/**
 * "Send feedback" (FR-106): a side-panel item on desktop, an icon in the phone top bar.
 * Hidden during View as, where nothing can be saved.
 */
export function SendFeedback({ variant, className }: { variant: 'side' | 'bar'; className?: string }) {
  const t = useTranslations('feedback');
  const viewAs = useViewAs();
  const [open, setOpen] = useState(false);
  if (viewAs) return null;

  return (
    <>
      {variant === 'side' ? (
        <button
          type="button"
          title={t('open')}
          data-testid="feedback-open"
          onClick={() => setOpen(true)}
          className={cn('nav-link w-full cursor-pointer', className)}
        >
          <span aria-hidden="true" className="shrink-0">
            {FEEDBACK_ICON}
          </span>
          <span className="nav-label">{t('open')}</span>
        </button>
      ) : (
        <button
          type="button"
          aria-label={t('open')}
          title={t('open')}
          data-testid="feedback-open-bar"
          onClick={() => setOpen(true)}
          className={cn(
            'inline-flex size-10 shrink-0 items-center justify-center rounded-md hover:bg-white/10 active:bg-white/15 focus-visible:outline focus-visible:outline-2 focus-visible:outline-white',
            className
          )}
        >
          {FEEDBACK_ICON}
        </button>
      )}
      {/* Mounted only while open, so closing always starts the next report from empty. */}
      {open && <FeedbackDialog onClose={() => setOpen(false)} />}
    </>
  );
}
