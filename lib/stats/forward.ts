import http from 'node:http';
import https from 'node:https';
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

/** Upstream answers are a small JSON token or empty; a bigger one counts as no answer. */
const MAX_ANSWER_BYTES = 64 * 1024;
const NULL_BODY_STATUS = new Set([101, 103, 204, 205, 304]);

/**
 * POSTs `body` over a connection of its own (`agent: false`), never a pooled one.
 * From the Liara VM one connection to the stats server carries only ~40–60 KB in total before
 * it stalls, while fresh connections all go through (timed 2026-12-11, docs/AGENT-LOG.md);
 * `fetch` keeps connections alive and would send every replay upload down one of them.
 * Gives the answer as a web `Response`, or `null` on any error or after `timeoutMs`.
 */
export function postFresh(url: string, headers: Headers, body: string, timeoutMs: number): Promise<globalThis.Response | null> {
  return new Promise((resolve) => {
    let done = false;
    const finish = (r: globalThis.Response | null) => {
      if (!done) {
        done = true;
        resolve(r);
      }
    };
    try {
      const data = Buffer.from(body, 'utf8');
      const plain: Record<string, string> = {};
      headers.forEach((v, k) => (plain[k] = v));
      plain['content-length'] = String(data.byteLength);
      const target = new URL(url);
      const send = target.protocol === 'http:' ? http.request : https.request;
      const req = send(target, { method: 'POST', headers: plain, agent: false, signal: AbortSignal.timeout(timeoutMs) }, (res) => {
        const chunks: Buffer[] = [];
        let size = 0;
        res.on('data', (c: Buffer) => {
          size += c.byteLength;
          if (size <= MAX_ANSWER_BYTES) return void chunks.push(c);
          // A cut-off token would reach the tracker as broken JSON: treat it as no answer.
          req.destroy();
          finish(null);
        });
        res.on('end', () => {
          // A 204 / 205 / 304 may not carry a body, even an empty one: `Response` throws.
          const status = res.statusCode ?? 502;
          try {
            finish(new Response(NULL_BODY_STATUS.has(status) ? null : Buffer.concat(chunks), { status }));
          } catch {
            finish(null);
          }
        });
        res.on('error', () => finish(null));
      });
      req.on('error', () => finish(null));
      req.end(data);
    } catch {
      finish(null);
    }
  });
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
  return postFresh(
    `${STATS_ORIGIN}${path}`,
    statsForwardHeaders(request.headers, request.headers.get(CLIENT_IP_HEADER)),
    body,
    timeoutMs,
  );
}
