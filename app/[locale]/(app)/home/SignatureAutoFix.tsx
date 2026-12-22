'use client';

/**
 * Cleans a saved signature that still has a grey background, without asking
 * (owner, 2026-12-22; it replaced a reminder card people ignored). Shows
 * nothing: loading the signature does the work (`useSavedSignature`).
 *
 * Loading means downloading the image (≤ 300 KB), so once this browser has seen
 * this person's stored signature white it stops: every save is white now.
 */

import { useEffect } from 'react';
import { loadSavedSignature } from '@/lib/signature/useSavedSignature';
import { useViewAs } from '../_components/ViewAsContext';

// Holds the person's id: a shared browser checks again for the next person.
// v2: the first check missed lightly tinted paper.
const CLEAN_KEY = 'bj.greySignature.clean.v2';

export function SignatureAutoFix({ userId }: { userId: string }) {
  // View as: never download the person's signature into the admin's browser.
  const viewing = useViewAs() !== null;

  useEffect(() => {
    if (viewing) return;
    try {
      if (window.localStorage.getItem(CLEAN_KEY) === userId) return;
    } catch {
      /* no storage: check every time */
    }
    loadSavedSignature().then(({ clean }) => {
      if (!clean) return;
      try {
        window.localStorage.setItem(CLEAN_KEY, userId);
      } catch {
        /* ignore */
      }
    });
  }, [viewing, userId]);

  return null;
}
