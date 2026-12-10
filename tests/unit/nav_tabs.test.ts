import { describe, it, expect } from 'vitest';
import { adminItemForRoles, homeAbsencesBoard, manageItemsForRoles, settingsItemForRoles, tabsForRoles } from '@/lib/nav/tabs';
import { fullPerms, type Perms } from '@/lib/permissions/catalog';
import { FULL_WATCH } from '@/lib/absences/watch';

// The presets as seeded (migration 20261013200001, seed_company_roles).
const HR: Perms = {
  people: 'edit', people_create: 'edit', role_manager: 'edit', personal_info: 'edit', clearance: 'edit',
  departments: 'edit', leave_balances: 'edit', leave_accrual: 'edit', special_leave: 'edit',
  leave_requests: 'read', calendar: 'read', reports: 'read', finance: 'read',
  approval_steps: 'edit', work_settings: 'edit', holidays: 'edit',
};
const SEC: Perms = { people: 'read', leave_balances: 'read', leave_requests: 'read', calendar: 'read' };
const FIN: Perms = { clearance: 'read', finance: 'read' };

describe('tabsForRoles', () => {
  it('employee: base tabs plus organization, no manage', () => {
    expect(tabsForRoles(['employee'], {}).map((t) => t.key)).toEqual([
      'home',
      'request',
      'calendar',
      'organization',
    ]);
  });
  it('every role reaches the organization chart, on desktop only (FR-44)', () => {
    const cases: [string[], Perms][] = [
      [['employee'], {}],
      [['manager'], {}],
      [['hr'], HR],
      [['admin'], fullPerms()],
      [['security'], SEC],
    ];
    for (const [roles, perms] of cases) {
      const org = tabsForRoles(roles, perms).find((t) => t.key === 'organization');
      expect(org).toMatchObject({ href: '/organization', desktopOnly: true });
    }
  });
  it('manager gets the manage tab', () => {
    expect(tabsForRoles(['employee', 'manager'], {}).map((t) => t.key)).toContain('manage');
  });
  it('admin gets the manage tab', () => {
    expect(tabsForRoles(['admin'], fullPerms()).map((t) => t.key)).toContain('manage');
  });
  it('security preset now reaches the manage tab (FR-55)', () => {
    expect(tabsForRoles(['security'], SEC).map((t) => t.key)).toContain('manage');
  });
  it('security gets no absences tab — the board is never a tab (FR-56/75)', () => {
    expect(tabsForRoles(['employee', 'security'], SEC).map((t) => t.key)).not.toContain('absences');
  });
  it('FR-76: security without Employee gets no request tab; with Employee it does', () => {
    expect(tabsForRoles(['security'], SEC).map((t) => t.key)).not.toContain('request');
    expect(tabsForRoles(['employee', 'security'], SEC).map((t) => t.key)).toContain('request');
    expect(tabsForRoles(['admin'], fullPerms()).map((t) => t.key)).toContain('request');
  });

  it('FR-76: the live timeOff flag wins over a stale roles claim', () => {
    const keys = (roles: string[], timeOff?: boolean) =>
      tabsForRoles(roles, SEC, undefined, undefined, undefined, undefined, timeOff).map((t) => t.key);
    expect(keys(['security'], true)).toContain('request');
    expect(keys(['employee', 'security'], false)).not.toContain('request');
    expect(keys(['security'], undefined)).not.toContain('request');
  });
  it('finance preset gets the finance tab and no Manage (FR-62)', () => {
    const tabs = tabsForRoles(['employee', 'finance'], FIN);
    expect(tabs.find((t) => t.key === 'finance')).toMatchObject({ href: '/finance' });
    expect(tabs.map((t) => t.key)).not.toContain('manage');
  });
  it('a custom role with only finance read gets Finance and nothing else', () => {
    expect(tabsForRoles(['employee'], { finance: 'read' }).map((t) => t.key)).toEqual([
      'home', 'request', 'calendar', 'organization', 'finance',
    ]);
    expect(manageItemsForRoles(['employee'], { finance: 'read' })).toEqual([]);
    expect(settingsItemForRoles(['employee'], { finance: 'read' })).toBeNull();
  });
  it('the finance role without the permission gets no finance tab (permissions decide)', () => {
    expect(tabsForRoles(['employee', 'finance'], { clearance: 'read' }).map((t) => t.key)).not.toContain('finance');
  });
  it('hr preset finds Finance in Manage, not as an extra tab (ruling a)', () => {
    expect(tabsForRoles(['hr'], HR).map((t) => t.key)).not.toContain('finance');
  });
  it('an admin reaches both from Manage, not as extra tabs', () => {
    const keys = tabsForRoles(['admin', 'security', 'finance'], fullPerms()).map((t) => t.key);
    expect(keys).not.toContain('absences');
    expect(keys).not.toContain('finance');
  });
  it('hr gets the manage tab (FR-35)', () => {
    expect(tabsForRoles(['hr'], HR).map((t) => t.key)).toContain('manage');
  });
  it('hr alongside employee still gets it', () => {
    expect(tabsForRoles(['employee', 'hr'], HR).map((t) => t.key)).toContain('manage');
  });
  it('an unknown role with no permissions grants nothing', () => {
    // Roles arrive from a JWT claim; an unrecognised one must not open /manage.
    expect(tabsForRoles(['hrx'], {}).map((t) => t.key)).not.toContain('manage');
    expect(tabsForRoles(['HR'], {}).map((t) => t.key)).not.toContain('manage');
  });
  it('mobile manage tab opens the manage list page', () => {
    const manage = tabsForRoles(['admin'], fullPerms()).find((t) => t.key === 'manage');
    expect(manage?.href).toBe('/manage');
  });
  it('a holidays-only clerk gets Settings and no Manage', () => {
    expect(settingsItemForRoles(['employee'], { holidays: 'edit' })).not.toBeNull();
    expect(tabsForRoles(['employee'], { holidays: 'edit' }).map((t) => t.key)).not.toContain('manage');
  });
});

