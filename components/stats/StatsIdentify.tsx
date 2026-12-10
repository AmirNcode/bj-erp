'use client';

import { useEffect } from 'react';
import { STATS_ID_GLOBAL } from '@/lib/stats/tracker';

/**
 * Keeps `window.bjStatsId` (lib/stats/tracker.ts) in step with the signed-in
 * person when the (app) layout arrives without a full page load (sign-in is a
 * client navigation, so the layout's inline script does not run then), and
 * clears it when the layout goes away (sign-out). The before-send filter puts
 * it on every report as the Distinct ID; `umami.identify` also tags the visit
 * the tracker may already have opened on the sign-in page. Not rendered while
 * viewing as someone.
 */
export function StatsIdentify({ personnelNo }: { personnelNo: string }) {
  useEffect(() => {
    const w = window as unknown as Record<string, unknown>;
    const already = w[STATS_ID_GLOBAL] === personnelNo; // set inline on a full page load
    w[STATS_ID_GLOBAL] = personnelNo;
    const umami = w.umami as { identify?: (id: string) => void } | undefined;
    if (!already) umami?.identify?.(personnelNo);
    return () => {
      delete w[STATS_ID_GLOBAL];
    };
  }, [personnelNo]);
  return null;
}
