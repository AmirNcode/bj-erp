import { createServer, type Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { afterEach, describe, expect, it } from 'vitest';
import { postFresh, readStatsBody } from '@/lib/stats/forward';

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

// Liara → stats server: one connection carries only ~40–60 KB in total before it stalls, while
// fresh connections all go through (timed 2026-12-11). So every forward opens its own.
describe('postFresh', () => {
  let server: Server | null = null;
  afterEach(() => new Promise<void>((r) => (server ? server.close(() => r()) : r())));

  function start(handler: Parameters<typeof createServer>[1]): Promise<string> {
    server = createServer(handler);
    return new Promise((r) => server!.listen(0, '127.0.0.1', () => r(`http://127.0.0.1:${(server!.address() as AddressInfo).port}`)));
  }

  it('opens a new connection for every request and returns status + body', async () => {
    const sockets = new Set<unknown>();
    const bodies: string[] = [];
    const origin = await start((req, res) => {
      sockets.add(req.socket);
      let b = '';
      req.on('data', (c) => (b += c));
      req.on('end', () => {
        bodies.push(b);
        res.writeHead(200, { 'Content-Type': 'application/json' }).end('{"cache":"tok"}');
      });
    });
    const h = new Headers({ 'content-type': 'application/json', 'x-umami-cache': 'abc' });
    for (let i = 0; i < 3; i++) {
      const r = await postFresh(`${origin}/api/record`, h, `{"n":${i},"fa":"سلام"}`, 2000);
      expect(r?.status).toBe(200);
      expect(await r?.text()).toBe('{"cache":"tok"}');
    }
    expect(sockets.size).toBe(3);
    expect(bodies[2]).toBe('{"n":2,"fa":"سلام"}');
  });

  it('gives null when the server does not answer in time', async () => {
    const origin = await start(() => {});
    const t0 = Date.now();
    expect(await postFresh(`${origin}/api/record`, new Headers(), 'x', 300)).toBeNull();
    expect(Date.now() - t0).toBeLessThan(2000);
  });

  // `new Response(<buffer>, { status: 204 })` throws; inside the 'end' listener that was an
  // uncaught exception and a promise that never settled (the route hung).
  it.each([204, 304])('answers a %i without a body', async (status) => {
    const origin = await start((req, res) => {
      req.resume();
      req.on('end', () => res.writeHead(status).end());
    });
    const r = await postFresh(`${origin}/api/record`, new Headers(), 'x', 2000);
    expect(r?.status).toBe(status);
    expect(await r?.text()).toBe('');
  });

  it('gives null when the answer starts but never ends', async () => {
    const origin = await start((req, res) => {
      req.resume();
      req.on('end', () => res.writeHead(200).write('{"cache":'));
    });
    const t0 = Date.now();
    expect(await postFresh(`${origin}/api/send`, new Headers(), 'x', 300)).toBeNull();
    expect(Date.now() - t0).toBeLessThan(2000);
  });

  it('gives null for an answer over 64 KB rather than a cut-off one', async () => {
    const origin = await start((req, res) => {
      req.resume();
      req.on('end', () => res.writeHead(200).end('x'.repeat(70 * 1024)));
    });
    expect(await postFresh(`${origin}/api/send`, new Headers(), 'x', 2000)).toBeNull();
  });

  it('gives null when nothing listens', async () => {
    expect(await postFresh('http://127.0.0.1:9/api/record', new Headers(), 'x', 1000)).toBeNull();
  });
});
