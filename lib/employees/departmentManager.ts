/**
 * Employee forms: picking a department fills in its manager (owner, 2026-12-14).
 * The person filling the form may still pick someone else afterwards.
 *
 * Returns the manager to show after the department changes:
 *  - the department's manager, when that person is in the manager picker
 *    (the edit page leaves out the employee themself and inactive people);
 *  - otherwise the current pick, unchanged (no manager set on the department,
 *    or the employee is that department's own manager).
 */
export function managerForDepartment(
  departments: ReadonlyArray<{ id: string; manager_id: string | null }>,
  departmentId: string,
  pickable: ReadonlyArray<{ id: string }>,
  current: string | null
): string | null {
  const managerId = departments.find((d) => d.id === departmentId)?.manager_id ?? null;
  if (!managerId) return current;
  return pickable.some((p) => p.id === managerId) ? managerId : current;
}
