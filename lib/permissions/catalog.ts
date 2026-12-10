/**
 * FR-55 permission catalog — the TS mirror of private.permission_keys /
 * permission_allows / permission_deps (migrations 20261013200001, 200004, 200007), plus Finance form reads (20261108200021). 21 items, plus FR-91's five edit-request items (26 in all, migration 20261110110000); FR-94 Sales added 7, FR-98 two more (37, migration 20261126100000), FR-99 the read-only sales_activity (38, migration 20261127100000), FR-100 two more (40, migration 20261130100000), FR-102 the read-only erp (41, migration 20261201100000):
 * the spec's 16 less `passwords` (password resets are admin-only since 20261013200007,
 * the FR-55 review decision) plus main's finance, personal_info_own (own
 * personal information, an explicit exception to D3) and special_leave, and FR-70's
 * travel_booking (20261020120001). FR-75 (20261102150000) removed absences: who sees
 * approved absences is a per-person list (absence_watchers). Pure. Drives
 * the role editor, the nav and the edit capabilities. The database is the
 * authority; tests/unit/permissions-catalog.test.ts keeps the two in step.
 */

export type Level = 'read' | 'edit';
export type PermKey =
  | 'reset_employee_password' | 'people' | 'people_create' | 'role_manager' | 'role_assign'
  | 'personal_info' | 'personal_info_own' | 'clearance' | 'departments' | 'leave_balances'
  | 'leave_accrual' | 'annual_leave_borrow' | 'special_leave' | 'leave_requests' | 'calendar' | 'reports'
  | 'finance' | 'finance_forms' | 'approval_steps' | 'approval_delegate' | 'work_settings' | 'holidays'
  | 'travel_booking'
  | 'edit_leave_daily' | 'edit_leave_hourly' | 'edit_errand_daily' | 'edit_errand_hourly' | 'edit_requests_own'
  // FR-94 ERP › Sales (hidden module: no preset holds these).
  | 'sales' | 'sales_prices' | 'sales_bonds' | 'sales_decide' | 'sales_reports' | 'sales_settings' | 'project_items'
  // FR-98 customer registry.
  | 'sales_customers' | 'sales_customers_import'
  // FR-99 change history: the Sales › Activity page.
  | 'sales_activity'
  // FR-100 record fields table + Excel export / import.
  | 'sales_fields' | 'sales_fields_io'
  // FR-102 ERP tables engine: the section door; each table lists its own roles.
  | 'erp';
/** RE: read and edit · E: action only · R: read only. */
export type Shape = 'RE' | 'E' | 'R';
export type Perms = Partial<Record<PermKey, Level>>;
export type SectionKey = 'employees' | 'departments' | 'leave' | 'requestEdits' | 'finance' | 'finance_forms' | 'procurement' | 'sales' | 'erp' | 'approvalChain' | 'settings';
export type SectionChoice = 'custom' | 'allow' | 'read' | 'none';

export const SECTIONS: { key: SectionKey; items: PermKey[] }[] = [
  { key: 'employees', items: ['people', 'reset_employee_password', 'people_create', 'role_manager', 'role_assign', 'personal_info', 'personal_info_own', 'clearance'] },
  { key: 'departments', items: ['departments'] },
  { key: 'leave', items: ['leave_balances', 'leave_accrual', 'annual_leave_borrow', 'special_leave', 'leave_requests', 'calendar', 'reports'] },
  // FR-91: which approved requests a role may edit.
  { key: 'requestEdits', items: ['edit_leave_daily', 'edit_leave_hourly', 'edit_errand_daily', 'edit_errand_hourly', 'edit_requests_own'] },
  { key: 'finance', items: ['finance', 'finance_forms'] },
  // FR-70: procurement books approved out-of-town trips.
  { key: 'procurement', items: ['travel_booking'] },
  // FR-94: the ERP › Sales module. `sales` is the door; the rest need it.
  { key: 'sales', items: ['sales', 'sales_prices', 'sales_bonds', 'sales_decide', 'sales_reports', 'sales_activity', 'sales_settings', 'sales_fields', 'sales_fields_io', 'project_items', 'sales_customers', 'sales_customers_import'] },
  // FR-102: ERP tables engine; `erp` opens the section, per-table access decides the rest.
  { key: 'erp', items: ['erp'] },
  { key: 'approvalChain', items: ['approval_steps', 'approval_delegate'] },
  { key: 'settings', items: ['work_settings', 'holidays'] },
];

