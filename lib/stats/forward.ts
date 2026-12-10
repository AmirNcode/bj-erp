import { CLIENT_IP_HEADER } from '@/lib/supabase/constants';
import { STATS_NO_STORE, STATS_ORIGIN, statsForwardHeaders } from '@/lib/stats/tracker';

/**
 * Reads a report body, refusing anything over `maxBytes`. The Content-Length
 * header is checked first, then the bytes are counted as they arrive and the
 * stream is cancelled once the total passes the limit: a chunked request has
 * no header, and `request.text()` would buffer it whole (the route is open to
 * anyone, on a VM with 2 GB of memory).
 */
export async function readStatsBody(request: Request, maxBytes: number): Promise<string | Response> {
  const tooLarge = () => new Response(null, { status: 413, headers: STATS_NO_STORE });
  const length = Number(request.headers.get('content-length') ?? '0');
  if (length > maxBytes) return tooLarge();
  if (!request.body) return '';
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        return tooLarge();
      }
      chunks.push(value);
    }
  } catch {
    return new Response(null, { status: 400, headers: STATS_NO_STORE });
  }
  const bytes = new Uint8Array(total);
  let at = 0;
  for (const c of chunks) {
    bytes.set(c, at);
    at += c.byteLength;
  }
  return new TextDecoder().decode(bytes);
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
