import { isAdminStatsRequest } from '@/lib/stats/admin';
import { forwardToStats, readStatsBody } from '@/lib/stats/forward';
import { STATS_MAX_BODY_BYTES, STATS_NO_STORE, STATS_WEBSITE_ID } from '@/lib/stats/tracker';

/**
 * The tracker's page views and identify reports, passed on to the stats server
 * (lib/stats/tracker.ts). A route handler rather than a rewrite: a rewrite
 * forwards the whole request, the `bj-auth` session cookie included. The
 * tracker sends same-origin cookies only so the admin's reports can be dropped
 * here (`isAdminStatsRequest`); none is passed on.
 */
export async function POST(request: Request) {
  if (!STATS_WEBSITE_ID || isAdminStatsRequest(request)) return new Response(null, { status: 204, headers: STATS_NO_STORE });
  const body = await readStatsBody(request, STATS_MAX_BODY_BYTES);
  if (typeof body !== 'string') return body;

  const upstream = await forwardToStats(request, '/api/send', body, 3000);
  if (!upstream) return new Response(null, { status: 204, headers: STATS_NO_STORE });
  // Umami answers with a small JSON token the tracker sends back on the next
  // event; nothing else of the upstream response is passed on.
  return new Response(await upstream.text().catch(() => ''), {
    status: upstream.ok ? 200 : upstream.status === 400 ? 400 : 204,
    headers: { 'Content-Type': 'application/json', ...STATS_NO_STORE },
  });
}
