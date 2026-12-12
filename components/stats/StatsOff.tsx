'use client';

import { useEffect } from 'react';
import { STATS_OFF_FLAG } from '@/lib/stats/tracker';

/**
 * Rendered for the admin (never tracked, lib/stats/admin.ts). Sets the off flag
 * after a sign-in without a full page load, and clears it when the (app) layout
 * goes away: sign-out is a client navigation, so otherwise the next person to
 * sign in on that tab would go untracked until a reload. Not used while viewing
 * as someone: View as ends with a full page load.
 */
export function StatsOff() {
  useEffect(() => {
    const w = window as unknown as Record<string, unknown>;
    w[STATS_OFF_FLAG] = true;
    return () => {
      delete w[STATS_OFF_FLAG];
    };
  }, []);
  return null;
}
