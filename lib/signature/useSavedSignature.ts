'use client';

/**
 * The caller's saved signature (FR-52) for pre-filling signature boxes.
 *
 * Fetched lazily, the first time a signature box renders, and kept for the life
 * of the page (module-level), so a page with several approve dialogs asks the
 * server once. Profile clears it after a save or delete, the login page for the
 * next person (signing out and in does not reload the page).
 *
 * A signature saved grey (before 2026-12-14) is cleaned here and stored back
 * without asking (owner, 2026-12-22: people ignored the reminder), so every
 * box gets the white one. Home and Profile do the same.
 */

import { useEffect, useState } from 'react';
import { getMySavedSignature, saveWhitenedSignature, type SavedSignature } from '@/lib/actions/signature';
import { loadDataUrl, whitenSavedImage } from './process';
import { signatureIsGrey } from './useGreySignature';
import { useViewAs } from '@/app/[locale]/(app)/_components/ViewAsContext';

/** `clean`: the stored signature itself was seen white, so there is nothing left to fix. */
type Loaded = { data: string | null; clean: boolean };

let pending: Promise<Loaded> | null = null;

/**
 * Backgrounds are made white on save since PR #55 (merged at this moment), so only an upload last
 * saved before it can be grey. Nothing newer is ever rewritten: strokes thicker than the cleaner's
 * window look like dark paper to it and would be erased, with no preview and no copy kept.
 */
const WHITE_ON_SAVE_SINCE = Date.parse('2026-12-15T00:25:00Z');
const mayBeGrey = (s: SavedSignature) => s.source === 'upload' && Date.parse(s.updatedAt) < WHITE_ON_SAVE_SINCE;

/** The signature to show: cleaned if it was saved grey, and stored back when `store` (never under View as). */
export async function whitenedSignature(signature: SavedSignature, store: boolean): Promise<Loaded> {
  const original = signature.signatureData;
  if (!mayBeGrey(signature)) return { data: original, clean: true };
  try {
    const grey = await signatureIsGrey(original);
    if (!grey) return { data: original, clean: grey === false };
    const white = whitenSavedImage(await loadDataUrl(original));
    if (!white) return { data: original, clean: false };
    // Not awaited: the box fills now. If the save fails, the next load repeats it.
    if (store) saveWhitenedSignature({ signatureData: white, updatedAt: signature.updatedAt }).catch(() => {});
    return { data: white, clean: false };
  } catch {
    return { data: original, clean: false };
  }
}

/**
 * Only an answer is kept. A failed call (an error result, or a thrown one such
 * as "Failed to find Server Action" from a tab older than the running build)
 * resolves null this time and leaves the cache empty, so the next signature box
 * asks again instead of staying blank for the life of the page.
 */
export function loadSavedSignature(store = true): Promise<Loaded> {
  if (pending) return pending;
  const request: Promise<Loaded> = getMySavedSignature()
    .then((res) => {
      if (!res.ok) throw new Error(res.error);
      return res.signature ? whitenedSignature(res.signature, store) : { data: null, clean: false };
    })
    .catch(() => {
      if (pending === request) pending = null;
      return { data: null, clean: false };
    });
  pending = request;
  return request;
}

export function clearSavedSignatureCache() {
  pending = null;
}

/** `undefined` while loading, then the saved PNG data URL or null. */
export function useSavedSignature(enabled = true): string | null | undefined {
  const viewing = useViewAs() !== null;
  const [saved, setSaved] = useState<string | null | undefined>(undefined);
  useEffect(() => {
    if (!enabled) return;
    let cancelled = false;
    loadSavedSignature(!viewing).then(({ data }) => {
      if (!cancelled) setSaved(data);
    });
    return () => {
      cancelled = true;
    };
  }, [enabled, viewing]);
  return enabled ? saved : null;
}
