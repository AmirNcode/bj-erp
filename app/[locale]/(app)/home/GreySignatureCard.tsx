'use client';

/**
 * Home nudge: the saved signature still has a grey background. Comes back
 * three days after it is dismissed, until the signature is fixed (a shorter
 * snooze than the FR-52/53 profile reminder, owner 2026-12-14).
 *
 * Checking means downloading the saved image (≤ 300 KB), so once this browser
 * has seen this person's clean one it stops asking: every save since 2026-12-14 is white, so a clean
 * signature never turns grey again.
 */

import { useEffect, useState, useSyncExternalStore } from 'react';
import { useTranslations } from 'next-intl';
import { X } from 'lucide-react';
import { GreySignatureNotice } from '@/components/GreySignatureNotice';
import { useSavedSignature } from '@/lib/signature/useSavedSignature';
import { signatureIsGrey, useGreySignature } from '@/lib/signature/useGreySignature';
import { useViewAs } from '../_components/ViewAsContext';

const KEY = 'bj.greySignature.dismissedAt';
// Holds the id of the person whose signature was seen clean: a shared browser
// checks again for the next person (one key, so no list of ids builds up).
const CLEAN_KEY = 'bj.greySignature.clean';
const SNOOZE_MS = 3 * 24 * 60 * 60 * 1000;

function snoozed(userId: string): boolean {
  try {
    if (window.localStorage.getItem(CLEAN_KEY) === userId) return true;
    const at = Number(window.localStorage.getItem(KEY) ?? 0);
    return !!at && Date.now() - at < SNOOZE_MS;
  } catch {
    return false;
  }
}

const noSubscribe = () => () => {};

export function GreySignatureCard({ userId }: { userId: string }) {
  const t = useTranslations('home.profileReminder');
  const wasSnoozed = useSyncExternalStore(noSubscribe, () => snoozed(userId), () => true);
  const [dismissed, setDismissed] = useState(false);
  // View as: never download the person's signature into the admin's browser.
  const viewing = useViewAs() !== null;
  const saved = useSavedSignature(!viewing && !wasSnoozed && !dismissed);
  const grey = useGreySignature(saved);

  useEffect(() => {
    if (!saved) return;
    signatureIsGrey(saved).then((isGrey) => {
      // null = could not decode: unknown, so keep checking.
      if (isGrey !== false) return;
      try {
        window.localStorage.setItem(CLEAN_KEY, userId);
      } catch {
        /* ignore */
      }
    });
  }, [saved, userId]);

  if (viewing || wasSnoozed || dismissed || !grey) return null;

  const dismiss = () => {
    try {
      window.localStorage.setItem(KEY, String(Date.now()));
    } catch {
      /* ignore */
    }
    setDismissed(true);
  };

  return (
    <div className="mb-5 flex items-start gap-2" data-testid="grey-signature-card">
      <GreySignatureNotice className="flex-1" />
      <button
        type="button"
        onClick={dismiss}
        aria-label={t('dismiss')}
        className="rounded-md p-1 text-muted-foreground hover:bg-muted hover:text-foreground"
      >
        <X aria-hidden="true" className="size-4" />
      </button>
    </div>
  );
}
