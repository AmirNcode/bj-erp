'use client';

import { PersonSearch } from '@/components/PersonSearch';
import { Tabs } from 'radix-ui';
import { tabClass, tabListClass } from '@/lib/ui/tabs';
import { PersonalInfoFields, usePersonalInfoEditor } from '@/components/personal-info/PersonalInfoForm';
import type { PersonalInfoValues } from '@/lib/personal-info/fields';
import { CopyPassword } from './CopyPassword';
import { useState, type ReactNode } from 'react';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { updateEmployee, setRoles, setActive, resetPassword, signOutEverywhere } from '@/lib/actions/employees';
import type { PasswordSmsResult } from '@/lib/admin/types';
import { setLeaveBalance, setEmployeeLeavePolicy } from '@/lib/actions/leave/balances';
import type { LeavePolicyRow } from '@/lib/actions/leave/balances';
import type { BalanceItem } from '@/lib/leave/balances';
import type { QuickAddRow } from '@/lib/leave/balanceBreakdown';
import { formatDuration } from '@/lib/leave/duration';
import { durationLabelsFrom } from '@/lib/leave/durationLabels';
import { ChevronDown } from 'lucide-react';
import { BalanceQuickAdd } from './BalanceQuickAdd';
import { ConvertNegativeForm } from './ConvertNegativeForm';
import { PendingBalanceWarning } from './PendingBalanceWarning';
import { BalanceHistory } from './BalanceHistory';
import { BalanceBreakdownLines } from './BalanceBreakdownLines';
import { balanceAdjustments } from '@/lib/leave/allocations';
import type { DaysHoursError } from '@/lib/leave/duration';
import { editFormView, type EditCapabilities } from '@/lib/employees/editCapabilities';
import type { RoleRow } from '@/lib/actions/roles-helpers';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Button } from '@/components/ui/button';
import { Card } from '@/components/ui/card';
import { FormSection, FORM_SECTION_END_COL } from '@/components/FormSection';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
  AlertDialogTrigger,
} from '@/components/ui/alert-dialog';
import { nativeSelectClass } from '@/lib/native-select';
import { managerForDepartment } from '@/lib/employees/departmentManager';
import { PersianDateField } from '@/components/PersianDateField';
import {
  AccrualPolicyFields,
  DaysHoursField,
  RoleCheckboxes,
  leaveAmountReader,
  leaveTypeSlug,
  type PolicyMinutes,
} from '../_components/EmployeeFormParts';
import {
  dateObjectToGregorian,
  gregorianToPersianDateObject,
  type PickerDate,
} from '@/lib/leave/dateConvert';

type Department = { id: string; name_fa: string; name_en: string; manager_id: string | null };
type Manager = { id: string; full_name: string; employee_code: string };
type Profile = {
  id: string;
  employee_code: string;
  full_name: string;
  first_name: string;
  last_name: string | null;
  department_id: string | null;
  manager_id: string | null;
  hire_date: string | null;
  job_title: string | null;
  active: boolean;
  language_pref: string;
};