export const SHAPES: Record<PermKey, Shape> = {
  people: 'RE', reset_employee_password: 'E', people_create: 'E', role_manager: 'E', role_assign: 'E',
  personal_info: 'RE', personal_info_own: 'E', clearance: 'RE', departments: 'RE',
  leave_balances: 'RE', leave_accrual: 'E', annual_leave_borrow: 'E', special_leave: 'E', leave_requests: 'RE',
  calendar: 'R', reports: 'R', finance: 'R', finance_forms: 'R',
  approval_steps: 'RE', approval_delegate: 'E', work_settings: 'RE', holidays: 'RE',
  travel_booking: 'E',
  edit_leave_daily: 'E', edit_leave_hourly: 'E', edit_errand_daily: 'E', edit_errand_hourly: 'E', edit_requests_own: 'E',
  sales: 'RE', sales_prices: 'RE', sales_bonds: 'RE', sales_decide: 'E', sales_reports: 'R', sales_settings: 'E', project_items: 'RE',
  sales_customers: 'E', sales_customers_import: 'E', sales_activity: 'R', sales_fields: 'E', sales_fields_io: 'E', erp: 'R',
};

export const ALL_KEYS = SECTIONS.flatMap((s) => s.items);

export function sensitivePermissions(perms: Perms): PermKey[] {
  return ALL_KEYS.filter((key) => SHAPES[key] !== 'R' && perms[key] === 'edit');
}

