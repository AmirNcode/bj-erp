import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';
import {
  ALL_KEYS, DEPENDENCIES, SECTIONS, SHAPES, allows, applyLevel, applySectionBulk, fullPerms, isWithin,
  parsePermsClaim, sectionSummary,
} from '@/lib/permissions/catalog';

/** Body between $$ ... $$ of a function in the current schema dump, whitespace removed. */
function fnBody(sql: string, name: string, args = ''): string {
  const header = `CREATE FUNCTION private.${name}(${args})`;
  expect(sql.split(header)).toHaveLength(2); // defined exactly once
  const rest = sql.slice(sql.indexOf(header));
  const start = rest.indexOf('$$') + 2;
  const end = rest.indexOf('$$', start);
  return rest.slice(start, end).replace(/\s+/g, '');
}

describe('catalog matches SQL', () => {
  const sql = readFileSync('supabase/schema.sql', 'utf8');
  it('every key is in permission_keys() and the counts agree', () => {
    const body = fnBody(sql, 'permission_keys');
    for (const k of ALL_KEYS) expect(body).toContain(`'${k}'`);
    expect(body.match(/'[a-z_]+'/g)).toHaveLength(ALL_KEYS.length);
    expect(ALL_KEYS).toHaveLength(41);
    // Password resets are admin-only (20261013200007): no role can hold them.
    expect(ALL_KEYS).not.toContain('passwords');
    expect(body).not.toContain("'passwords'");
  });
  it('dependency rows match permission_deps() both ways', () => {
    const body = fnBody(sql, 'permission_deps');
    for (const d of DEPENDENCIES) expect(body).toContain(`('${d.key}','${d.keyLevel}','${d.needs}')`);
    expect(body.match(/\('[a-z_]+','[a-z]+','[a-z_]+'\)/g)).toHaveLength(DEPENDENCIES.length);
  });
  it('shapes match permission_allows(): its three key lists are the E, R and RE items', () => {
    const body = fnBody(sql, 'permission_allows', 'p_key text, p_level text');
    // when p_key in (...) then <level rule>, in that order: edit only, read only, both.
    const lists = [...body.matchAll(/whenp_keyin\(([^)]*)\)then([^w]*?)(?=when|else)/g)].map((m) => ({
      keys: (m[1].match(/'([a-z_]+)'/g) ?? []).map((q) => q.slice(1, -1)).sort(),
      rule: m[2],
    }));
    const shapeOf = (rule: string) =>
      rule === "p_level='edit'" ? 'E' : rule === "p_level='read'" ? 'R' : rule === "p_levelin('read','edit')" ? 'RE' : rule;
    const fromSql = Object.fromEntries(lists.flatMap((l) => l.keys.map((k) => [k, shapeOf(l.rule)])));
    expect(lists).toHaveLength(3);
    expect(fromSql).toEqual(SHAPES);
  });
});

describe('shapes', () => {
  it('action items have no read level, read items no edit level', () => {
    expect(allows('people_create', 'read')).toBe(false);
    expect(allows('people_create', 'edit')).toBe(true);
    expect(allows('calendar', 'edit')).toBe(false);
    expect(SHAPES.people).toBe('RE');
  });
  it('main-era items: finance read only, the two switches action only; absences gone (FR-75)', () => {
    expect('absences' in SHAPES).toBe(false);
    expect(SHAPES.finance).toBe('R');
    expect(SHAPES.personal_info_own).toBe('E');
    expect(SHAPES.special_leave).toBe('E');
    // FR-70: procurement's travel booking is a Yes/No action item.
    expect(SHAPES.travel_booking).toBe('E');
    expect(allows('finance', 'edit')).toBe(false);
    expect(allows('special_leave', 'read')).toBe(false);
  });
});

