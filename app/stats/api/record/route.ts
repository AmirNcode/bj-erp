import { forwardToStats, readStatsBody } from '@/lib/stats/forward';
import { STATS_MAX_RECORD_BYTES, STATS_NO_STORE, STATS_WEBSITE_ID, checkRecorderUpload } from '@/lib/stats/tracker';

/**
 * Session replay and heatmap uploads, passed on to the stats server the same
 * way as `../send` (allow-listed headers, never cookies), after
 * `checkRecorderUpload` has dropped anything that is not one.
 */
export async function POST(request: Request) {
  if (!STATS_WEBSITE_ID) return new Response(null, { status: 204, headers: STATS_NO_STORE });
  const raw = await readStatsBody(request, STATS_MAX_RECORD_BYTES);
  if (typeof raw !== 'string') return raw;
  const body = checkRecorderUpload(raw);
  if (body === null) return new Response(null, { status: 204, headers: STATS_NO_STORE });

  const upstream = await forwardToStats(request, '/api/record', body, 5000);
  // The recorder ignores the answer; only a 400 (bad upload) is passed on.
  return new Response(null, { status: upstream?.status === 400 ? 400 : 204, headers: STATS_NO_STORE });
}
