'use client';

import { PersonSearch } from '@/components/PersonSearch';
import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { createEmployee } from '@/lib/actions/employees';
import { allocateLeave, setEmployeeLeavePolicy } from '@/lib/actions/leave/balances';
import { daysToMinutes, type DaysHoursError } from '@/lib/leave/duration';
import { currentYearPeriod } from '@/lib/leave/allocations';
import { dateObjectToGregorian, type PickerDate } from '@/lib/leave/dateConvert';
import {
  buildEmployeeCode,
  isValidLoginCode,
  isValidPersonnelNo,
  normalizePersonnelNo,
} from '@/lib/employees/code';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Button } from '@/components/ui/button';
import { Card, CardContent } from '@/components/ui/card';
import { nativeSelectClass } from '@/lib/native-select';
import { managerForDepartment } from '@/lib/employees/departmentManager';
import { PersianDateField } from '@/components/PersianDateField';
import {
  AccrualPolicyFields,
  DaysHoursField,
  RoleCheckboxes,
  leaveAmountReader,
  leaveTypeSlug,
} from '../_components/EmployeeFormParts';
import type { RoleRow } from '@/lib/actions/roles-helpers';

type Department = { id: string; name_fa: string; name_en: string; manager_id: string | null };
type Manager = { id: string; full_name: string; employee_code: string };
type InitialLeaveType = {
  id: string;
  name_fa: string;
  name_en: string | null;
  default_annual_quota_days: number | null;
  default_accrual_minutes_per_month: number | null;
  default_annual_cap_minutes: number | null;
  default_carryover_cap_minutes: number;
};

/** This screen's copy. */
function useLabels() {
  const t = useTranslations('manage');
  return {
    personnelNo: t('employees.personnelNo'),
    jobTitle: t('employees.jobTitle'),
    codePreview: t('employees.codePreview'),
    loginCode: t('employees.loginCode'),
    loginCodeHint: t('employees.loginCodeHint'),
    invalidLoginCode: t('employees.loginCodeInvalid'),
    defaultQuotaHint: t('employees.defaultQuotaHint'),
    firstName: t('employees.firstName'),
    lastName: t('employees.lastName'),
    department: t('employees.department'),
    manager: t('employees.manager'),
    roles: t('employees.roles'),
    adminTransferHint: t('employees.adminTransferHint'),
    hireDate: t('employees.hireDate'),
    submit: t('employees.create'),
    cancel: t('employees.cancel'),
    done: t('employees.done'),
    tempPasswordLabel: t('employees.tempPasswordLabel'),
    tempPasswordHint: t('employees.tempPasswordHint'),
    errorLabel: t('employees.error'),
    selectDept: t('employees.selectDept'),
    selectMgr: t('employees.selectMgr'),
    noneOption: t('employees.none'),
    allocTitle: t('employees.allocTitle'),
    allocHint: t('employees.allocHint'),
    allocWarn: t('employees.allocWarn'),
    policyTitle: t('employees.policyTitle'),
    policyHint: t('employees.policyHint'),
    policyRate: t('employees.policyRate'),
    policyRateHint: t('employees.policyRateHint'),
    policyAnnualCap: t('employees.policyAnnualCap'),
    policyAnnualCapHint: t('employees.policyAnnualCapHint'),
    policyCarryCap: t('employees.policyCarryCap'),
    policyCarryCapHint: t('employees.policyCarryCapHint'),
    policyWarn: t('employees.policyWarn'),
  };
}

type Props = {
  /** Every role of the company (app_list_roles order). */
  allRoles: RoleRow[];
  /** The Employee role: the default selection. */
  employeeRoleId: string | null;
  /**
   * Roles the caller may give on creation (FR-55 D5, from employeeEditCapabilities
   * on a person who holds only Employee). Empty: no role checkboxes, and the new
   * person gets Employee only.
   */
  editableRoleIds: string[];
  /** FR-43: may set the opening leave balance and the accrual policy (leave_balances edit). */
  canManageLeave: boolean;
  /** Admin only (2026-11-02): a login code other than the personnel number. */
  canSetLoginCode: boolean;
  departments: Department[];
  managers: Manager[];
  leaveTypes: InitialLeaveType[];
  /** Company day length: the inputs are days + hours, the ledger stores minutes. */
  hoursPerDay: number;
  /** Gregorian start of the current Jalali month — the accrual start default. */
  accrualStartMonth: string;
  locale: string;
};