describe('section layout', () => {
  const items = (key: string) => SECTIONS.find((s) => s.key === key)!.items;
  it('finance has its own section, right after leave; procurement follows it (FR-70)', () => {
    expect(SECTIONS.map((s) => s.key)).toEqual(['employees', 'departments', 'leave', 'requestEdits', 'finance', 'procurement', 'sales', 'erp', 'approvalChain', 'settings']);
    // FR-94: the hidden ERP › Sales module; `sales` is the door, the others need it
    // (FR-98: bulk import needs Customers create / edit, which needs `sales`; FR-99: the read-only Activity page).
    expect(items('sales')).toEqual(['sales', 'sales_prices', 'sales_bonds', 'sales_decide', 'sales_reports', 'sales_activity', 'sales_settings', 'sales_fields', 'sales_fields_io', 'project_items', 'sales_customers', 'sales_customers_import']);
    expect(SHAPES.sales_fields).toBe('E');
    expect(SHAPES.sales_fields_io).toBe('E');
    expect(DEPENDENCIES).toContainEqual({ key: 'sales_fields_io', keyLevel: 'read', needs: 'sales_fields' });
    expect(SHAPES.sales_activity).toBe('R');
    for (const k of items('sales').slice(1, -1).filter((x) => x !== 'sales_fields_io')) expect(DEPENDENCIES).toContainEqual({ key: k, keyLevel: 'read', needs: 'sales' });
    expect(DEPENDENCIES).toContainEqual({ key: 'sales_customers_import', keyLevel: 'read', needs: 'sales_customers' });
    expect(items('finance')).toEqual(['finance', 'finance_forms']);
    expect(items('procurement')).toEqual(['travel_booking']);
  });
  it('Edit requests (FR-91): five action items, each needing leave_requests read', () => {
    const keys = ['edit_leave_daily', 'edit_leave_hourly', 'edit_errand_daily', 'edit_errand_hourly', 'edit_requests_own'] as const;
    expect(items('requestEdits')).toEqual([...keys]);
    for (const k of keys) {
      expect(SHAPES[k]).toBe('E');
      expect(allows(k, 'read')).toBe(false);
      expect(DEPENDENCIES).toContainEqual({ key: k, keyLevel: 'read', needs: 'leave_requests' });
    }
    expect(applyLevel({}, 'edit_leave_daily', 'edit').raised.sort()).toEqual(['leave_requests', 'people']);
  });
  it('own personal information sits right after personal information', () => {
    const e = items('employees');
    expect(e[e.indexOf('personal_info') + 1]).toBe('personal_info_own');
  });
  it('leave: special leave after accrual; no absences item (FR-75)', () => {
    expect(items('leave')).toEqual([
      'leave_balances', 'leave_accrual', 'annual_leave_borrow', 'special_leave', 'leave_requests', 'calendar', 'reports',
    ]);
  });
  it('the claim parser keeps the new keys', () => {
    expect(parsePermsClaim({ finance: 'read', personal_info_own: 'edit', special_leave: 'edit' })).toEqual({
      finance: 'read', personal_info_own: 'edit', special_leave: 'edit',
    });
    // An old token's retired absences claim is dropped.
    expect(parsePermsClaim({ absences: 'read', finance: 'read' })).toEqual({ finance: 'read' });
    expect(parsePermsClaim({ finance: 'edit', special_leave: 'read' })).toEqual({});
  });
});

describe('new dependencies (D6)', () => {
  it('finance and own personal info stand alone', () => {
    expect(applyLevel({}, 'finance', 'read').raised).toEqual([]);
    expect(applyLevel({}, 'personal_info_own', 'edit').raised).toEqual([]);
  });
  it('special leave raises people and leave balances', () => {
    expect(applyLevel({}, 'special_leave', 'edit').raised.sort()).toEqual(['leave_balances', 'people']);
  });
});

describe('applyLevel', () => {
  it('raises dependencies to read and reports them', () => {
    const r = applyLevel({}, 'reports', 'read');
    expect(r.perms).toEqual({ reports: 'read', people: 'read', leave_balances: 'read', leave_requests: 'read' });
    expect(r.raised.sort()).toEqual(['leave_balances', 'leave_requests', 'people']);
  });
  it('does not lower an existing higher level', () => {
    expect(applyLevel({ people: 'edit' }, 'people_create', 'edit').perms.people).toBe('edit');
  });
  it('clearance read needs nothing; edit needs people', () => {
    expect(applyLevel({}, 'clearance', 'read').raised).toEqual([]);
    expect(applyLevel({}, 'clearance', 'edit').raised).toEqual(['people']);
  });
  it('chains: accrual raises departments which raises people', () => {
    expect(applyLevel({}, 'leave_accrual', 'edit').raised.sort()).toEqual(['departments', 'people']);
  });
  it('role_manager also needs leave_balances and calendar (D6 amendment)', () => {
    expect(applyLevel({}, 'role_manager', 'edit').raised.sort()).toEqual(['calendar', 'leave_balances', 'people']);
  });
  it('null removes the item only', () => {
    expect(applyLevel({ people: 'read', people_create: 'edit' }, 'people_create', null).perms).toEqual({ people: 'read' });
  });
  it('refuses a level the shape forbids', () => {
    expect(() => applyLevel({}, 'calendar', 'edit')).toThrow();
  });
});

