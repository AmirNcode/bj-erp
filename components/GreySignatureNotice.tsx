'use client';

/**
 * Warning shown wherever a saved signature with a grey background is used
 * (owner, 2026-12-14): Home, and beside every signature box that it fills.
 * The fix itself lives on Profile › Saved signature.
 */

import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';

export function GreySignatureNotice({ className = '' }: { className?: string }) {
  const t = useTranslations('profile.signature');
  const locale = useLocale();
  return (
    <div
      role="status"
      className={`rounded-lg border border-warning/30 bg-warning-foreground p-3 text-sm text-warning ${className}`}
      data-testid="grey-signature-notice"
    >
      <p>{t('greyWarning')}</p>
      <Link href={`/${locale}/profile`} className="mt-1 inline-block font-medium underline">
        {t('greyFixLink')}
      </Link>
    </div>
  );
}
