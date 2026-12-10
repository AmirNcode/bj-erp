/**
 * Composed middleware: Supabase session refresh + next-intl i18n routing.
 *
 * Composition strategy (confirmed via Context7 for both libraries):
 * 1. Call next-intl's handleI18nRouting to get the response with locale
 *    headers/redirects applied.
 * 2. Create the Supabase server client using the *incoming* request cookies
 *    for getAll, and writing new cookies onto the next-intl response in setAll.
 *    This ensures neither middleware clobbers the other's cookie work.
 * 3. Call supabase.auth.getClaims() to trigger the session refresh (which
 *    writes updated auth cookies back via setAll if the token was refreshed).
 *    Unlike getUser(), getClaims() verifies the JWT locally (asymmetric
 *    signing keys) — no network round-trip to the Auth server per request.
 * 4. Honour the user's stored language on a URL that names no locale (FR-34).
 * 5. Return the (now cookie-enriched) next-intl response.
 */

import createMiddleware from 'next-intl/middleware';
import { createServerClient } from '@supabase/ssr';
import { NextRequest, NextResponse } from 'next/server';
import { routing } from './i18n/routing';
import { AUTH_COOKIE_NAME, CLIENT_IP_HEADER, VIEW_AS_COOKIE } from './lib/supabase/constants';
import {
  LOCALE_COOKIE,
  resolveEntryLocale,
  shouldRedirectToPreferredLocale,
  withLocalePrefix,
} from './lib/i18n/locale';

const handleI18nRouting = createMiddleware(routing);

export default async function middleware(request: NextRequest) {
  // Step 1: Run next-intl routing to get locale redirects / rewrites.
  const response = handleI18nRouting(request);

  // Step 2: Create Supabase client — reads cookies from the request,
  // writes refreshed auth cookies onto the response from step 1.
  //
  // This middleware is where most session refreshes actually happen (step 3),
  // and a refresh is a POST to GoTrue's rate-limited /token endpoint. Forward
  // the gateway-stamped client IP so the refresh counts against the employee
  // it belongs to. Pinned GoTrue skips its limiter when this header is absent.
  const clientIp = request.headers.get(CLIENT_IP_HEADER);

  const supabase = createServerClient(
    // Self-host (deploy/): prefer the internal plain-HTTP gateway URL — the
    // public HTTPS cert is a private CA this process doesn't trust.
    process.env.SUPABASE_URL ?? process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      ...(clientIp ? { global: { headers: { [CLIENT_IP_HEADER]: clientIp } } } : {}),
      // Must match the browser/server clients (lib/supabase/constants.ts).
      cookieOptions: { name: AUTH_COOKIE_NAME },
      cookies: {
        getAll: () => request.cookies.getAll(),
        setAll: (cookiesToSet) => {
          // Write cookies onto the response so the browser receives them.
          cookiesToSet.forEach(({ name, value, options }) => {
            response.cookies.set(name, value, options);
          });
        },
      },
    }
  );

  // Step 3: Validate the session and refresh it if near expiry (refresh
  // writes updated tokens via setAll). Verification is local — the only
  // network call is a once-per-process JWKS fetch, cached afterwards.
  const { data: claimsData } = await supabase.auth.getClaims();

  // Step 4: FR-34 — a URL that names no locale means "unspecified", not Farsi.
  //
  // next-intl cannot do this for us: `localeDetection` is one flag covering the
  // cookie AND `accept-language`, and we want the first without the second (a
  // worker who chose Farsi must not be flipped by an English handset). So it
  // stays false in routing.ts and the cookie is read here instead.
  //
  // Both carriers are free: the cookie is on the request, and the claim comes
  // from the token just verified above. No database round-trip — this path is
  // what the nav-performance work protects.
  const preferred = resolveEntryLocale(
    request.cookies.get(LOCALE_COOKIE)?.value,
    claimsData?.claims?.app_locale
  );

  if (shouldRedirectToPreferredLocale(request.nextUrl.pathname, preferred, request.cookies.has(VIEW_AS_COOKIE))) {
    const url = request.nextUrl.clone();
    url.pathname = withLocalePrefix(request.nextUrl.pathname, preferred);

    const redirect = NextResponse.redirect(url);
    // Carry over everything written onto `response` — next-intl's own headers
    // and, critically, any refreshed auth cookies from step 3. Returning a bare
    // redirect here would drop a rotated session token and silently sign the
    // user out at the exact moment they open the app.
    for (const cookie of response.cookies.getAll()) redirect.cookies.set(cookie);
    return redirect;
  }

  // Step 5: Return next-intl response (now carrying any refreshed cookies).
  return response;
}

export const config = {
  // Match all pathnames except api routes, the Umami proxy (/stats/api/*), _next internals, and static files.
  matcher: ['/((?!api|stats|trpc|_next|_vercel|.*\\..*).*)'],
};
