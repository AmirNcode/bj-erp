import { describe, expect, it } from 'vitest';
import { managerForDepartment } from '@/lib/employees/departmentManager';

const departments = [
  { id: 'd-store', manager_id: 'm-store' },
  { id: 'd-none', manager_id: null },
  { id: 'd-self', manager_id: 'emp' },
];
const pickable = [{ id: 'm-store' }, { id: 'm-other' }];

describe('managerForDepartment', () => {
  it("fills in the department's manager, replacing the current pick", () => {
    expect(managerForDepartment(departments, 'd-store', pickable, null)).toBe('m-store');
    expect(managerForDepartment(departments, 'd-store', pickable, 'm-other')).toBe('m-store');
  });

  it('keeps the current pick when the department has no manager', () => {
    expect(managerForDepartment(departments, 'd-none', pickable, 'm-other')).toBe('m-other');
    expect(managerForDepartment(departments, '', pickable, 'm-other')).toBe('m-other');
  });

  it('keeps the current pick when the manager is not pickable (the employee themself)', () => {
    expect(managerForDepartment(departments, 'd-self', pickable, 'm-other')).toBe('m-other');
  });
});
