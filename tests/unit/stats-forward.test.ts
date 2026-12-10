import { describe, expect, it } from 'vitest';
import { readStatsBody } from '@/lib/stats/forward';

function chunked(parts: Uint8Array[]): { request: Request; pulled: () => number; cancelled: () => boolean } {
  let i = 0;
  let wasCancelled = false;
  const body = new ReadableStream<Uint8Array>({
    pull(controller) {
      if (i < parts.length) controller.enqueue(parts[i++]);
      else controller.close();
    },
    cancel() {
      wasCancelled = true;
    },
  });
  // No Content-Length: the size is only known while reading.
  const request = new Request('http://x/stats/api/send', { method: 'POST', body, duplex: 'half' } as RequestInit);
  return { request, pulled: () => i, cancelled: () => wasCancelled };
}

describe('readStatsBody', () => {
  it('returns the body as UTF-8 text when within the limit', async () => {
    const enc = new TextEncoder();
    const { request } = chunked([enc.encode('{"a":"سلام'), enc.encode('"}')]);
    expect(await readStatsBody(request, 100)).toBe('{"a":"سلام"}');
  });

  it('stops reading and answers 413 once a body without Content-Length passes the limit', async () => {
    const parts = Array.from({ length: 1000 }, () => new Uint8Array(1024));
    const t = chunked(parts);
    const out = await readStatsBody(t.request, 4096);
    expect(out).toBeInstanceOf(Response);
    expect((out as Response).status).toBe(413);
    expect(t.pulled()).toBeLessThan(10);
    expect(t.cancelled()).toBe(true);
  });

  it('counts bytes, not characters', async () => {
    const { request } = chunked([new TextEncoder().encode('سلام')]); // 4 chars, 8 bytes
    const out = await readStatsBody(request, 6);
    expect((out as Response).status).toBe(413);
  });

  it('refuses a declared Content-Length over the limit without reading', async () => {
    const request = new Request('http://x', { method: 'POST', body: 'x'.repeat(50), headers: { 'content-length': '50' } });
    expect(((await readStatsBody(request, 10)) as Response).status).toBe(413);
  });

  it('answers an empty string for no body', async () => {
    expect(await readStatsBody(new Request('http://x', { method: 'POST' }), 10)).toBe('');
  });
});