describe('cascade down', () => {
  it('removing people removes all transitive dependents', () => {
    const r = applyLevel({ people: 'read', departments: 'edit', leave_accrual: 'edit', people_create: 'edit' }, 'people', null);
    expect(r.perms).toEqual({});
    expect(r.lowered.sort()).toEqual(['departments', 'leave_accrual', 'people_create']);
    expect(r.raised).toEqual([]);
  });
  it('single row: people cannot stay when departments needs it', () => {
    const r = applyLevel({ departments: 'read', people: 'read' }, 'people', null);
    expect(r.perms).toEqual({});
    expect(r.lowered).toEqual(['departments']);
  });
  it('lowering clearance edit to read keeps people, lowers nothing', () => {
    const r = applyLevel({ people: 'read', clearance: 'edit' }, 'clearance', 'read');
    expect(r.perms).toEqual({ people: 'read', clearance: 'read' });
    expect(r.lowered).toEqual([]);
  });
  it('edit-only dependency does not cascade when dependent is at read', () => {
    const r = applyLevel({ people: 'read', clearance: 'read' }, 'people', null);
    expect(r.perms).toEqual({ clearance: 'read' });
    expect(r.lowered).toEqual([]);
  });
});

describe('sections', () => {
  it('bulk none on employees cascades to departments outside the section', () => {
    const r = applySectionBulk({ departments: 'read', people: 'read' }, 'employees', 'none');
    expect(r.perms).toEqual({});
    expect(r.lowered).toEqual(['departments']);
    expect(sectionSummary(r.perms, 'employees')).toBe('none');
  });
  it('out-of-section raise is reported', () => {
    const r = applySectionBulk({}, 'departments', 'allow');
    expect(r.raised).toEqual(['people']);
    expect(r.lowered).toEqual([]);
  });
  it('summary is custom when mixed', () => {
    expect(sectionSummary({ people: 'edit' }, 'employees')).toBe('custom');
    expect(sectionSummary({}, 'employees')).toBe('none');
  });
  it('allow-all sets each item to its highest level', () => {
    const r = applySectionBulk({}, 'leave', 'allow');
    expect(r.perms).toMatchObject({ leave_balances: 'edit', leave_accrual: 'edit', leave_requests: 'edit', calendar: 'read', reports: 'read' });
    expect(sectionSummary(r.perms, 'leave')).toBe('allow');
  });
  it('read-only-all leaves action items off', () => {
    const r = applySectionBulk({}, 'employees', 'read');
    expect(r.perms.people).toBe('read');
    expect(r.perms.people_create).toBeUndefined();
    expect(sectionSummary(r.perms, 'employees')).toBe('read');
  });
  it('none clears the section, keeping others', () => {
    expect(applySectionBulk({ people: 'edit', holidays: 'edit' }, 'employees', 'none').perms).toEqual({ holidays: 'edit' });
  });
});

describe('isWithin / fullPerms', () => {
  it('compares levels per key', () => {
    expect(isWithin({ people: 'read' }, { people: 'edit' })).toBe(true);
    expect(isWithin({ people: 'edit' }, { people: 'read' })).toBe(false);
    expect(isWithin({ people_create: 'edit' }, {})).toBe(false);
  });
  it('personal_info edit covers the self-only personal_info_own (I1); nothing else does', () => {
    expect(isWithin({ personal_info_own: 'edit' }, { people: 'edit', personal_info: 'edit' })).toBe(true);
    expect(isWithin({ personal_info_own: 'edit' }, { personal_info_own: 'edit' })).toBe(true);
    expect(isWithin({ personal_info_own: 'edit' }, { people: 'read', personal_info: 'read' })).toBe(false);
    expect(isWithin({ personal_info_own: 'edit' }, { people: 'read', people_create: 'edit' })).toBe(false);
    // The exception is for personal_info_own only.
    expect(isWithin({ personal_info: 'edit' }, { personal_info_own: 'edit' })).toBe(false);
  });
  it('fullPerms covers every key at its highest level', () => {
    const f = fullPerms();
    expect(Object.keys(f)).toHaveLength(41);
    expect(f.travel_booking).toBe('edit');
    expect(f.calendar).toBe('read');
    expect(f.finance).toBe('read');
    expect(f.special_leave).toBe('edit');
    expect(f.people).toBe('edit');
  });
});


it('Finance forms depend on Finance and are removed when Finance is removed', () => {
  expect(applyLevel({}, 'finance_forms', 'read')).toMatchObject({ perms: { finance_forms: 'read', finance: 'read' }, raised: ['finance'] });
  expect(applyLevel({ finance_forms: 'read', finance: 'read' }, 'finance', null)).toMatchObject({ perms: {}, lowered: ['finance_forms'] });
  expect(allows('finance_forms', 'edit')).toBe(false);
});