/** D6. `keyLevel` 'read' = applies at any level; 'edit' = only when the key is edit. */
export const DEPENDENCIES: { key: PermKey; keyLevel: Level; needs: PermKey }[] = [
  { key: 'finance_forms', keyLevel: 'read', needs: 'finance' },
  { key: 'reset_employee_password', keyLevel: 'read', needs: 'people' },
  { key: 'people_create', keyLevel: 'read', needs: 'people' },
  { key: 'role_manager', keyLevel: 'read', needs: 'people' },
  { key: 'role_manager', keyLevel: 'read', needs: 'leave_balances' },
  { key: 'role_manager', keyLevel: 'read', needs: 'calendar' },
  { key: 'role_assign', keyLevel: 'read', needs: 'people' },
  { key: 'personal_info', keyLevel: 'read', needs: 'people' },
  { key: 'clearance', keyLevel: 'edit', needs: 'people' },
  { key: 'departments', keyLevel: 'read', needs: 'people' },
  { key: 'leave_balances', keyLevel: 'read', needs: 'people' },
  { key: 'leave_accrual', keyLevel: 'read', needs: 'departments' },
  { key: 'leave_requests', keyLevel: 'read', needs: 'people' },
  { key: 'approval_steps', keyLevel: 'read', needs: 'people' },
  { key: 'reports', keyLevel: 'read', needs: 'people' },
  { key: 'reports', keyLevel: 'read', needs: 'leave_balances' },
  { key: 'reports', keyLevel: 'read', needs: 'leave_requests' },
  { key: 'special_leave', keyLevel: 'read', needs: 'people' },
  { key: 'special_leave', keyLevel: 'read', needs: 'leave_balances' },
  { key: 'edit_leave_daily', keyLevel: 'read', needs: 'leave_requests' },
  { key: 'edit_leave_hourly', keyLevel: 'read', needs: 'leave_requests' },
  { key: 'edit_errand_daily', keyLevel: 'read', needs: 'leave_requests' },
  { key: 'edit_errand_hourly', keyLevel: 'read', needs: 'leave_requests' },
  { key: 'edit_requests_own', keyLevel: 'read', needs: 'leave_requests' },
  { key: 'sales_prices', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_bonds', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_decide', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_reports', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_settings', keyLevel: 'read', needs: 'sales' },
  { key: 'project_items', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_customers', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_customers_import', keyLevel: 'read', needs: 'sales_customers' },
  { key: 'sales_activity', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_fields', keyLevel: 'read', needs: 'sales' },
  { key: 'sales_fields_io', keyLevel: 'read', needs: 'sales_fields' },
];

export function levelValue(l: Level | undefined): 0 | 1 | 2 {
  return l === 'edit' ? 2 : l === 'read' ? 1 : 0;
}

export function allows(key: PermKey, level: Level): boolean {
  const s = SHAPES[key];
  return s === 'RE' || (s === 'E' ? level === 'edit' : level === 'read');
}

const highest = (key: PermKey): Level => (SHAPES[key] === 'R' ? 'read' : 'edit');

/**
 * Set one item (null = Not allowed). The user's explicit choice always wins, in both directions:
 * - raising: raise what the item needs to read, transitively (`raised`);
 * - removing (null): first remove every item that needs it, transitively (`lowered`, the changed
 *   key itself excluded). Lowering edit to read removes nothing: dependencies only need read.
 */
export function applyLevel(
  perms: Perms,
  key: PermKey,
  level: Level | null
): { perms: Perms; raised: PermKey[]; lowered: PermKey[] } {
  if (level && !allows(key, level)) throw new Error(`${key} has no ${level} level`);
  const next: Perms = { ...perms };
  if (level) next[key] = level;
  else delete next[key];
  const lowered: PermKey[] = [];
  if (!level) {
    const queue: PermKey[] = [key];
    while (queue.length) {
      const gone = queue.shift()!;
      for (const d of DEPENDENCIES) {
        if (d.needs !== gone) continue;
        const kl = next[d.key];
        if (!kl || levelValue(kl) < levelValue(d.keyLevel)) continue;
        delete next[d.key];
        if (d.key !== key && !lowered.includes(d.key)) lowered.push(d.key);
        queue.push(d.key);
      }
    }
  }
  const raised: PermKey[] = [];
  let changed = true;
  while (changed) {
    changed = false;
    for (const d of DEPENDENCIES) {
      const kl = next[d.key];
      if (!kl || levelValue(kl) < levelValue(d.keyLevel)) continue;
      if (levelValue(next[d.needs]) >= 1) continue;
      next[d.needs] = 'read';
      raised.push(d.needs);
      changed = true;
    }
  }
  return { perms: next, raised, lowered };
}

export function sectionSummary(perms: Perms, section: SectionKey): SectionChoice {
  const items = SECTIONS.find((s) => s.key === section)!.items;
  if (items.every((k) => !perms[k])) return 'none';
  if (items.every((k) => perms[k] === highest(k))) return 'allow';
  if (items.every((k) => (SHAPES[k] === 'E' ? !perms[k] : perms[k] === 'read'))) return 'read';
  return 'custom';
}

/**
 * Set every item of a section. `raised` = items outside the section raised to satisfy
 * dependencies; `lowered` = items outside the section removed because they needed an item the
 * bulk choice removed. Items inside the section are set explicitly by the choice.
 */
export function applySectionBulk(
  perms: Perms,
  section: SectionKey,
  choice: Exclude<SectionChoice, 'custom'>
): { perms: Perms; raised: PermKey[]; lowered: PermKey[] } {
  const items = SECTIONS.find((s) => s.key === section)!.items;
  let acc: Perms = { ...perms };
  const raised: PermKey[] = [];
  const lowered: PermKey[] = [];
  for (const k of items) {
    const level: Level | null =
      choice === 'none' ? null : choice === 'allow' ? highest(k) : SHAPES[k] === 'E' ? null : 'read';
    const r = applyLevel(acc, k, level);
    acc = r.perms;
    raised.push(...r.raised.filter((x) => !items.includes(x)));
    for (const x of r.lowered) if (!items.includes(x) && !lowered.includes(x)) lowered.push(x);
  }
  return { perms: acc, raised, lowered };
}

/**
 * D4/D5 mirror (`private.can_act_on`'s key loop, `private.role_within`): every level in
 * `rolePerms` ≤ the caller's. One exception: personal_info_own is self-only (FR-63), so on
 * someone else it is covered by personal_info edit — HR keeps a self-service holder, while a
 * caller with no personal-info power (a password helpdesk) still does not.
 */
export function isWithin(rolePerms: Perms, callerPerms: Perms): boolean {
  return (Object.keys(rolePerms) as PermKey[]).every(
    (k) =>
      levelValue(rolePerms[k]) <= levelValue(callerPerms[k]) ||
      (k === 'personal_info_own' && can(callerPerms, 'personal_info'))
  );
}

export function fullPerms(): Perms {
  return Object.fromEntries(ALL_KEYS.map((k) => [k, highest(k)])) as Perms;
}

export function can(perms: Perms, key: PermKey, level: Level = 'edit'): boolean {
  return levelValue(perms[key]) >= levelValue(level);
}

/** The `app_perms` JWT claim, sanitised: unknown keys and impossible levels dropped. */
export function parsePermsClaim(raw: unknown): Perms | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const out: Perms = {};
  for (const [k, v] of Object.entries(raw as Record<string, unknown>)) {
    if ((ALL_KEYS as string[]).includes(k) && (v === 'read' || v === 'edit') && allows(k as PermKey, v)) {
      out[k as PermKey] = v;
    }
  }
  return out;
}