describe('manageItemsForRoles', () => {
  const keys = (roles: string[], perms: Perms) => manageItemsForRoles(roles, perms).map((i) => i.key);

  it('employee gets no manage group', () => {
    expect(keys(['employee'], {})).toEqual([]);
  });
  it('security preset now reaches employees and the archive (spec: visible difference)', () => {
    expect(keys(['security'], SEC)).toEqual(['employees', 'approvals']);
  });
  it('manager with no perms keeps only approvals (Employees needs people read, 2026-11-02)', () => {
    expect(keys(['employee', 'manager'], {})).toEqual(['approvals']);
  });
  it('hr preset: the manage items before FR-55, plus Finance (ruling a)', () => {
    expect(keys(['hr'], HR)).toEqual([
      'employees',
      'departments',
      'approvals',
      'approvalSteps',
      'reports',
      'finance',
    ]);
  });
  it('admin reaches the whole group', () => {
    expect(keys(['admin'], fullPerms())).toEqual([
      'employees',
      'departments',
      'approvals',
      'approvalSteps',
      'reports',
      'absences',
      'finance',
      'procurement',
      'erp',
    ]);
  });
  it('hr preset gets Finance in Manage; Manage › Absences only as a watcher (FR-75)', () => {
    expect(keys(['hr'], HR)).toContain('finance');
    expect(keys(['hr'], HR)).not.toContain('absences');
  });
  it('security preset: no absences item, no finance', () => {
    expect(keys(['security'], SEC)).not.toContain('absences');
    expect(keys(['security'], SEC)).not.toContain('finance');
  });
  it('a manager with finance read finds it in Manage', () => {
    expect(keys(['manager'], { finance: 'read' })).toEqual(['approvals', 'finance']);
  });
  it('hr with an emptied role keeps only Approvals (identity-based)', () => {
    expect(keys(['hr'], {})).toEqual(['approvals']);
  });
  it('helpdesk (people read + people_create) gets Employees only', () => {
    expect(keys(['employee'], { people: 'read', people_create: 'edit' })).toEqual(['employees']);
  });
  it('Employees follows people read only, never direct reports or the Manager role', () => {
    expect(manageItemsForRoles(['employee'], {}, false, false, true).map((i) => i.key)).toEqual([]);
    expect(manageItemsForRoles(['manager'], {}, false, false, false).map((i) => i.key)).toEqual([]);
    expect(tabsForRoles(['employee'], {}, false, false, true).some((t) => t.key === 'manage')).toBe(false);
    // people read lists everyone regardless of reports
    expect(manageItemsForRoles(['employee'], { people: 'read' }, false, false, false).map((i) => i.key)).toEqual(['employees']);
  });
  it('the employees hub keeps the nav-manage test id', () => {
    expect(manageItemsForRoles(['manager'], { people: 'read' })[0]).toMatchObject({
      key: 'employees',
      href: '/manage/employees',
      testId: 'nav-manage',
    });
  });
});

