/**
 * Auth guard layout for all (app) routes.
 * Reads the session via the server client; redirects to /login if absent.
 */

import { timed } from '@/lib/perf/timing';
import { localeRedirect } from '@/lib/i18n/redirect';
import { getTranslations } from 'next-intl/server';
import { getCachedUser, getCachedRoles, getCachedProfile, getCachedPermissions } from '@/lib/auth/context';
import { redirectIfViewDead } from '@/lib/auth/viewAs';
import { getApprovalCapabilities } from '@/lib/auth/approval-capabilities';
import { ROLE_PRIORITY, subtitleRole } from '@/lib/auth/roleSubtitle';
import { can, parsePermsClaim, type Perms } from '@/lib/permissions/catalog';
import { createClient } from '@/lib/supabase/server';
import { getPendingApprovalsCached } from '@/lib/leave/pendingApprovalsCache';
import { getMyPendingRequests } from '@/lib/actions/leave/outcomes';
import { erpWork } from '@/lib/actions/erp';
import { getOwnFontStep } from '@/lib/prefs/fontStep.server';
import { AppShell } from './_components/AppShell';
import { FontStepStyle } from './_components/FontStepStyle';
import { StatsIdentify } from '@/components/stats/StatsIdentify';
import { StatsOff } from '@/components/stats/StatsOff';
import { STATS_OFF_JS, STATS_WEBSITE_ID, statsIdJs } from '@/lib/stats/tracker';

type Props = {
  children: React.ReactNode;
  params: Promise<{ locale: string }>;
};

async function readCustomRoles(userId: string, roles: string[]): Promise<{ name: string; permissions: Perms }[]> {
  // The role under the name: the most senior built-in one held; with none but
  // Employee, the caller's custom role with the most access (role names, FR-55).
  // Custom roles are read (own rows, RLS) only in that case.
  if (ROLE_PRIORITY.some((r) => r !== 'employee' && roles.includes(r))) return [];
  const supabase = await createClient();
  const { data } = await supabase
    .from('user_roles')
    .select('role:roles(name, kind, role_permissions(permission, level))')
    .eq('user_id', userId);
  return (data ?? []).flatMap(({ role }) =>
    role && role.kind === 'custom'
      ? [{
          name: role.name,
          permissions:
            parsePermsClaim(Object.fromEntries(role.role_permissions.map((p) => [p.permission, p.level]))) ?? {},
        }]
      : []
  );
}

export default async function AppLayout({ children, params }: Props) {
  const { locale } = await params;
  const { view, user, roles, profile, perms, capabilities, fontStep, customRoles, t, tRoles } = await timed('app-layout', async () => {
    // FR-86: a dead view clears its cookie before anything reads the profile.
    const view = await timed('app-layout.view-check', () => redirectIfViewDead(locale));
    const user = await timed('app-layout.user', () => getCachedUser());

    if (!user) {
      localeRedirect('/login', locale);
    }

    const roleRead = getCachedRoles(user.id);
    const [roles, profile, perms, capabilities, fontStep, customRoles] = await Promise.all([
      roleRead,
      timed('app-layout.profile', () => getCachedProfile(user.id)),
      timed('app-layout.perms', () => getCachedPermissions(user.id)),
      timed('app-layout.capabilities', () => getApprovalCapabilities()),
      timed('app-layout.font-step', () => getOwnFontStep()),
      roleRead.then((roles) => timed('app-layout.custom-roles', () => readCustomRoles(user.id, roles))),
    ]);
    if (!profile?.active) {
      localeRedirect('/login', locale);
    }
    // FR-50: an account still on its admin-issued password sees only the
    // set-password screen until it chooses its own. Not while viewing (FR-86):
    // that screen needs a write, so such a person could not be viewed at all.
    if (profile.must_change_password && !view) {
      localeRedirect('/set-password', locale);
    }

    const [t, tRoles] = await timed('app-layout.messages', () => Promise.all([
      getTranslations({ locale, namespace: 'nav' }),
      getTranslations({ locale, namespace: 'roles' }),
    ]));
    return { view, user, roles, profile, perms, capabilities, fontStep, customRoles, t, tRoles };
  });
  const shown = subtitleRole(roles, customRoles);
  const profileSummary = {
    id: user.id,
    name: profile.full_name ?? '',
    subtitle: t('profileSubtitle', { role: 'custom' in shown ? shown.custom : tRoles(shown.builtIn) }),
  };

  // Approvals badge. Not awaited: the promise streams into the side panel so
  // the shell paints without waiting on the queue read.
  const canApprove = capabilities.canApprove;
  const pendingCount = canApprove
    ? getPendingApprovalsCached()
        .then((r) => (r.ok ? r.requests.length : 0))
        .catch(() => 0)
    : undefined;
  // ERP badge: new assigned work (not opened yet) for everyone but the admin, who builds and has no
  // assigned-work list. Streamed like the approvals badge.
  const erpNewCount = !roles.includes('admin') && can(perms, 'erp', 'read')
    ? erpWork(0, 1)
        .then((r) => (r.ok ? r.data.totals.new : 0))
        .catch(() => 0)
    : undefined;
  // Everyone can request leave: the outcome banner watches the caller's own
  // pending requests. Streamed for the same reason as the badge.
  const myPending = getMyPendingRequests(locale)
    .then((r) => (r.ok ? r.requests : []))
    .catch(() => []);

  // `roles` are the viewed person's while viewing as someone; that case is off anyway.
  const statsOff = Boolean(view) || roles.includes('admin');

  return (
    <>
      <FontStepStyle step={fontStep} />
      {/* Usage statistics (lib/stats/tracker.ts). Inline scripts run while the
          page loads, before the tracker's first report: while viewing as
          someone nothing is sent (View as starts and ends with a full page
          load) or signed in as the admin (owner, 2026-12-12: never in the
          stats; after a sign-in without a full load the /stats routes drop the
          admin's reports instead); otherwise every report carries the
          personnel number. StatsIdentify covers sign-in without a full load. */}
      {STATS_WEBSITE_ID && statsOff ? <script dangerouslySetInnerHTML={{ __html: STATS_OFF_JS }} /> : null}
      {STATS_WEBSITE_ID && !view && roles.includes('admin') ? <StatsOff /> : null}
      {STATS_WEBSITE_ID && !statsOff && profile.personnel_no ? (
        <>
          <script dangerouslySetInnerHTML={{ __html: statsIdJs(profile.personnel_no) }} />
          <StatsIdentify personnelNo={profile.personnel_no} />
        </>
      ) : null}
      <AppShell
        roles={roles}
        perms={perms}
        canApprove={canApprove}
        canDelegate={capabilities.canDelegate}
        hasReports={capabilities.hasReports}
        absencesPage={capabilities.absencesPage}
        timeOff={capabilities.timeOff}
        locale={locale}
        appName={t('appName')}
        profile={profileSummary}
        pendingCount={pendingCount}
        erpNewCount={erpNewCount}
        myPending={myPending}
        viewAs={view ? { name: view.name, personnelNo: view.personnelNo, expiresAt: view.expiresAt } : null}
      >
        {children}
      </AppShell>
    </>
  );
}
