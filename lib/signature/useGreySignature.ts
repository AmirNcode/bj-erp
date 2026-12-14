'use client';

/**
 * Whether a saved signature still has a grey background (saved before
 * 2026-12-14, when backgrounds started being made white). Decoded once per
 * image for the life of the page; anything that fails to decode counts as fine.
 */

import { useEffect, useState } from 'react';
import { imageHasGreyBackground } from './process';

const known = new Map<string, Promise<boolean>>();

export function signatureIsGrey(dataUrl: string): Promise<boolean> {
  let result = known.get(dataUrl);
  if (!result) {
    result = new Promise<boolean>((resolve) => {
      const image = new Image();
      image.onload = () => resolve(imageHasGreyBackground(image));
      image.onerror = () => resolve(false);
      image.src = dataUrl;
    });
    known.set(dataUrl, result);
  }
  return result;
}

/** False while loading, for no signature, or for a clean one. */
export function useGreySignature(dataUrl: string | null | undefined): boolean {
  // The image found grey, so a different (new) signature never shows as grey.
  const [greyData, setGreyData] = useState('');
  useEffect(() => {
    if (!dataUrl) return;
    let live = true;
    signatureIsGrey(dataUrl).then((grey) => {
      if (live && grey) setGreyData(dataUrl);
    });
    return () => {
      live = false;
    };
  }, [dataUrl]);
  return !!dataUrl && greyData === dataUrl;
}