describe('settingsItemForRoles', () => {
  it('admin and the hr preset (FR-59, now through work_settings / holidays)', () => {
    expect(settingsItemForRoles(['admin'], fullPerms())).toMatchObject({ href: '/settings', testId: 'nav-settings' });
    expect(settingsItemForRoles(['admin'], {})).not.toBeNull();
    expect(settingsItemForRoles(['hr'], HR)).toMatchObject({ href: '/settings' });
  });
  it('the hr role with an emptied preset gets no Settings', () => {
    expect(settingsItemForRoles(['hr'], {})).toBeNull();
  });
  it('manager and employee with no perms: no link', () => {
    expect(settingsItemForRoles(['manager'], {})).toBeNull();
    expect(settingsItemForRoles(['employee'], {})).toBeNull();
  });
  it('work_settings read alone opens it', () => {
    expect(settingsItemForRoles(['employee'], { work_settings: 'read' })).not.toBeNull();
  });
});

describe('homeAbsencesBoard (FR-75: a watcher row, not a role)', () => {
  it('a watcher with the Home tile on sees it', () => {
    expect(homeAbsencesBoard(FULL_WATCH)).toBe(true);
    expect(homeAbsencesBoard({ ...FULL_WATCH, fullPage: false })).toBe(true);
  });
  it('the tile off, or no row at all: no tile', () => {
    expect(homeAbsencesBoard({ ...FULL_WATCH, homeTile: false })).toBe(false);
    expect(homeAbsencesBoard(null)).toBe(false);
  });
});

describe('Manage › Absences (FR-75)', () => {
  const keys = (roles: string[], perms: Perms, absencesPage?: boolean) =>
    manageItemsForRoles(roles, perms, undefined, undefined, undefined, absencesPage).map((i) => i.key);
  it('a watcher with the full page on finds it in Manage, and so gets the Manage tab', () => {
    expect(keys(['employee'], {}, true)).toEqual(['absences']);
    expect(tabsForRoles(['employee'], {}, undefined, undefined, undefined, true).map((t) => t.key)).toContain('manage');
  });
  it('no full page: no item, whatever the roles', () => {
    expect(keys(['employee', 'security'], SEC, false)).not.toContain('absences');
    expect(keys(['hr'], HR)).not.toContain('absences');
  });
  it('the admin always', () => {
    expect(keys(['admin'], fullPerms(), false)).toContain('absences');
  });
});


describe('live approval and delegation capabilities', () => {
  it('opens only approvals to an employee named approver or delegate', () => {
    expect(manageItemsForRoles(['employee'], {}, true).map((i) => i.key)).toEqual(['approvals']);
    expect(tabsForRoles(['employee'], {}, true).some((i) => i.key === 'manage')).toBe(true);
    expect(settingsItemForRoles(['employee'], {}, false)).toBeNull();
  });

  it('a live denial overrides the legacy approver role hint', () => {
    expect(manageItemsForRoles(['hr'], {}, false)).toEqual([]);
  });

  it('offers self-service settings without personnel or role authoring access', () => {
    expect(settingsItemForRoles(['employee'], {}, true)?.href).toBe('/settings/roles');
    expect(manageItemsForRoles(['employee'], {}, false)).toEqual([]);
    expect(tabsForRoles(['employee'], {}, false, true).some((i) => i.key === 'manage')).toBe(true);
    expect(settingsItemForRoles(['employee'], { approval_delegate: 'edit' }, false)).toBeNull();
  });
});


it('keeps Finance reachable when self-service delegation creates the Manage tab', () => {
  expect(manageItemsForRoles(['employee'], { finance: 'read' }, false, true).map((i) => i.key)).toEqual(['finance']);
});