function defaultMinutesFor(type: InitialLeaveType, hoursPerDay: number) {
  return daysToMinutes(type.default_annual_quota_days ?? 0, hoursPerDay);
}

export function NewEmployeeForm({
  allRoles,
  employeeRoleId,
  editableRoleIds,
  canManageLeave,
  canSetLoginCode,
  departments,
  managers,
  leaveTypes,
  hoursPerDay,
  accrualStartMonth,
  locale,
}: Props) {
  const labels = useLabels();
  const router = useRouter();
  const tDuration = useTranslations('manage.employees.duration');
  const [pending, setPending] = useState(false);
  const [managerId, setManagerId] = useState<string | null>(null);
  const managerOptions = managers.map((m) => ({ id: m.id, name: m.full_name, personnelNo: m.employee_code }));
  const [error, setError] = useState<string | null>(null);
  const [amountErrors, setAmountErrors] = useState<Record<string, DaysHoursError>>({});
  // Errors the database attributes to one input (currently only the personnel
  // number) render beside that input instead of in the banner — a duplicate
  // personnel number used to arrive as a bare "unexpected error" at the top of
  // the page, naming neither the field nor the cause.
  const [fieldError, setFieldError] = useState<string | null>(null);
  const [loginCodeError, setLoginCodeError] = useState<string | null>(null);
  const [loginCode, setLoginCode] = useState('');
  const [allocationError, setAllocationError] = useState<string | null>(null);
  const [policyError, setPolicyError] = useState<string | null>(null);
  const [tempPassword, setTempPassword] = useState<string | null>(null);
  const [selectedRoleIds, setSelectedRoleIds] = useState<string[]>(
    employeeRoleId ? [employeeRoleId] : []
  );
  const canAssignRoles = editableRoleIds.length > 0;
  const [personnelNo, setPersonnelNo] = useState('');
  const [hireDate, setHireDate] = useState<PickerDate | null>(null);
  const [deptId, setDeptId] = useState('');

  // Since 20260730130002 the login code is the personnel number alone — the
  // department no longer feeds it, so the preview does not wait for one.
  const normalizedPno = normalizePersonnelNo(personnelNo);
  const codePreview =
    isValidPersonnelNo(normalizedPno, canSetLoginCode) && isValidLoginCode(normalizedPno)
      ? buildEmployeeCode(normalizedPno)
      : '—';

  async function handleSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    setError(null);
    setFieldError(null);
    setLoginCodeError(null);
    setAllocationError(null);
    setPolicyError(null);
    setPending(true);

    const fd = new FormData(e.currentTarget);
    // Leave amounts are checked before the employee is created, so a bad entry
    // cannot leave a half-set-up account behind.
    const amounts = leaveAmountReader(fd, hoursPerDay);
    const requestedAllocations = canManageLeave
      ? leaveTypes
          .map((type) => ({
            typeId: type.id,
            minutes: amounts.read(`alloc_${type.id}`, false),
          }))
          .filter((allocation) => allocation.minutes > 0)
      : [];
    const policyInputs = canManageLeave
      ? leaveTypes.map((type) => ({ leaveTypeId: type.id, ...amounts.policy(type.id) }))
      : [];
    setAmountErrors(amounts.errors);
    const customCode = canSetLoginCode ? loginCode.trim() : '';
    if (customCode && !isValidLoginCode(customCode)) {
      setPending(false);
      setLoginCodeError(labels.invalidLoginCode);
      return;
    }
    if (Object.keys(amounts.errors).length > 0) {
      setPending(false);
      setError(tDuration('invalid'));
      return;
    }

    const result = await createEmployee({
      personnel_no: normalizedPno,
      first_name: (fd.get('first_name') as string).trim(),
      last_name: (fd.get('last_name') as string).trim(),
      job_title: ((fd.get('job_title') as string) || '').trim() || undefined,
      department_id: (fd.get('department_id') as string) || undefined,
      manager_id: (fd.get('manager_id') as string) || undefined,
      roleIds: canAssignRoles ? selectedRoleIds : undefined,
      hire_date: hireDate ? dateObjectToGregorian(hireDate) : undefined,
      login_code: customCode || undefined,
    });

    if (!result.ok) {
      setPending(false);
      // Exactly one of the two is set, so the same failure is never reported
      // twice on the page.
      if (result.field === 'personnel_no') setFieldError(result.error);
      else if (result.field === 'login_code' && canSetLoginCode) setLoginCodeError(result.error);
      else setError(result.error);
      return;
    }

    if (requestedAllocations.length > 0) {
      const { start, end } = currentYearPeriod();
      for (const allocation of requestedAllocations) {
        const allocationResult = await allocateLeave({
          employeeId: result.userId,
          leaveTypeId: allocation.typeId,
          periodStart: start,
          periodEnd: end,
          minutes: allocation.minutes,
        });

        if (!allocationResult.ok) {
          setAllocationError(`${labels.allocWarn} ${allocationResult.error}`);
          break;
        }
      }
    }

    // Accrual policy per balance-affecting type. Separate from the opening
    // allocation above: that is a one-off starting position, this is the rule that
    // keeps adding to it every month.
    if (canManageLeave) {
      for (const policy of policyInputs) {
        const policyResult = await setEmployeeLeavePolicy({
          employeeId: result.userId,
          leaveTypeId: policy.leaveTypeId,
          accrualMinutesPerMonth: policy.rate,
          annualCapMinutes: policy.cap > 0 ? policy.cap : null,
          carryoverCapMinutes: policy.carry,
          accrualStartMonth,
        });

        if (!policyResult.ok) {
          setPolicyError(`${labels.policyWarn} ${policyResult.error}`);
          break;
        }
      }
    }

    setPending(false);
    setTempPassword(result.tempPassword);
  }

  if (tempPassword) {
    return (
      <Card className="border-2 border-success/30 bg-success-foreground">
        <CardContent className="space-y-4 pt-6">
          <h2 className="text-lg font-semibold text-success">{labels.tempPasswordLabel}</h2>
          <p
            data-testid="temp-password"
            className="rr-block font-mono text-2xl bg-background border border-success/20 rounded-lg px-4 py-3 select-all tracking-widest"
          >
            {tempPassword}
          </p>
          <p className="text-sm text-success">{labels.tempPasswordHint}</p>
          {allocationError && (
            <p
              role="alert"
              className="rounded-lg border border-warning/20 bg-warning-foreground px-4 py-3 text-sm text-warning"
            >
              {allocationError}
            </p>
          )}
          <a
            href={`/${locale}/manage/employees`}
            className="inline-block mt-4 bg-success text-success-foreground px-4 py-2 rounded-lg hover:opacity-90 transition-opacity"
            data-testid="done-link"
          >
            ✓ {labels.done}
          </a>
        </CardContent>
      </Card>
    );
  }

  return (
    <Card>
      <CardContent>
        <form onSubmit={handleSubmit} className="space-y-5">
          {error && (
            <p
              role="alert"
              data-testid="form-error"
              className="bg-destructive/10 border border-destructive/20 text-destructive px-4 py-3 rounded-lg text-sm"
            >
              {labels.errorLabel}: {error}
            </p>
          )}

          <div className="grid gap-5 sm:grid-cols-2">
            <div className="space-y-1.5">
              <Label htmlFor="first_name">{labels.firstName}</Label>
              <Input id="first_name" name="first_name" required />
            </div>
            <div className="space-y-1.5">
              <Label htmlFor="last_name">{labels.lastName}</Label>
              <Input id="last_name" name="last_name" required />
            </div>
          </div>

          <div className="space-y-1.5">
            <Label htmlFor="personnel_no">{labels.personnelNo}</Label>
            {/* Becomes the login code — digits only, LTR even in fa. The admin may type any
                text (2026-11-02: security staff are a subcontractor with no company number). */}
            <Input
              id="personnel_no"
              name="personnel_no"
              data-testid="personnel-no"
              required
              dir={canSetLoginCode ? 'auto' : 'ltr'}
              inputMode={canSetLoginCode ? 'text' : 'numeric'}
              maxLength={canSetLoginCode ? 64 : undefined}
              autoCapitalize="off"
              autoCorrect="off"
              aria-invalid={fieldError ? true : undefined}
              aria-describedby={fieldError ? 'personnel_no-error' : undefined}
              value={personnelNo}
              onChange={(e) => {
                setPersonnelNo(e.target.value);
                // Clear on edit: the message named a number the user is no
                // longer typing, so leaving it up contradicts the field.
                if (fieldError) setFieldError(null);
              }}
            />
            {fieldError && (
              <p
                id="personnel_no-error"
                role="alert"
                data-testid="personnel-no-error"
                className="text-sm text-destructive"
              >
                {fieldError}
              </p>
            )}
          </div>

          {/* Native <select> — must stay native for Playwright selectOption e2e */}
          <div className="space-y-1.5">
            <Label htmlFor="department_id">{labels.department}</Label>
            <select
              id="department_id"
              name="department_id"
              required
              className={nativeSelectClass}
              value={deptId}
              onChange={(e) => {
                setDeptId(e.target.value);
                setManagerId((cur) => managerForDepartment(departments, e.target.value, managerOptions, cur));
              }}
            >
              <option value="">{labels.selectDept}</option>
              {departments.map((d) => (
                <option key={d.id} value={d.id}>
                  {locale === 'fa' ? d.name_fa : d.name_en}
                </option>
              ))}
            </select>
          </div>

          <div className="space-y-1.5">
            <Label htmlFor="manager_id">{labels.manager}</Label>
            <PersonSearch
              id="manager_id"
              name="manager_id"
              people={managerOptions}
              value={managerId}
              onChange={setManagerId}
              testId="manager-search"
            />
          </div>

          <div className="space-y-1.5">
            <Label htmlFor="job_title">{labels.jobTitle}</Label>
            <Input id="job_title" name="job_title" data-testid="job-title" />
          </div>

          {canSetLoginCode ? (
            // Admin (2026-11-02): any login code; empty = the personnel number.
            <div className="space-y-1.5">
              <Label htmlFor="login_code">{labels.loginCode}</Label>
              <Input
                id="login_code"
                name="login_code"
                data-testid="login-code"
                dir="ltr"
                autoCapitalize="off"
                autoCorrect="off"
                spellCheck={false}
                maxLength={64}
                placeholder={codePreview === '—' ? undefined : codePreview}
                aria-invalid={loginCodeError ? true : undefined}
                aria-describedby={loginCodeError ? 'login_code-error' : 'login_code-hint'}
                value={loginCode}
                onChange={(e) => {
                  setLoginCode(e.target.value);
                  setLoginCodeError(null);
                }}
              />
              {loginCodeError ? (
                <p id="login_code-error" role="alert" className="text-sm text-destructive">
                  {loginCodeError}
                </p>
              ) : (
                <p id="login_code-hint" className="text-xs text-muted-foreground">
                  {labels.loginCodeHint}
                </p>
              )}
            </div>
          ) : (
            // Live preview of the generated login code (source of truth: DB).
            <div className="space-y-1.5">
              <span className="block text-sm font-medium leading-none">{labels.codePreview}</span>
              <p
                className="font-mono text-sm rounded-lg border border-border bg-secondary/40 px-3 py-2 select-all"
                dir="ltr"
                data-testid="code-preview"
              >
                {codePreview}
              </p>
            </div>
          )}

          {canAssignRoles && (
            <RoleCheckboxes
              label={labels.roles}
              roles={allRoles}
              selected={selectedRoleIds}
              onChange={setSelectedRoleIds}
              editable={editableRoleIds}
              adminHint={labels.adminTransferHint}
            />
          )}

          <div className="space-y-1.5">
            <Label htmlFor="hire_date">{labels.hireDate}</Label>
            <PersianDateField
              id="hire_date"
              testId="hire-date-picker"
              locale={locale}
              value={hireDate}
              onChange={setHireDate}
            />
          </div>

          {canManageLeave && leaveTypes.length > 0 && (
            <div
              className="space-y-3 rounded-lg border border-border bg-secondary/40 p-4"
              data-testid="alloc-section"
            >
              <div>
                <span className="block text-sm font-semibold">{labels.allocTitle}</span>
                <p className="mt-1 text-sm text-muted-foreground">{labels.allocHint}</p>
              </div>
              {leaveTypes.map((type) => {
                const slug = leaveTypeSlug(type);
                const label = locale === 'fa' ? type.name_fa : type.name_en ?? type.name_fa;
                const name = `alloc_${type.id}`;
                return (
                  <DaysHoursField
                    key={type.id}
                    name={name}
                    label={label}
                    minutes={defaultMinutesFor(type, hoursPerDay)}
                    hoursPerDay={hoursPerDay}
                    // A one-off credit (allocate_leave); a debt is set on the
                    // Edit form after creation.
                    allowNegative={false}
                    testId={`alloc-days-${slug}`}
                    hoursTestId={`alloc-hours-${slug}`}
                    error={amountErrors[name]}
                  />
                );
              })}
            </div>
          )}

          {canManageLeave && leaveTypes.length > 0 && (
            <div
              className="space-y-3 rounded-lg border border-border bg-secondary/40 p-4"
              data-testid="policy-section"
            >
              <div>
                <span className="block text-sm font-semibold">{labels.policyTitle}</span>
                <p className="mt-1 text-sm text-muted-foreground">{labels.policyHint}</p>
              </div>
              {leaveTypes.map((type) => {
                const slug = leaveTypeSlug(type);
                const label = locale === 'fa' ? type.name_fa : type.name_en ?? type.name_fa;
                return (
                  <AccrualPolicyFields
                    key={`policy-${type.id}`}
                    leaveTypeId={type.id}
                    slug={slug}
                    legend={label}
                    defaults={{
                      rate: type.default_accrual_minutes_per_month ?? 0,
                      cap: type.default_annual_cap_minutes ?? 0,
                      carry: type.default_carryover_cap_minutes,
                    }}
                    hoursPerDay={hoursPerDay}
                    errors={amountErrors}
                    labels={labels}
                  />
                );
              })}
              {policyError && (
                <p role="alert" className="text-sm text-destructive" data-testid="policy-error">
                  {policyError}
                </p>
              )}
            </div>
          )}

          {/* Managers get the leave-type default quotas applied in-database by
              app_create_employee, with no allocation fields here. Since FR-43 hr
              fills those fields in, so this hint would contradict what they typed. */}
          {!canManageLeave && (
            <p className="text-sm text-muted-foreground rounded-lg border border-border bg-secondary/40 px-3 py-2" data-testid="default-quota-hint">
              {labels.defaultQuotaHint}
            </p>
          )}

          <div className="flex gap-3 pt-2">
            <Button pending={pending} type="submit" disabled={pending}>
              {pending ? '...' : labels.submit}
            </Button>
            <Button
              type="button"
              variant="outline"
              onClick={() => router.push(`/${locale}/manage/employees`)}
            >
              {labels.cancel}
            </Button>
          </div>
        </form>
      </CardContent>
    </Card>
  );
}
