import { AUTH_COOKIE_NAME } from '@/lib/supabase/constants';

/**
 * Whether a `/stats/api/*` request comes from the admin's browser (owner,
 * 2026-12-12: the admin never appears in Umami — no visits, replays or
 * heatmaps). The tracker and recorder send same-origin cookies for this alone
 * (`data-fetch-credentials`, and the recorder patch in `public/stats/`); the
 * routes still never forward a cookie to the stats server.
 *
 * Reads the `app_roles` claim of the access token in the `bj-auth` session
 * cookie (`@supabase/ssr` format: one cookie or chunks `bj-auth.0…N`, joined,
 * then `base64-` + base64url JSON). The token is decoded, NOT verified, and its
 * expiry is ignored: on purpose. A forged or stale "admin" token can only hide
 * its sender's own analytics, and verifying here (`getClaims`) could refresh
 * the session from a beacon, racing page requests on the refresh token
 * (`proxy.ts` skips `/stats`). Never use this for anything that grants access.
 *
 * View as keeps the admin's own cookie, so viewing as someone is covered too.
 * Anything unreadable counts as "not admin" (the report is passed on); it never throws.
 */
export function isAdminStatsRequest(request: Pick<Request, 'headers'>): boolean {
  try {
    const session = readSessionCookie(request.headers.get('cookie') ?? '');
    if (!session) return false;
    const parsed: unknown = JSON.parse(session);
    const token = (parsed as { access_token?: unknown } | null)?.access_token;
    if (typeof token !== 'string') return false;
    const payload = token.split('.')[1];
    if (!payload) return false;
    const claims: unknown = JSON.parse(base64UrlDecode(payload));
    const roles = (claims as { app_roles?: unknown } | null)?.app_roles;
    return Array.isArray(roles) && roles.includes('admin');
  } catch {
    return false;
  }
}

function readSessionCookie(header: string): string | null {
  const jar = new Map<string, string>();
  for (const part of header.split(';')) {
    const eq = part.indexOf('=');
    if (eq < 0) continue;
    const name = part.slice(0, eq).trim();
    if (name !== AUTH_COOKIE_NAME && !name.startsWith(`${AUTH_COOKIE_NAME}.`)) continue;
    jar.set(name, part.slice(eq + 1).trim());
  }
  let raw = jar.get(AUTH_COOKIE_NAME) ?? null;
  if (!raw) {
    const chunks: string[] = [];
    for (let i = 0; jar.has(`${AUTH_COOKIE_NAME}.${i}`); i++) chunks.push(jar.get(`${AUTH_COOKIE_NAME}.${i}`)!);
    raw = chunks.length ? chunks.join('') : null;
  }
  if (!raw) return null;
  raw = decodeURIComponent(raw);
  return raw.startsWith('base64-') ? base64UrlDecode(raw.slice('base64-'.length)) : raw;
}

function base64UrlDecode(s: string): string {
  return Buffer.from(s.replace(/-/g, '+').replace(/_/g, '/'), 'base64').toString('utf8');
}
