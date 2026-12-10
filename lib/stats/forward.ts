import { CLIENT_IP_HEADER } from '@/lib/supabase/constants';
import { STATS_NO_STORE, STATS_ORIGIN, statsForwardHeaders } from '@/lib/stats/tracker';

/**
 * Reads a report body, refusing anything over `maxBytes` (header and actual
 * length both checked: the header can lie or be absent).
 */
export async function readStatsBody(request: Request, maxBytes: number): Promise<string | Response> {
  const length = Number(request.headers.get('content-length') ?? '0');
  if (length > maxBytes) return new Response(null, { status: 413, headers: STATS_NO_STORE });
  const body = await request.text();
  if (body.length > maxBytes) return new Response(null, { status: 413, headers: STATS_NO_STORE });
  return body;
}

/**
 * POSTs one report to the stats server with the allow-listed headers only
 * (`statsForwardHeaders`: never cookies). Statistics are never worth a wait or
 * an error: a stats server that is off or unreachable costs one aborted fetch
 * after `timeoutMs`, and the caller gets `null`.
 */
export async function forwardToStats(
  request: Request,
  path: '/api/send' | '/api/record',
  body: string,
  timeoutMs: number,
): Promise<globalThis.Response | null> {
  try {
    return await fetch(`${STATS_ORIGIN}${path}`, {
      method: 'POST',
      headers: statsForwardHeaders(request.headers, request.headers.get(CLIENT_IP_HEADER)),
      body,
      signal: AbortSignal.timeout(timeoutMs),
      cache: 'no-store',
    });
  } catch {
    return null;
  }
}
