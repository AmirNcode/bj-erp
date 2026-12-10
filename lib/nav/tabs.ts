import { can, type Perms } from '@/lib/permissions/catalog';
import type { AbsenceWatch } from '@/lib/absences/watch';
import { hasTimeOff } from '@/lib/auth/timeOff';

/**
 * Pure nav model — which navigation entries a user sees, given their roles and
 * FR-55 permissions.
 * Unit-tested; no I/O. `href` is a locale-less path suffix; the nav component
 * prefixes the active locale.
 *
 * Two surfaces read it:
 * - the desktop side panel: `tabsForRoles` minus the mobile-only Manage tab,
 *   then the labelled Manage group (`manageItemsForRoles`), then Settings
 *   (`settingsItemForRoles`) on its own.
 * - the mobile bottom bar: `tabsForRoles` minus `desktopOnly` tabs. Its Manage
 *   tab opens /manage, a list page holding the same grouped items.
 *   Organization is desktop-only: on mobile it is a link on the Profile screen,
 *   keeping the bar at 4/5 items (owner decision 2026-10-05, FR-44).
 *
 * Who is OFFERED a link is decided here: it follows FR-55 permissions; identity
 * roles only for approvals. What a caller can
 * actually do behind it is still enforced per page (manage/layout.tsx + per-page
 * guards), by server actions and by RLS.
 */

export type TabKey =
  | 'home'
  | 'request'
  | 'calendar'
  | 'organization'
  | 'profile'
  | 'manage'
  | 'absences'
  | 'finance'
  | 'procurement'
  | 'erp';
export type Tab = { key: TabKey; href: string; labelKey: string; desktopOnly?: boolean };

export type ManageKey =
  | 'employees'
  | 'departments'
  | 'approvals'
  | 'requests'
  | 'approvalSteps'
  | 'reports'
  | 'absences'
  | 'finance'
  | 'procurement'
  | 'erp';
export type NavItemKey = ManageKey | 'settings' | 'admin';
export type NavItem = { key: NavItemKey; href: string; labelKey: string; testId: string };

const BASE: Tab[] = [
  { key: 'home', href: '/home', labelKey: 'home' },
  { key: 'request', href: '/request', labelKey: 'request' },
  { key: 'calendar', href: '/calendar', labelKey: 'calendar' },
  // FR-44: every role. Desktop side panel only; mobile opens it from Profile.
  { key: 'organization', href: '/organization', labelKey: 'organization', desktopOnly: true },
];

type ManageEntry = NavItem & {
  allowed: (roles: string[], perms: Perms, canApprove?: boolean, hasReports?: boolean, absencesPage?: boolean) => boolean;
};

// Approvals are identity-based (the approval chain routes to a person), not a permission.
const isApprover = (roles: string[]) => ['admin', 'manager', 'hr'].some((r) => roles.includes(r));

const isAdmin = (roles: string[]) => roles.includes('admin');

// FR-62: finance's list of completed approvals (finance read). Whoever already
// has a Manage group finds it there (admin, the hr preset under ruling a); for
// anyone else (the finance preset) it is a tab, so the mobile bar stays at five
// items. The approved-absences board is never a tab: it sits in Manage for the admin
// and for absence watchers with the full page on (FR-75).
const FINANCE_TAB: Tab = { key: 'finance', href: '/finance', labelKey: 'finance' };
// FR-70: procurement's booking list follows the same rule as Finance.
const PROCUREMENT_TAB: Tab = { key: 'procurement', href: '/procurement', labelKey: 'procurement' };
// FR-94 / FR-102: the ERP module follows the same rule; shown with `sales` read or `erp` read.
// The tables engine lives at /erp (and links to Sales from there); Sales-only callers keep /sales.
const hasErp = (perms: Perms) => can(perms, 'sales', 'read') || can(perms, 'erp', 'read');
const erpHref = (perms: Perms) => (can(perms, 'erp', 'read') ? '/erp' : '/sales');
const FOLLOWS_GROUP: NavItemKey[] = ['finance', 'procurement', 'erp'];

