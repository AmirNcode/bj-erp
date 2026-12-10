import { STATS_NO_STORE, STATS_ORIGIN, STATS_WEBSITE_ID, recorderSettings } from '@/lib/stats/tracker';

/**
 * The recorder's settings (sample rates, mask level) as set in Umami under
 * bjeng.app → Edit → Replays & Heatmaps, mask level pinned by
 * `recorderSettings`. Only this site's ID is answered, so the route cannot be
 * used to read anything else from the stats server.
 *
 * Every recorder asks once per page load; the answer is kept in this server's
 * memory for five minutes (one minute when the stats server did not answer),
 * so a settings change takes up to that long to reach people.
 */
let cached: { at: number; ttl: number; settings: Record<string, unknown> } | null = null;

export async function GET(_request: Request, { params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  if (!STATS_WEBSITE_ID || id !== STATS_WEBSITE_ID) return new Response(null, { status: 404, headers: STATS_NO_STORE });

  const now = Date.now();
  if (!cached || now - cached.at > cached.ttl) {
    let settings: Record<string, unknown> = { enabled: false };
    let ttl = 60_000;
    try {
      const upstream = await fetch(`${STATS_ORIGIN}/api/websites/${STATS_WEBSITE_ID}/recorder`, {
        signal: AbortSignal.timeout(3000),
        cache: 'no-store',
      });
      if (upstream.ok) {
        settings = recorderSettings(await upstream.json());
        ttl = 300_000;
      }
    } catch {
      /* off or unreachable: record nothing, ask again in a minute */
    }
    cached = { at: now, ttl, settings };
  }
  return Response.json(cached.settings, { headers: STATS_NO_STORE });
}