/** This screen's copy. */
function useLabels() {
  const t = useTranslations('manage');
  const tTeam = useTranslations('team');
  return {
    code: t('employees.code'),
    firstName: t('employees.firstName'),
    lastName: t('employees.lastName'),
    department: t('employees.department'),
    manager: t('employees.manager'),
    roles: t('employees.roles'),
    adminTransferHint: t('employees.adminTransferHint'),
    hireDate: t('employees.hireDate'),
    jobTitle: t('employees.jobTitle'),
    jobSection: t('employees.jobSection'),
    save: t('employees.save'),
    cancel: t('employees.cancel'),
    resetPwd: t('employees.resetPwd'),
    activate: t('employees.activate'),
    deactivate: t('employees.deactivate'),
    deactivateConfirmTitle: t('employees.deactivateConfirmTitle'),
    deactivateConfirmBody: t.raw('employees.deactivateConfirmBody') as string,
    tempPasswordLabel: t('employees.tempPasswordLabel'),
    tempPasswordHint: t('employees.tempPasswordHint'),
    textPassword: t('employees.textPassword'),
    smsQueued: t('employees.smsQueued'),
    smsSkipped: t('employees.smsSkipped'),
    smsOff: t('employees.smsOff'),
    smsFailed: t('employees.smsFailed'),
    errorLabel: t('employees.error'),
    selectDept: t('employees.selectDept'),
    selectMgr: t('employees.selectMgr'),
    noneOption: t('employees.none'),
    saved: t('employees.saved'),
    managerNote: tTeam('managerNote'),
    balancesTitle: t('employees.balancesTitle'),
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
  photo: ReactNode;
  personalInfo: PersonalInfoValues | null;
  specialLeave: ReactNode;
  employee: Profile;
  /** Every role of the company (app_list_roles order). */
  allRoles: RoleRow[];
  /** The employee's current role ids. */
  targetRoleIds: string[];
  /**
   * What this caller may change on this employee (FR-51), from
   * employeeEditCapabilities. The database enforces the same rules; a section
   * the caller cannot save renders read-only, or not at all.
   */
  caps: EditCapabilities;
  /**
   * The caller holds people read. Without it they are a manager on the
   * reporting-line path and see only name and hire date (editFormView).
   */
  showOrg: boolean;
  departments: Department[];
  managers: Manager[];
  balances: BalanceItem[];
  /** FR-85: quick adds, for the breakdown under each balance. */
  quickAdds: QuickAddRow[];
  /** Pending requests per leave type id (FR-92 warning on balance edits). */
  pendingCounts: Record<string, { count: number; minutes: number }>;
  /** Company day length: the inputs below are days + hours, the ledger is minutes. */
  hoursPerDay: number;
  /**
   * Existing accrual policies; absent types fall back to the leave-type default.
   * null = the caller may not read them (FR-74 direct manager): the policy card is hidden.
   */
  policies: LeavePolicyRow[] | null;
  typeDefaults: {
    id: string;
    default_accrual_minutes_per_month: number | null;
    default_annual_cap_minutes: number | null;
    default_carryover_cap_minutes: number;
  }[];
  /** Gregorian start of the current Jalali month — used for new policy rows. */
  accrualStartMonth: string;
  locale: string;
};

export function EditEmployeeForm({
  employee,
  photo,
  personalInfo,
  specialLeave,
  allRoles,
  targetRoleIds,
  caps,
  showOrg,
  departments,
  managers,
  balances,
  quickAdds,
  pendingCounts,
  hoursPerDay,
  policies,
  typeDefaults,
  accrualStartMonth,
  locale,
}: Props) {
  const [tab, setTab] = useState('personal');
  const tPhoto = useTranslations('profile.photo');
  const personalEditor = usePersonalInfoEditor(employee.id, personalInfo);
  const canSaveInfo = personalInfo !== null && caps.personalInfo === 'edit';
  const labels = useLabels();
  const router = useRouter();
  const tDuration = useTranslations('manage.employees.duration');
  const tLeave = useTranslations('leave');
  const [openSections, setOpenSections] = useState({ balances: false, policy: false });
  const t = useTranslations('manage.employees');
  const canManageLeave = caps.leave;
  const view = editFormView(caps, { showOrg });
  // Shown with leave_balances read; saved only with edit on a target the caller
  // may act on (the database refuses the rest).
  const canSaveLeave = caps.leaveEdit;
  // FR-92: the annual type, whose negative balance can be converted to unpaid.
  const annual = balances.find((b) => b.managerOverdraft);
  const [pending, setPending] = useState(false);
  const [managerId, setManagerId] = useState<string | null>(employee.manager_id ?? null);
  const managerOptions = managers.map((m) => ({ id: m.id, name: m.full_name, personnelNo: m.employee_code }));
  const [error, setError] = useState<string | null>(null);
  const [amountErrors, setAmountErrors] = useState<Record<string, DaysHoursError>>({});
  const [success, setSuccess] = useState(false);
  const [newTempPassword, setNewTempPassword] = useState<string | null>(null);
  const [textPassword, setTextPassword] = useState(false);
  const [passwordSms, setPasswordSms] = useState<PasswordSmsResult>(null);
  const [signedOut, setSignedOut] = useState<number | null>(null);
  const [selectedRoleIds, setSelectedRoleIds] = useState<string[]>(targetRoleIds);
  const [hireDate, setHireDate] = useState<PickerDate | null>(() =>
    employee.hire_date ? gregorianToPersianDateObject(employee.hire_date, locale) : null
  );
  // The current policy in minutes, falling back to the leave-type default. A
  // null cap ("no cap") shows as 0, which the save turns back into null.
  const policyMinutesFor = (leaveTypeId: string): PolicyMinutes & { startMonth: string } => {
    const existing = policies?.find((p) => p.leaveTypeId === leaveTypeId);
    const fallback = typeDefaults.find((t) => t.id === leaveTypeId);
    return {
      rate: existing?.accrualMinutesPerMonth ?? fallback?.default_accrual_minutes_per_month ?? 0,
      cap: existing?.annualCapMinutes ?? fallback?.default_annual_cap_minutes ?? 0,
      carry: existing?.carryoverCapMinutes ?? fallback?.default_carryover_cap_minutes ?? 0,
      startMonth: existing?.accrualStartMonth ?? accrualStartMonth,
    };
  };

  async function savePersonal(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    setError(null);
    setSuccess(false);
    setPending(true);

    const fd = new FormData(e.currentTarget);

    if (canSaveInfo && personalEditor.dirty) {
      const problem = personalEditor.validate();
      if (problem) {
        setError(problem);
        setPending(false);
        return;
      }
    }
    const nameFields = {
      first_name: ((fd.get('first_name') as string) ?? '').trim(),
      // FR-83: may stay blank; a blank is the marker that the name still needs splitting.
      last_name: ((fd.get('last_name') as string) ?? '').trim() || null,
    };
    if (caps.name && !caps.profile) {
      // A people edit holder on their own record: the name is all they may change.
      const result = await updateEmployee(employee.id, nameFields);
      if (!result.ok) {
        setPending(false);
        setError(result.error);
        return;
      }
    }
    if (caps.profile) {
      const result = await updateEmployee(employee.id, {
        ...nameFields,
        hire_date: hireDate ? dateObjectToGregorian(hireDate) : null,
        ...(caps.org
          ? {
              department_id: (fd.get('department_id') as string) || null,
              manager_id: (fd.get('manager_id') as string) || null,
              job_title: ((fd.get('job_title') as string) ?? '').trim() || null,
            }
          : {}),
      });

      if (!result.ok) {
        setPending(false);
        setError(result.error);
        return;
      }
    }

    // Roles (FR-55 D5): only the boxes in caps.editableRoleIds are enabled, and
    // app_set_user_role_ids refuses anything else. Written only when the set
    // changed, so a plain save adds no audit row.
    const rolesChanged =
      [...selectedRoleIds].sort().join(',') !== [...targetRoleIds].sort().join(',');
    if (caps.editableRoleIds.length > 0 && rolesChanged) {
      const rolesResult = await setRoles(employee.id, selectedRoleIds);
      if (!rolesResult.ok) {
        setPending(false);
        setError(rolesResult.error);
        return;
      }
    }

    if (canSaveInfo && personalEditor.dirty) {
      const problem = await personalEditor.save();
      if (problem) {
        setError(problem);
        setPending(false);
        return;
      }
      router.refresh();
    }
    setPending(false);
    setSuccess(true);
  }

  async function saveLeave(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (!canSaveLeave) return;
    setError(null);
    setSuccess(false);
    setPending(true);

    const fd = new FormData(e.currentTarget);

    const amounts = leaveAmountReader(fd, hoursPerDay);
    const targets = balances.map((balance) => ({
      leaveTypeId: balance.leaveTypeId,
      target: amounts.read(`balance_${balance.leaveTypeId}`, true),
    }));
    const policyInputs = policies !== null
      ? balances.map((balance) => ({
          leaveTypeId: balance.leaveTypeId,
          ...amounts.policy(balance.leaveTypeId),
        }))
      : [];
    setAmountErrors(amounts.errors);
    if (Object.keys(amounts.errors).length > 0) {
      // FR-85: never leave an error inside a closed section.
      const keys = Object.keys(amounts.errors);
      setOpenSections((open) => ({
        balances: open.balances || keys.some((k) => k.startsWith('balance_')),
        policy: open.policy || keys.some((k) => !k.startsWith('balance_')),
      }));
      setPending(false);
      setError(tDuration('invalid'));
      return;
    }

    const changes = balanceAdjustments(
      balances.map((balance) => ({
        leaveTypeId: balance.leaveTypeId,
        balance: balance.balanceMinutes,
      })),
      targets
    );

    for (const change of changes) {
      const balanceResult = await setLeaveBalance(employee.id, change.leaveTypeId, change.target);
      if (!balanceResult.ok) {
        setPending(false);
        setError(balanceResult.error);
        return;
      }
    }

    // Accrual policy per balance-affecting type, already in minutes.
    for (const policy of policyInputs) {
      const policyResult = await setEmployeeLeavePolicy({
        employeeId: employee.id,
        leaveTypeId: policy.leaveTypeId,
        accrualMinutesPerMonth: policy.rate,
        annualCapMinutes: policy.cap > 0 ? policy.cap : null,
        carryoverCapMinutes: policy.carry,
        accrualStartMonth: policyMinutesFor(policy.leaveTypeId).startMonth,
      });

      if (!policyResult.ok) {
        setPending(false);
        setError(`${labels.policyWarn} ${policyResult.error}`);
        return;
      }
    }

    setPending(false);
    setSuccess(true);
  }

  async function handleResetPassword() {
    setError(null);
    setNewTempPassword(null);
    setPasswordSms(null);
    setPending(true);
    const result = await resetPassword(employee.id, { textIt: textPassword });
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setNewTempPassword(result.tempPassword);
    setPasswordSms(result.sms);
  }

  async function handleSignOutEverywhere() {
    setError(null);
    setSignedOut(null);
    setPending(true);
    const result = await signOutEverywhere(employee.id);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setSignedOut(result.count);
  }

  async function handleToggleActive() {
    setError(null);
    setPending(true);
    const result = await setActive(employee.id, !employee.active);
    setPending(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    router.refresh();
  }

  function saveButtons(editable: boolean, testId: string) {
    return (
      <div className={`flex items-center justify-end gap-3 pt-4 ${FORM_SECTION_END_COL}`}>
        {editable && (
          <Button pending={pending} type="submit" disabled={pending} data-testid={testId}>
            {pending ? '...' : labels.save}
          </Button>
        )}
        <Button type="button" variant="outline" onClick={() => router.push(`/${locale}/manage/employees`)}>
          {labels.cancel}
        </Button>
      </div>
    );
  }

  return (
    <Tabs.Root value={tab} dir={locale === 'fa' ? 'rtl' : 'ltr'} onValueChange={(value) => {
      setTab(value);
      setError(null);
      setSuccess(false);
    }} className="space-y-5">
      <Tabs.List className={tabListClass} aria-label={t('editTitle')}>
        {[
          { id: 'personal', label: t('personalTab'), visible: true },
          { id: 'leave', label: t('timeOffDetails'), visible: (canManageLeave && balances.length > 0) || !!specialLeave },
          { id: 'account', label: t('accountActions'), visible: caps.org || caps.signOutEverywhere || (caps.resetPassword && employee.active) },
        ].filter((item) => item.visible).map((item) => (
          <Tabs.Trigger key={item.id} value={item.id} className={tabClass(item.id === tab)} disabled={pending} data-testid={`employee-tab-${item.id}`}>
            {item.label}
          </Tabs.Trigger>
        ))}
      </Tabs.List>
      {view.note && (view.note !== 'manager' || labels.managerNote) && (
        <p
          className="bg-secondary text-secondary-foreground border border-border px-4 py-3 rounded-lg text-sm"
          data-testid="edit-scope-note"
        >
          {view.note === 'manager'
            ? labels.managerNote
            : t(view.note === 'readOnly' ? 'readOnlyNote' : view.note)}
        </p>
      )}
      {error && (
        <p
          role="alert"
          data-testid="edit-error"
          className="bg-destructive/10 border border-destructive/20 text-destructive px-4 py-3 rounded-lg text-sm"
        >
          {labels.errorLabel}: {error}
        </p>
      )}
      {success && (
        <p
          role="status"
          data-testid="edit-success"
          className="bg-success-foreground border border-success/20 text-success px-4 py-3 rounded-lg text-sm"
        >
          {labels.saved}
        </p>
      )}
      <Tabs.Content value="personal" forceMount hidden={tab !== 'personal'}>
        {photo && <FormSection title={tPhoto('title')}>{photo}</FormSection>}
        <form onSubmit={savePersonal}>
          <FormSection title={labels.jobSection}>
            <Card className="p-4">
              <div className="flex flex-wrap gap-x-4 gap-y-4">
                <div className={`space-y-1.5 ${FIELD_W.name}`}>
                  <Label htmlFor="first_name">{labels.firstName}</Label>
                  <Input
                    id="first_name"
                    name="first_name"
                    required
                    defaultValue={employee.first_name}
                    // Read-only for a caller who cannot save it: an editable box
                    // whose value is silently discarded is worse than a disabled one.
                    disabled={!caps.name}
                  />
                </div>
                <div className={`space-y-1.5 ${FIELD_W.name}`}>
                  <Label htmlFor="last_name">{labels.lastName}</Label>
                  <Input
                    id="last_name"
                    name="last_name"
                    defaultValue={employee.last_name ?? ''}
                    disabled={!caps.name}
                  />
                </div>
                <div className={`space-y-1.5 ${FIELD_W.date}`}>
                  <Label htmlFor="hire_date">{labels.hireDate}</Label>
                  <PersianDateField
                    id="hire_date"
                    testId="hire-date-picker"
                    locale={locale}
                    value={hireDate}
                    onChange={setHireDate}
                    disabled={!caps.profile}
                  />
                </div>

                {/* Department, manager and title: people edit on a target the caller
                    may act on (FR-51, FR-55 D3/D4). Read-only on a locked target (the
                    admin, yourself, someone above you); a manager without people read
                    does not see them. */}
                {view.orgBlock && (
                  <>
                    <div className={`space-y-1.5 ${FIELD_W.name}`}>
                      <Label htmlFor="job_title">{labels.jobTitle}</Label>
                      <Input
                        id="job_title"
                        name="job_title"
                        defaultValue={employee.job_title ?? ''}
                        disabled={!caps.org}
                        data-testid="job-title"
                      />
                    </div>

                    {/* Native <select> — must stay native for Playwright selectOption e2e */}
                    <div className={`space-y-1.5 ${FIELD_W.shortSelect}`}>
                      <Label htmlFor="department_id">{labels.department}</Label>
                      <select
                        id="department_id"
                        name="department_id"
                        defaultValue={employee.department_id ?? ''}
                        onChange={(e) =>
                          setManagerId((cur) => managerForDepartment(departments, e.target.value, managerOptions, cur))
                        }
                        disabled={!caps.org}
                        className={nativeSelectClass}
                      >
                        <option value="">{labels.selectDept}</option>
                        {departments.map((d) => (
                          <option key={d.id} value={d.id}>
                            {locale === 'fa' ? d.name_fa : d.name_en}
                          </option>
                        ))}
                      </select>
                    </div>

                    <div className={`space-y-1.5 ${FIELD_W.name}`}>
                      <Label htmlFor="manager_id">{labels.manager}</Label>
                      <PersonSearch
                        id="manager_id"
                        name="manager_id"
                        people={managerOptions}
                        value={managerId}
                        onChange={setManagerId}
                        disabled={!caps.org}
                        testId="manager-search"
                      />
                    </div>
                  </>
                )}
              </div>
            </Card>
          </FormSection>

          {/* Roles: shown with the org fields, and to a role assigner who
              cannot edit them (role_assign needs only people read). */}
          {view.rolesBlock && (
            <FormSection title={labels.roles}>
              <Card className="p-4">
                <RoleCheckboxes
                  label={labels.roles}
                  hideLabel
                  roles={allRoles}
                  selected={selectedRoleIds}
                  onChange={setSelectedRoleIds}
                  editable={caps.editableRoleIds}
                  adminHint={labels.adminTransferHint}
                />
              </Card>
            </FormSection>
          )}
          {personalInfo && (
            <div data-testid="employee-personal-info">
              <PersonalInfoFields editor={personalEditor} readOnly={!canSaveInfo}
                readOnlyReason={caps.lockedReason === 'self' ? 'self' : 'admin'} />
            </div>
          )}
          {saveButtons(caps.profile || caps.name || caps.org || caps.editableRoleIds.length > 0 || canSaveInfo, 'edit-save')}
        </form>
      </Tabs.Content>

      <Tabs.Content value="leave" forceMount hidden={tab !== 'leave'} >
        {canManageLeave && balances.length > 0 && (
          <form onSubmit={saveLeave}>
            <fieldset disabled={!canSaveLeave}>

                  {/* FR-85: quick add and history. */}
                  {balances.length > 0 && (
                    <FormSection title={t('quickAdd.title')}>
                    <Card className="p-4">
                    <div className="space-y-3" data-testid="quick-add-section">
                      {canSaveLeave && (
                        <BalanceQuickAdd
                          employeeId={employee.id}
                          balances={balances}
                          hoursPerDay={hoursPerDay}
                          pendingCounts={pendingCounts}
                        />
                      )}
                      {canSaveLeave && annual && annual.balanceMinutes < 0 && (
                        <ConvertNegativeForm
                          employeeId={employee.id}
                          balanceMinutes={annual.balanceMinutes}
                          hoursPerDay={hoursPerDay}
                          pendingCount={pendingCounts[annual.leaveTypeId]?.count ?? 0}
                          typeName={locale === 'fa' ? annual.name_fa : annual.name_en ?? annual.name_fa}
                        />
                      )}
                      <BalanceHistory employeeId={employee.id} balances={balances} hoursPerDay={hoursPerDay} />
                    </div>
                    </Card>
                    </FormSection>
                  )}

                  {/* Collapsed with <details> so the closed fields stay in the DOM: the
                      form reads them from FormData on Save. An invalid field opens its
                      section, since the browser cannot focus a hidden input. */}
                  {balances.length > 0 && (
                    <FormSection title={labels.balancesTitle}>
                    <Card className="p-4">
                    <details
                      className="group"
                      data-testid="balances-section"
                      open={openSections.balances}
                      onToggle={(e) => {
                        const open = e.currentTarget.open;
                        setOpenSections((s) => ({ ...s, balances: open }));
                      }}
                      onInvalidCapture={() => setOpenSections((s) => ({ ...s, balances: true }))}
                    >
                      <summary className="flex cursor-pointer list-none items-start gap-2">
                        <ChevronDown aria-hidden="true" className="mt-0.5 size-4 shrink-0 transition-transform group-open:rotate-180" />
                        <span className="min-w-0 flex-1">
                          <span className="sr-only">{labels.balancesTitle}</span>
                          {balances.map((balance) => (
                            <span
                              key={balance.leaveTypeId}
                              className="block text-xs text-muted-foreground"
                              data-testid={`balance-total-${leaveTypeSlug(balance)}`}
                            >
                              {locale === 'fa' ? balance.name_fa : balance.name_en ?? balance.name_fa}:{' '}
                              {formatDuration(balance.balanceMinutes, hoursPerDay, locale, durationLabelsFrom(tLeave))}
                            </span>
                          ))}
                        </span>
                      </summary>
                      <div className="mt-3 space-y-3">
                        {balances.map((balance) => {
                          const slug = leaveTypeSlug(balance);
                          const label =
                            locale === 'fa'
                              ? balance.name_fa
                              : balance.name_en ?? balance.name_fa;
                          const name = `balance_${balance.leaveTypeId}`;
                          return (
                            <div key={balance.leaveTypeId} className="space-y-1.5">
                              <PendingBalanceWarning
                                count={pendingCounts[balance.leaveTypeId]?.count ?? 0}
                                typeName={label}
                              />
                              <DaysHoursField
                                // The inputs are uncontrolled: a quick add must remount them,
                                // or the next Save writes the old balance back over it.
                                key={`${balance.leaveTypeId}-${balance.balanceMinutes}`}
                                name={name}
                                label={label}
                                minutes={balance.balanceMinutes}
                                hoursPerDay={hoursPerDay}
                                // FR-48: a balance may be negative (leave taken in
                                // advance); the database bounds it at -366 days.
                                allowNegative
                                testId={`balance-days-${slug}`}
                                hoursTestId={`balance-hours-${slug}`}
                                leaveTypeId={balance.leaveTypeId}
                                error={amountErrors[name]}
                              />
                              <BalanceBreakdownLines
                                balanceMinutes={balance.balanceMinutes}
                                leaveTypeId={balance.leaveTypeId}
                                quickAdds={quickAdds}
                                hoursPerDay={hoursPerDay}
                                testId={`balance-breakdown-${slug}`}
                              />
                            </div>
                          );
                        })}
                      </div>
                    </details>
                    </Card>
                    </FormSection>
                  )}

                  {balances.length > 0 && policies !== null && (
                    <FormSection title={labels.policyTitle} description={labels.policyHint}>
                    <Card className="p-4">
                    <details
                      className="group"
                      data-testid="policy-section"
                      open={openSections.policy}
                      onToggle={(e) => {
                        const open = e.currentTarget.open;
                        setOpenSections((s) => ({ ...s, policy: open }));
                      }}
                      onInvalidCapture={() => setOpenSections((s) => ({ ...s, policy: true }))}
                    >
                      <summary className="flex cursor-pointer list-none items-center gap-2">
                        <ChevronDown aria-hidden="true" className="size-4 shrink-0 transition-transform group-open:rotate-180" />
                        <span className="sr-only">{labels.policyTitle}</span>
                      </summary>
                      <div className="mt-3 space-y-3">
                        {balances.map((balance) => {
                          const slug = leaveTypeSlug(balance);
                          const label =
                            locale === 'fa'
                              ? balance.name_fa
                              : balance.name_en ?? balance.name_fa;
                          return (
                            <AccrualPolicyFields
                              key={`policy-${balance.leaveTypeId}`}
                              leaveTypeId={balance.leaveTypeId}
                              slug={slug}
                              legend={label}
                              defaults={policyMinutesFor(balance.leaveTypeId)}
                              hoursPerDay={hoursPerDay}
                              errors={amountErrors}
                              labels={labels}
                            />
                          );
                        })}
                      </div>
                    </details>
                    </Card>
                    </FormSection>
                  )}
            </fieldset>
            {saveButtons(canSaveLeave, 'leave-save')}
          </form>
        )}
        {specialLeave}
      </Tabs.Content>
      <Tabs.Content value="account">
        <FormSection title={t('accountActions')}>
        <div className="space-y-4">
        {newTempPassword && (
          <Card className="border-2 border-success/30 bg-success-foreground p-4">
            <div className="space-y-2">
              <p className="text-sm font-semibold text-success">{labels.tempPasswordLabel}</p>
              <CopyPassword key={newTempPassword} password={newTempPassword} />
              <p className="text-xs text-success">{labels.tempPasswordHint}</p>
              {passwordSms && (
                <p className="text-xs text-muted-foreground" data-testid="reset-password-sms">
                  {{ queued: labels.smsQueued, skipped: labels.smsSkipped, off: labels.smsOff, failed: labels.smsFailed }[passwordSms]}
                </p>
              )}
            </div>
          </Card>
        )}

        {(caps.resetPassword || caps.org) && (
          <Card className="p-4">
            <div className="flex flex-wrap gap-3">
              {caps.resetPassword && (employee.active || caps.signOutEverywhere) && (
                <div className="flex flex-wrap items-center gap-3">
                  <Button pending={pending}
                    variant="outline"
                    size="sm"
                    onClick={handleResetPassword}
                    disabled={pending}
                    data-testid="reset-password"
                    className="border-orange-300 text-orange-700 hover:bg-orange-50"
                  >
                    {labels.resetPwd}
                  </Button>
                  {/* FR-78: optional text of the new password (admin panel › SMS decides if it goes out). */}
                  {caps.signOutEverywhere && <label className="flex items-center gap-2 text-xs text-muted-foreground">
                    <input
                      type="checkbox"
                      checked={textPassword}
                      onChange={(e) => setTextPassword(e.target.checked)}
                      disabled={pending}
                      className="size-4 accent-primary"
                      data-testid="reset-password-text-it"
                    />
                    {labels.textPassword}
                  </label>}
                </div>
              )}
              {caps.signOutEverywhere && (
                <div className="flex flex-wrap items-center gap-3">
                  <Button pending={pending} variant="outline" size="sm" onClick={handleSignOutEverywhere} disabled={pending}
                    data-testid="sign-out-everywhere">
                    {t('signOutEverywhere')}
                  </Button>
                  {signedOut !== null && (
                    <span role="status" className="text-xs text-muted-foreground" data-testid="signed-out-count">
                      {t('signedOutDevices', { count: signedOut })}
                    </span>
                  )}
                </div>
              )}
              {!caps.org ? null : employee.active ? (
                // Deactivating locks the person out at once, so it asks first.
                <AlertDialog>
                  <AlertDialogTrigger asChild>
                    <Button
                      variant="outline"
                      size="sm"
                      disabled={pending}
                      className="border-destructive/30 text-destructive hover:bg-destructive/10"
                      data-testid="employee-deactivate"
                    >
                      {labels.deactivate}
                    </Button>
                  </AlertDialogTrigger>
                  <AlertDialogContent size="sm">
                    <AlertDialogHeader>
                      <AlertDialogTitle>{labels.deactivateConfirmTitle}</AlertDialogTitle>
                      <AlertDialogDescription>
                        {labels.deactivateConfirmBody.replace('{name}', employee.full_name)}
                      </AlertDialogDescription>
                    </AlertDialogHeader>
                    <AlertDialogFooter>
                      <AlertDialogCancel data-testid="employee-deactivate-cancel">{labels.cancel}</AlertDialogCancel>
                      <AlertDialogAction
                        variant="destructive"
                        onClick={handleToggleActive}
                        data-testid="employee-deactivate-confirm"
                      >
                        {labels.deactivate}
                      </AlertDialogAction>
                    </AlertDialogFooter>
                  </AlertDialogContent>
                </AlertDialog>
              ) : (
                <Button pending={pending}
                  variant="outline"
                  size="sm"
                  onClick={handleToggleActive}
                  disabled={pending}
                  className="border-success/30 text-success hover:bg-success-foreground"
                  data-testid="employee-activate"
                >
                  {labels.activate}
                </Button>
              )}
            </div>
          </Card>
        )}
        </div>
        </FormSection>
      </Tabs.Content>
    </Tabs.Root>
  );
}