describe('ERP module (FR-94)', () => {
  it('a role with only sales read gets an ERP tab to /sales and no Manage', () => {
    const tabs = tabsForRoles(['employee'], { sales: 'read' });
    expect(tabs.map((t) => t.key)).toEqual(['home', 'request', 'calendar', 'organization', 'erp']);
    expect(tabs.find((t) => t.key === 'erp')).toMatchObject({ href: '/sales' });
    expect(manageItemsForRoles(['employee'], { sales: 'read' })).toEqual([]);
  });
  it('someone with a Manage group finds it there instead', () => {
    const perms = { people: 'read', sales: 'edit' } as const;
    expect(tabsForRoles(['employee'], perms).map((t) => t.key)).not.toContain('erp');
    expect(manageItemsForRoles(['employee'], perms).find((i) => i.key === 'erp')).toMatchObject({ href: '/sales', testId: 'nav-erp' });
  });
  it('without the sales permission it appears nowhere, whatever else is held', () => {
    const rest = fullPerms();
    delete rest.sales;
    delete rest.erp;
    expect(tabsForRoles(['employee', 'hr'], rest).map((t) => t.key)).not.toContain('erp');
    expect(manageItemsForRoles(['employee', 'hr'], rest).map((i) => i.key)).not.toContain('erp');
    expect(tabsForRoles(['employee'], {}).map((t) => t.key)).not.toContain('erp');
  });
});

describe('procurement (FR-70)', () => {
  const PROC: Perms = { travel_booking: 'edit' };
  it('procurement preset gets a Procurement tab and no Manage', () => {
    const tabs = tabsForRoles(['employee', 'procurement'], PROC);
    expect(tabs.map((t) => t.key)).toEqual(['home', 'request', 'calendar', 'organization', 'procurement']);
    expect(tabs.find((t) => t.key === 'procurement')).toMatchObject({ href: '/procurement' });
    expect(manageItemsForRoles(['employee', 'procurement'], PROC)).toEqual([]);
  });
  it('hr with travel_booking finds it under Manage, not as a tab', () => {
    const perms = { ...HR, travel_booking: 'edit' } as Perms;
    expect(tabsForRoles(['employee', 'hr'], perms).map((t) => t.key)).not.toContain('procurement');
    expect(manageItemsForRoles(['employee', 'hr'], perms).map((i) => i.key)).toContain('procurement');
  });
  it('admin sees it under Manage', () => {
    expect(manageItemsForRoles(['admin'], fullPerms()).map((i) => i.key)).toContain('procurement');
  });
  it('employee and hr without the permission get none', () => {
    expect(tabsForRoles(['employee'], {}).map((t) => t.key)).not.toContain('procurement');
    expect(manageItemsForRoles(['employee', 'hr'], HR).map((i) => i.key)).not.toContain('procurement');
  });
});

describe('adminItemForRoles (FR-77)', () => {
  it('shows the admin panel to the admin only', () => {
    expect(adminItemForRoles(['admin'])).toEqual({ key: 'admin', href: '/admin', labelKey: 'admin', testId: 'nav-admin' });
    expect(adminItemForRoles(['hr', 'employee'])).toBeNull();
    expect(adminItemForRoles(['manager'])).toBeNull();
    expect(adminItemForRoles([])).toBeNull();
  });
});

describe('ERP tables module (FR-102)', () => {
  it('erp read alone gives an ERP tab to /erp', () => {
    expect(tabsForRoles(['employee'], { erp: 'read' }).find((t) => t.key === 'erp')).toMatchObject({ href: '/erp' });
  });
  it('sales read alone still goes to /sales', () => {
    expect(tabsForRoles(['employee'], { sales: 'read' }).find((t) => t.key === 'erp')).toMatchObject({ href: '/sales' });
  });
  it('neither gives no tab', () => {
    expect(tabsForRoles(['employee'], {}).map((t) => t.key)).not.toContain('erp');
  });
  it('both go to /erp', () => {
    expect(tabsForRoles(['employee'], { erp: 'read', sales: 'read' }).find((t) => t.key === 'erp')).toMatchObject({ href: '/erp' });
  });
  it('the Manage item follows the same href', () => {
    expect(manageItemsForRoles(['admin'], fullPerms()).find((i) => i.key === 'erp')).toMatchObject({ href: '/erp', testId: 'nav-erp' });
    const perms = { people: 'read', erp: 'read' } as const;
    expect(manageItemsForRoles(['employee'], perms).find((i) => i.key === 'erp')).toMatchObject({ href: '/erp' });
    expect(manageItemsForRoles(['employee'], { erp: 'read' }, false, true).find((i) => i.key === 'erp')).toMatchObject({ href: '/erp' });
  });
});
