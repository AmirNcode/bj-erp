import { readFileSync } from 'node:fs';
import { beforeEach, describe, expect, it, vi } from 'vitest';

// The routes' only way out to the stats server; a call here = the report was passed on.
const forwardToStats = vi.fn(async () => new Response('{"cache":"x"}', { status: 200 }));
vi.mock('@/lib/stats/forward', async (orig) => ({
  ...(await orig<typeof import('@/lib/stats/forward')>()),
  forwardToStats: (...a: unknown[]) => forwardToStats(...(a as [])),
}));

import { isAdminStatsRequest } from '@/lib/stats/admin';
import { POST as send } from '@/app/stats/api/send/route';
import { POST as record } from '@/app/stats/api/record/route';

const b64url = (s: string) => Buffer.from(s).toString('base64url');
function token(claims: Record<string, unknown>): string {
  return `${b64url('{"alg":"ES256"}')}.${b64url(JSON.stringify(claims))}.sig`;
}
function sessionCookie(claims: Record<string, unknown>): string {
  return 'base64-' + b64url(JSON.stringify({ access_token: token(claims), refresh_token: 'r' }));
}
function req(path: string, cookie?: string, body = '{"type":"event","payload":{}}'): Request {
  const headers: Record<string, string> = { 'content-type': 'application/json' };
  if (cookie) headers.cookie = cookie;
  return new Request(`https://bjeng.app${path}`, { method: 'POST', headers, body });
}

const ADMIN = { sub: 'a', app_roles: ['admin', 'employee'] };
const STAFF = { sub: 'b', app_roles: ['manager', 'employee'] };

describe('isAdminStatsRequest', () => {
  it('is true for a bj-auth session whose token holds the admin role', () => {
    expect(isAdminStatsRequest(req('/', `x=1; bj-auth=${sessionCookie(ADMIN)}`))).toBe(true);
  });

  it('reads a session split into chunks bj-auth.0, bj-auth.1, …', () => {
    const v = sessionCookie(ADMIN);
    const cut = Math.floor(v.length / 2);
    expect(isAdminStatsRequest(req('/', `bj-auth.1=${v.slice(cut)}; bj-auth.0=${v.slice(0, cut)}`))).toBe(true);
  });

  it('ignores expiry (stale tokens still name the admin)', () => {
    expect(isAdminStatsRequest(req('/', `bj-auth=${sessionCookie({ ...ADMIN, exp: 1 })}`))).toBe(true);
  });

  it('is false for other roles, no cookie, other cookies and garbage', () => {
    expect(isAdminStatsRequest(req('/', `bj-auth=${sessionCookie(STAFF)}`))).toBe(false);
    expect(isAdminStatsRequest(req('/'))).toBe(false);
    expect(isAdminStatsRequest(req('/', `other-auth=${sessionCookie(ADMIN)}`))).toBe(false);
    expect(isAdminStatsRequest(req('/', 'bj-auth=base64-%%%not-json'))).toBe(false);
    expect(isAdminStatsRequest(req('/', `bj-auth=base64-${b64url('{"access_token":"x"}')}`))).toBe(false);
    expect(isAdminStatsRequest(req('/', `bj-auth=${sessionCookie({ app_roles: 'admin' })}`))).toBe(false);
  });
});

describe('stats routes drop the admin', () => {
  beforeEach(() => forwardToStats.mockClear());

  it('send: admin → 204 and nothing passed on', async () => {
    const res = await send(req('/stats/api/send', `bj-auth=${sessionCookie(ADMIN)}`));
    expect(res.status).toBe(204);
    expect(forwardToStats).not.toHaveBeenCalled();
  });

  it('send: everyone else is passed on', async () => {
    await send(req('/stats/api/send', `bj-auth=${sessionCookie(STAFF)}`));
    await send(req('/stats/api/send'));
    await send(req('/stats/api/send', 'bj-auth=garbage'));
    expect(forwardToStats).toHaveBeenCalledTimes(3);
  });

  it('record: admin → 204 and nothing passed on; others are', async () => {
    const upload = JSON.stringify({ type: 'record', payload: { website: 'w', events: [{ type: 3, data: {} }] } });
    const res = await record(req('/stats/api/record', `bj-auth=${sessionCookie(ADMIN)}`, upload));
    expect(res.status).toBe(204);
    expect(forwardToStats).not.toHaveBeenCalled();
    await record(req('/stats/api/record', `bj-auth=${sessionCookie(STAFF)}`, upload));
    await record(req('/stats/api/record', undefined, upload));
    expect(forwardToStats).toHaveBeenCalledTimes(2);
  });
});

describe('cookies reach the stats routes (needed to tell the admin apart)', () => {
  it('the tracker is told to send same-origin cookies', () => {
    expect(readFileSync('app/[locale]/layout.tsx', 'utf8')).toContain('data-fetch-credentials="same-origin"');
  });

  it('the vendored recorder uploads with same-origin cookies', () => {
    const src = readFileSync('public/stats/recorder.js', 'utf8');
    expect(src).toContain('"x-umami-cache":s},credentials:"same-origin"}');
    expect(src.match(/credentials:"omit"/g)?.length).toBe(1); // the settings read stays cookie-less
  });
});
