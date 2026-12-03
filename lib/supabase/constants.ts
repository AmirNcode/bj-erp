/**
 * Shared Supabase client constants (importable from client + server code).
 *
 * AUTH_COOKIE_NAME pins the session cookie name explicitly. Without it,
 * @supabase/ssr derives the name from the Supabase URL's first host label
 * (`sb-<label>-auth-token`) — and in the self-host package the browser client
 * (public HTTPS URL) and the server client (internal gateway URL) see
 * DIFFERENT hosts, so they'd read/write different cookies and every login
 * would bounce straight back to /login.
 */
export const AUTH_COOKIE_NAME = 'bj-auth';

/**
 * Header carrying the end user's real IP address, stamped by the Caddy gateway
 * from its own view of the connection (deploy/caddy/Caddyfile). Clients cannot
 * forge it — the gateway replaces all inbound values with its own.
 *
 * GoTrue rate-limits the `/token` endpoint — which serves BOTH password logins
 * and background session refreshes — per client IP, reading the header named by
 * GOTRUE_RATE_LIMIT_HEADER. Most refreshes are issued by the app's own server
 * code on the user's behalf. Forward the trusted header: pinned GoTrue v2.170.0
 * skips its limiter when the configured header is absent. Overwriting it with
 * the app container's address would instead put everyone in one shared bucket.
 */
export const CLIENT_IP_HEADER = 'x-bj-client-ip';

/**
 * View as (FR-86). The cookie holds the admin's view-as session id; while it
 * exists, the server client sends it as VIEW_AS_HEADER and the PostgREST
 * pre-request hook swaps identity to the target, read-only. The cookie's
 * presence, not the session's health, decides the header (fail closed: a dead
 * session gets "view-as refused" instead of running as the admin).
 *
 * Kept free of `next/headers`: proxy.ts imports this file.
 */
export const VIEW_AS_COOKIE = 'bj-view-as';
export const VIEW_AS_HEADER = 'x-view-as';
export const VIEW_AS_COOKIE_ATTRS = {
  httpOnly: true,
  secure: process.env.NODE_ENV === 'production',
  sameSite: 'lax',
  path: '/',
  maxAge: 60 * 60 * 24,
} as const;

/**
 * The cookie attributes for one response. A browser drops a `Secure` cookie set over
 * plain HTTP (localhost aside), so a production build served over HTTP on a LAN test
 * stack would never keep the view. The gateway (Caddy) sets `X-Forwarded-Proto` from
 * the real scheme and ignores a client's value; only an explicit `http` turns
 * `Secure` off, so a missing header keeps it on.
 */
export function viewAsCookieAttrs(forwardedProto: string | null | undefined) {
  const proto = forwardedProto?.split(',')[0]?.trim().toLowerCase();
  return { ...VIEW_AS_COOKIE_ATTRS, secure: VIEW_AS_COOKIE_ATTRS.secure && proto !== 'http' };
}