// Order is the side panel's order. Test ids are the ones the old Manage header
// links carried (nav-requests, nav-reports), so existing tests keep finding them.
const MANAGE: ManageEntry[] = [
  // `nav-manage` stays the entry point into Manage on desktop: it is the first
  // item of the group and lands on the employees hub, as the old tab did.
  // `people` read only (owner, 2026-11-02): managers read their team on the org chart.
  { key: 'employees', href: '/manage/employees', labelKey: 'employees', testId: 'nav-manage', allowed: (_roles, perms) => can(perms, 'people', 'read') },
  // FR-51: departments permission (read lists, edit creates/renames/sets managers).
  { key: 'departments', href: '/manage/departments', labelKey: 'departments', testId: 'nav-departments', allowed: (_roles, perms) => can(perms, 'departments', 'read') },
  { key: 'approvals', href: '/manage/approvals', labelKey: 'approvals', testId: 'nav-approvals', allowed: (roles, perms, canApprove) => (canApprove ?? isApprover(roles)) || can(perms, 'leave_requests', 'read') },
  // FR-38 review screen: leave_requests read.
  // FR-42: approval_steps permission.
  { key: 'approvalSteps', href: '/manage/approval-steps', labelKey: 'approvalSteps', testId: 'nav-approval-steps', allowed: (_roles, perms) => can(perms, 'approval_steps', 'read') },
  // FR-37 reports: reports permission.
  { key: 'reports', href: '/manage/reports', labelKey: 'reports', testId: 'nav-reports', allowed: (_roles, perms) => can(perms, 'reports', 'read') },
  // FR-56/75: the approved-absences board, for the admin and for absence watchers
  // with the full page on (absence_watchers.full_page).
  { key: 'absences', href: '/absences', labelKey: 'absences', testId: 'nav-absences', allowed: (roles, _perms, _canApprove, _hasReports, absencesPage) => isAdmin(roles) || absencesPage === true },
  // FR-62: inside Manage only for someone who has a Manage group anyway.
  { key: 'finance', href: '/finance', labelKey: 'finance', testId: 'nav-finance', allowed: (roles, perms, canApprove, hasReports, absencesPage) => can(perms, 'finance', 'read') && hasManageGroup(roles, perms, canApprove, hasReports, absencesPage) },
  { key: 'procurement', href: '/procurement', labelKey: 'procurement', testId: 'nav-procurement', allowed: (roles, perms, canApprove, hasReports, absencesPage) => can(perms, 'travel_booking', 'edit') && hasManageGroup(roles, perms, canApprove, hasReports, absencesPage) },
  { key: 'erp', href: '/sales', labelKey: 'erp', testId: 'nav-erp', allowed: (roles, perms, canApprove, hasReports, absencesPage) => hasErp(perms) && hasManageGroup(roles, perms, canApprove, hasReports, absencesPage) },
];

/** True when the caller reaches a Manage page other than Finance/Procurement (which follow the group). */
function hasManageGroup(roles: string[], perms: Perms, canApprove?: boolean, hasReports?: boolean, absencesPage?: boolean) {
  return MANAGE.some((i) => !FOLLOWS_GROUP.includes(i.key) && i.allowed(roles, perms, canApprove, hasReports, absencesPage));
}

/** Bottom-bar tabs (mobile). Profile is reached from the bar's own profile tab. */
export function tabsForRoles(
  roles: string[], perms: Perms, canApprove?: boolean, canDelegate?: boolean, hasReports?: boolean, absencesPage?: boolean,
  timeOff?: boolean
): Tab[] {
  // FR-76: security staff without the Employee role send no requests. `timeOff` is the live
  // answer (getCachedTimeOff); without it, the roles claim decides.
  const tabs = BASE.filter((t) => t.key !== 'request' || (timeOff ?? hasTimeOff(roles)));
  const manage = hasManageGroup(roles, perms, canApprove, hasReports, absencesPage) || canDelegate === true;
  if (can(perms, 'finance', 'read') && !manage) tabs.push(FINANCE_TAB);
  if (can(perms, 'travel_booking', 'edit') && !manage) tabs.push(PROCUREMENT_TAB);
  if (hasErp(perms) && !manage) tabs.push({ key: 'erp', href: erpHref(perms), labelKey: 'erp' });
  if (manage) tabs.push({ key: 'manage', href: '/manage', labelKey: 'manage' });
  return tabs;
}

/** The labelled Manage group, filtered to what this caller can reach. */
export function manageItemsForRoles(
  roles: string[], perms: Perms, canApprove?: boolean, canDelegate?: boolean, hasReports?: boolean, absencesPage?: boolean
): NavItem[] {
  return MANAGE.filter((item) => item.key === 'finance' && canDelegate === true
    ? can(perms, 'finance', 'read')
    : item.key === 'procurement' && canDelegate === true
      ? can(perms, 'travel_booking', 'edit')
      : item.key === 'erp' && canDelegate === true
        ? hasErp(perms)
      : item.allowed(roles, perms, canApprove, hasReports, absencesPage)).map(({ key, href, labelKey, testId }) => ({
    key,
    href: key === 'erp' ? erpHref(perms) : href,
    labelKey,
    testId,
  }));
}

/**
 * Settings (work hours, weekly days off, official holidays): the admin, or either
 * settings permission at read (FR-55). Main's FR-59 "admin and hr" is the HR
 * preset holding work_settings and holidays edit.
 */
export function settingsItemForRoles(roles: string[], perms: Perms, canDelegate?: boolean): NavItem | null {
  const general = isAdmin(roles) || can(perms, 'work_settings', 'read') || can(perms, 'holidays', 'read');
  return general || canDelegate === true || (canDelegate === undefined && can(perms, 'approval_delegate'))
    ? { key: 'settings', href: general ? '/settings' : '/settings/roles', labelKey: 'settings', testId: 'nav-settings' }
    : null;
}

/** FR-77: the admin panel, for the single admin only (not a permission, never delegated). */
export function adminItemForRoles(roles: string[]): NavItem | null {
  return isAdmin(roles) ? { key: 'admin', href: '/admin', labelKey: 'admin', testId: 'nav-admin' } : null;
}

/** FR-75: the 30-day approved-absences tile on Home, for absence watchers with the tile on. */
export function homeAbsencesBoard(watch: AbsenceWatch | null): boolean {
  return watch?.homeTile === true;
}
