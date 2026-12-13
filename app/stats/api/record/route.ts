import { isAdminStatsRequest } from '@/lib/stats/admin';
import { forwardToStats, readStatsBody } from '@/lib/stats/forward';
import { STATS_MAX_RECORD_BYTES, STATS_NO_STORE, STATS_WEBSITE_ID, scrubRecorderUpload } from '@/lib/stats/tracker';

/**
 * Session replay and heatmap uploads, passed on to the stats server the same
 * way as `../send` (allow-listed headers, never cookies), after
 * `scrubRecorderUpload` has dropped anything that is not one. The admin's
 * uploads are dropped unread (`isAdminStatsRequest`).
 */
export async function POST(request: Request) {
  if (!STATS_WEBSITE_ID || isAdminStatsRequest(request)) return new Response(null, { status: 204, headers: STATS_NO_STORE });
  const raw = await readStatsBody(request, STATS_MAX_RECORD_BYTES);
  if (typeof raw !== 'string') return raw;
  const body = scrubRecorderUpload(raw);
  if (body === null) return new Response(null, { status: 204, headers: STATS_NO_STORE });

  const upstream = await forwardToStats(request, '/api/record', body, 5000);
  // Lost uploads used to vanish without a trace (2026-12-11: every big one
  // stalled on the way); one line per failure, no body, keeps them visible.
  if (!upstream || !upstream.ok) {
    console.warn(`stats: record upload not delivered (${upstream ? upstream.status : 'timeout'}, ${body.length} chars)`);
  }
  // The recorder ignores the answer; only a 400 (bad upload) is passed on.
  return new Response(null, { status: upstream?.status === 400 ? 400 : 204, headers: STATS_NO_STORE });
}
