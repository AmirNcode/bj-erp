/**
 * Print route group — a bare authenticated shell (FR-38).
 *
 * Deliberately NOT inside `(app)`: that layout wraps everything in AppShell, so
 * a printed page would carry the header, the bottom tab bar and the side rail.
 * Hiding all of that with `@media print` is possible but fragile — every future
 * chrome change has to remember to hide itself. A separate group means the
 * printed sheet only ever contains the form.
 *
 * The path is `/print/...` rather than `/request/...` on purpose: route groups
 * do not add a segment, so `(print)/request/[id]` would collide with the real
 * `(app)/request/hourly`, `/errand` and `/daily-errand` screens.
 *
 * The auth guard is duplicated from `(app)/layout.tsx` because this group does
 * not sit under it. RLS is still the actual authority for which request a caller
 * may read — this only stops a logged-out visitor reaching the route at all.
 */

import { localeRedirect } from '@/lib/i18n/redirect';
import { getCachedUser, getCachedProfile } from '@/lib/auth/context';
import { redirectIfViewDead } from '@/lib/auth/viewAs';
import { STATS_OFF_JS, STATS_WEBSITE_ID, statsIdJs } from '@/lib/stats/tracker';

type Props = {
  children: React.ReactNode;
  params: Promise<{ locale: string }>;
};

export default async function PrintLayout({ children, params }: Props) {
  const { locale } = await params;
  // FR-86: same dead-view check and identity as (app)/layout.tsx.
  const view = await redirectIfViewDead(locale);
  const user = await getCachedUser();
  if (!user) localeRedirect('/login', locale);

  const profile = await getCachedProfile(user.id);
  if (!profile?.active) localeRedirect('/login', locale);
  if (profile.must_change_password && !view) localeRedirect('/set-password', locale);

  // Print never scales: pin the multiplier above any per-person text size.
  return (
    <div className="min-h-dvh bg-white text-black">
      <style>{':root:root:root{--font-scale:1}'}</style>
      {/* Usage statistics as in (app)/layout.tsx: nothing while viewing as someone, else the personnel number. */}
      {STATS_WEBSITE_ID && view ? <script dangerouslySetInnerHTML={{ __html: STATS_OFF_JS }} /> : null}
      {STATS_WEBSITE_ID && !view && profile.personnel_no ? (
        <script dangerouslySetInnerHTML={{ __html: statsIdJs(profile.personnel_no) }} />
      ) : null}
      {children}
    </div>
  );
}
