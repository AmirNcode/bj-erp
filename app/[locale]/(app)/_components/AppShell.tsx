import type { Perms } from '@/lib/permissions/catalog';
import { Toaster } from '@/components/ui/sonner';
import { MainNav } from './MainNav';
import { MobileTopBar } from './MobileTopBar';
import { RoutePrefetcher } from './RoutePrefetcher';
import { RequestOutcomeBanner } from './RequestOutcomeBanner';
import { ViewAsProvider, type ViewAsInfo } from './ViewAsContext';
import { ViewAsBar } from './ViewAsBar';
import { ViewAsTabSync } from './ViewAsTabSync';
import type { WatchedRequest } from '@/lib/actions/leave/outcomes';

type Props = {
  roles: string[];
  /** FR-55 effective permissions: they decide which links the nav offers. */
  perms: Perms;
  canApprove?: boolean;
  canDelegate?: boolean;
  /** FR-74: someone reports to the caller (Employees shows them). */
  hasReports?: boolean;
  /** FR-75: absence watcher with the full Absences page on. */
  absencesPage?: boolean;
  /** FR-76: live; false hides the Request tab. */
  timeOff?: boolean;
  locale: string;
  appName: string;
  /** Side-panel footer identity: name and "{role} ، profile". */
  profile?: { id?: string; name: string; subtitle: string };
  /** Pending approvals for the side-panel badge; streamed, never awaited here. */
  pendingCount?: Promise<number>;
  /** New ERP assigned work for the ERP badge. */
  erpNewCount?: Promise<number>;
  /** The caller's own pending requests, for the outcome banner; streamed. */
  myPending?: Promise<WatchedRequest[]>;
  /** FR-86: the live view, for the strip. */
  viewAs?: ViewAsInfo | null;
  children: React.ReactNode;
};

/**
 * Desktop: logo, nav, refresh, profile and the language switch all live in the
 * side panel. Mobile: a top bar (section name + logo) and the bottom tab bar.
 * A page that sets `data-wide` on an element (data tables) gets the full width; every other page sits in the 1280px column.
 */
export function AppShell({
  roles,
  perms,
  canApprove,
  canDelegate,
  hasReports,
  absencesPage,
  timeOff,
  locale,
  appName,
  profile,
  pendingCount,
  erpNewCount,
  myPending,
  viewAs,
  children,
}: Props) {
  const initialUpdatedAt = new Date().toISOString();

  return (
    <ViewAsProvider value={viewAs ?? null}>
    <div className="app-shell min-h-dvh md:ps-60">
      {viewAs && <ViewAsBar locale={locale} />}
      {(viewAs || roles.includes('admin')) && <ViewAsTabSync />}
      <MobileTopBar locale={locale} appName={appName} initialUpdatedAt={initialUpdatedAt} />
      {/* The top bar takes the top safe-area inset; the bottom one is 0 outside the installed iPhone PWA. */}
      <main className="mx-auto w-full max-w-7xl px-4 pt-5 has-[[data-wide]]:max-w-none pb-[calc(6rem+env(safe-area-inset-bottom))] md:px-8 md:py-7 md:pb-8">
        {myPending && <RequestOutcomeBanner pending={myPending} />}
        {children}
      </main>
      <MainNav
        roles={roles}
        perms={perms}
        canApprove={canApprove}
        canDelegate={canDelegate}
        hasReports={hasReports}
        absencesPage={absencesPage}
        timeOff={timeOff}
        locale={locale}
        appName={appName}
        profile={profile}
        initialUpdatedAt={initialUpdatedAt}
        pendingCount={pendingCount}
        erpNewCount={erpNewCount}
      />
      <RoutePrefetcher roles={roles} perms={perms} canApprove={canApprove} canDelegate={canDelegate} hasReports={hasReports} absencesPage={absencesPage} timeOff={timeOff} locale={locale} />
      <Toaster position="top-center" richColors />
    </div>
    </ViewAsProvider>
  );
}
