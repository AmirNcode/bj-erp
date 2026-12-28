/**
 * Maps raw Postgres/PostgREST error messages (stable English strings raised by
 * our SECURITY DEFINER functions, plus constraint violations) to localized
 * fa/en user-facing messages. Server-only — call from server actions.
 *
 * Unknown errors are logged server-side and replaced with a generic message so
 * internals never leak to the UI. If translation itself fails (no request
 * locale), the raw message is returned as a last resort.
 */

import { getTranslations } from 'next-intl/server';

/**
 * Form fields an error can be attached to, so the UI renders it beside the
 * offending input instead of in the page-level banner.
 *
 * The mapping lives on the RULE, not at the call site: this module is the one
 * place that knows which raw database message means which field, so a future
 * action raising the same message gets the same placement for free.
 */
export type ErrorField = 'personnel_no' | 'login_code' | 'role_name' | 'password';

/** The shape every failing server action returns. `field` is optional. */
export type DbErrorResult = { ok: false; error: string; field?: ErrorField };

type Rule = {
  re: RegExp;
  key: string;
  params?: (m: RegExpMatchArray) => Record<string, string | number>;
  field?: ErrorField;
};

const RULES: Rule[] = [
  // FR-106 user feedback. 'failed' stands in for a database error whose text must not be logged.
  { re: /^feedback: invalid input$/, key: 'feedbackInvalid' },
  { re: /^feedback: daily limit$/, key: 'feedbackDailyLimit' },
  { re: /^feedback: storage full$/, key: 'feedbackStorageFull' },
  { re: /^feedback: not allowed$/, key: 'notAllowed' },
  { re: /^feedback: gone$/, key: 'feedbackGone' },
  { re: /^feedback: failed$/, key: 'unexpected' },
  // FR-94 ERP › Sales: every app_sales_* / app_project_* function raises 'sales: …'.
  { re: /^sales: not allowed$/, key: 'notAllowed' },
  { re: /^sales: not found$/, key: 'salesNotFound' },
  { re: /^sales: record number taken$|sales_rfps_company_id_record_no_key/, key: 'salesRecordNumberTaken' },
  { re: /^sales: title required$/, key: 'salesTitleRequired' },
  { re: /^sales: required fields missing$/, key: 'salesRequiredMissing' },
  { re: /^sales: decision required$/, key: 'salesDecisionRequired' },
  { re: /^sales: stage not available$/, key: 'salesStageNotAvailable' },
  { re: /^sales: flow needs an open stage$/, key: 'salesFlowNeedsOpenStage' },
  { re: /^sales: invalid input$/, key: 'salesInvalidInput' },
  { re: /^sales: batch closed$/, key: 'salesBatchClosed' },
  { re: /^sales: customer exists$/, key: 'salesCustomerExists' },
  { re: /^sales: duplicate name$/, key: 'salesDuplicateName' },
  { re: /^sales: unknown customer$/, key: 'salesUnknownCustomer' },
  { re: /^sales: in use$/, key: 'salesInUse' },
  // View as (FR-86). The pre-request hook makes every viewed transaction read-only,
  // so any save fails with Postgres's "cannot execute … in a read-only transaction";
  // a dead or foreign view is refused before it runs.
  { re: /read-only transaction/, key: 'viewAsReadOnly' },
  { re: /^view-as refused$/, key: 'viewAsEnded' },
  { re: /^view as unavailable$/, key: 'viewAsUnavailable' },
  { re: /delegation preview (?:refresh required|changed|required)/i, key: 'delegationPreview' },
  { re: /CEO automatic approval authority changed/i, key: 'delegationPreview' },
  { re: /CEO automatic approval responsibility consent required/i, key: 'automaticConsent' },
  { re: /temporary CEO delegation authorization required/i, key: 'temporaryCeoConsent' },
  { re: /CEO has no natural applicable approval step|CEO must naturally own applicable approval steps/i, key: 'ceoApprovalConfiguration' },
  { re: /delegate must be an active eligible approver/i, key: 'delegateIneligible' },
  { re: /principal needs approval delegation permission/i, key: 'delegationPrincipal' },
  { re: /not permitted to select a delegate/i, key: 'delegationNotPermitted' },
  { re: /overlapping temporary approval delegation/i, key: 'delegationOverlap' },
  { re: /HR review step must be an active company approval step/i, key: 'hrStepInvalid' },
  { re: /executive must be active in your company/i, key: 'executiveInvalid' },
  { re: /automatic approval authorization requires the designated CEO appointment/i, key: 'ceoAuthorityInvalid' },
  { re: /approval step is no longer applicable/i, key: 'approvalStepChanged' },

  {
    // The minute-contract migrations retained the legacy "day(s)" word in
    // some SQL messages, but both numeric values are now minutes.
    re: /insufficient balance: ([\d.]+) (?:day|minute)\(s\) requested, ([\d.]+) available/,
    key: 'insufficientBalanceMinutes',
    params: (m) => ({ requested: m[1], available: m[2] }),
  },
  { re: /account is inactive/i, key: 'accountInactive' },
  { re: /employee not found/i, key: 'employeeNotFound' },
  { re: /select between 1 and 100 employees/i, key: 'employeeSelectionLimit' },
  { re: /invalid work hours or hourly leave cap/i, key: 'invalidHourlySettings' },
  { re: /lunch break must fall within working hours|work_settings_lunch_sane/i, key: 'invalidLunchBreak' },
  { re: /holiday not found/i, key: 'holidayNotFound' },
  { re: /overlapping approved leave exists/, key: 'overlapApproved' },
  { re: /overlapping leave request exists/, key: 'overlap' },
  { re: /requested days must be greater than 0/, key: 'zeroDays' },
  { re: /invalid or inactive leave type/, key: 'invalidLeaveType' },
  { re: /date range too long/, key: 'rangeTooLong' },
  // Raised by `jalali_month_of` when a request's date falls outside the seeded
  // `jalali_months` table (currently 1400-1450 = 2021-03-21 .. 2072-03-19).
  // Until 2026-08-18 this was UNMAPPED, so back-dating a request before Farvardin
  // 1400 produced the generic "unexpected error" and told the person nothing.
  //
  // NOTE: the translated message names Farvardin 1400. If `jalali_months` is ever
  // widened (it is generated by scripts/gen-jalali-months.mjs, so widening is
  // cheap), update `dbErrors.dateOutOfCalendarRange` in messages/{fa,en}.json to
  // match — a stale boundary in an error message is its own small trap.
  { re: /date outside supported calendar range/i, key: 'dateOutOfCalendarRange' },
  { re: /start and end dates are required/, key: 'datesRequired' },
  { re: /signature authorization is required/, key: 'signatureAuthorizationRequired' },
  { re: /signature is required/, key: 'signatureRequired' },
  { re: /signature data is invalid/, key: 'signatureInvalid' },
  { re: /request signature not found/, key: 'signatureNotFound' },
  { re: /request was already decided/, key: 'alreadyDecided' },
  // FR-36 approval chain.
  { re: /you have already signed this request/, key: 'alreadySignedByYou' },
  { re: /an earlier approval is still required/, key: 'earlierApprovalRequired' },
  { re: /approval step order must be between/, key: 'approvalStepOrderInvalid' },
  { re: /approval step not found/, key: 'approvalStepNotFound' },
  // FR-42 approval steps by role or named person.
  { re: /invalid approval step role|approval_steps_role_allowed/i, key: 'invalidApprovalStepRole' },
  { re: /this step must name a person|approval_steps_employee_needs_person/i, key: 'approvalStepNeedsPerson' },
  { re: /approval step was not saved/i, key: 'approvalStepNotSaved' },
  { re: /signature box name is required/i, key: 'approvalStepBoxLabelRequired' },
  { re: /signature box name must be at most|approval_steps_box_label_len/i, key: 'approvalStepBoxLabelTooLong' },
  { re: /duplicate key value.*approval_steps_company_(role|person)_uniq/, key: 'duplicateApprovalStep' },
  // FR-95: built-in test roles (test-emp, …).
  { re: /test accounts cannot send requests/i, key: 'testAccount' },
  // FR-76: security staff without the Employee role.
  { re: /no time off for this account/i, key: 'noTimeOff' },
  // FR-75 absence watchers.
  { re: /absence watcher needs a type and a view|absence_watchers_some_(kind|view)/i, key: 'absenceWatcherIncomplete' },
  { re: /absence watcher (?:not found|was not saved)|^person not found/i, key: 'absenceWatcherNotSaved' },
  { re: /duplicate key value.*leave_request_approvals_uniq/, key: 'alreadySignedByYou' },
  { re: /only pending requests can be/, key: 'onlyPending' },
  { re: /only pending or not-yet-started approved requests/, key: 'cannotCancel' },
  { re: /request not found/, key: 'requestNotFound' },
  { re: /current password is incorrect/, key: 'wrongCurrentPassword' },
  { re: /new password must be at least 8 characters/, key: 'passwordTooShort' },
  { re: /new password must be at most 72 ASCII characters/, key: 'passwordTooLong' },
  // FR-80 (2026-11-04): at least one digit and one special character.
  { re: /new password must contain a digit/, key: 'passwordNeedsDigit' },
  { re: /new password must contain a special character/, key: 'passwordNeedsSymbol' },
  { re: /cannot sign yourself out here/, key: 'cannotSignOutSelf' },
  { re: /new password must differ from the issued password/, key: 'passwordSameAsIssued' },
  { re: /new password must differ from the current password/, key: 'passwordSameAsCurrent' },
  { re: /password change is not required/, key: 'passwordChangeNotRequired' },
  { re: /invalid employee code/, key: 'invalidEmployeeCode' },
  { re: /employee code already exists/, key: 'duplicateEmployeeCode', field: 'login_code' },
  { re: /duplicate key value.*profiles_employee_code/, key: 'duplicateEmployeeCode', field: 'login_code' },
  // Admin login codes (2026-11-02): any text without spaces or @.
  { re: /^invalid login code$/, key: 'invalidLoginCode', field: 'login_code' },
  // Admin personnel numbers (2026-11-02): any text, so it may not be usable as the login code.
  { re: /^login code required$/, key: 'loginCodeRequired', field: 'login_code' },
  { re: /invalid personnel number \(1-64 characters\)/, key: 'invalidPersonnelNoAdmin', field: 'personnel_no' },
  { re: /^only the admin sets a login code$|^admin required$/, key: 'notAllowed' },
  { re: /^first and last name are required$/, key: 'namesRequired' },
  // The personnel number is what the Add Employee form actually collects — the
  // employee code is derived from it (FR-31). Both of these raised messages were
  // UNMAPPED until 2026-08-18, so a duplicate personnel number reached the user
  // as the generic "unexpected error" fallback with no hint of what was wrong.
  {
    re: /personnel number already exists/,
    key: 'duplicatePersonnelNo',
    field: 'personnel_no',
  },
  // Not redundant with the rule above: `create_employee_impl`'s `exists` test is
  // a pre-check, and two concurrent creates still race to this unique index. The
  // path that actually enforces uniqueness needs its own user-facing message.
  {
    re: /duplicate key value.*profiles_company_personnel_no_key/,
    key: 'duplicatePersonnelNo',
    field: 'personnel_no',
  },
  {
    re: /invalid personnel number/,
    key: 'invalidPersonnelNo',
    field: 'personnel_no',
  },
  { re: /duplicate key value.*holidays_company_date/, key: 'duplicateHoliday' },
  { re: /duplicate key value.*departments_company_code_key/, key: 'duplicateDepartmentCode' },
  // createDepartment auto-generates the code and retries a bounded number of
  // times; exhausting them means every candidate was taken.
  { re: /could not generate a unique department code/, key: 'duplicateDepartmentCode' },
  { re: /invalid department code|departments_code_format/, key: 'invalidDepartmentCode' },
  { re: /department name is required/, key: 'departmentNameRequired' },
  { re: /cannot remove your own admin role/, key: 'cannotRemoveOwnAdmin' },
  // FR-51: an hr caller in app_set_user_roles.
  { re: /only the manager role may be added or removed/, key: 'hrManagerRoleOnly' },
  { re: /you cannot change your own roles/, key: 'cannotChangeOwnRoles' },
  { re: /only admins can change an admin's roles/, key: 'adminRolesAdminOnly' },
  { re: /you cannot change the manager of your own department/, key: 'ownDepartmentManager' },
  { re: /department manager must belong to the same company/, key: 'managerOtherCompany' },
  { re: /cannot deactivate the last active admin/, key: 'cannotDeactivateLastAdmin' },
  { re: /employee cannot be their own manager|profiles_manager_not_self/i, key: 'managerCannotBeSelf' },
  { re: /no profile for caller/, key: 'noProfile' },
  { re: /allocation days must be greater than 0/, key: 'allocationInvalid' },
  // FR-43: HR may set an opening balance and accrual policy, but not their own.
  { re: /you cannot change your own leave balance/i, key: 'cannotSetOwnBalance' },
  // FR-84 trip correction (`app_correct_trip` is now a wrapper of FR-91's edit).
  { re: /^only an approved daily trip can be corrected$/, key: 'tripCorrectWrongRequest' },
  { re: /^an extension is waiting for HR$/, key: 'tripCorrectExtensionWaiting' },
  { re: /^start date must not be after end date$/, key: 'tripCorrectDates' },
  // FR-91 edit of an approved request (`app_edit_request`).
  { re: /^not allowed to edit this request$/, key: 'requestEditNotAllowed' },
  { re: /^only an approved request can be edited$/, key: 'requestEditNotApproved' },
  { re: /^nothing to edit$/, key: 'requestEditNothing' },
  { re: /^an edit cannot make leave unpaid$/, key: 'requestEditUnpaid' },
  // FR-103: HR cancels an approved leave on any date.
  { re: /^only an approved request can be cancelled here$/, key: 'requestHrCancelNotApproved' },
  { re: /^you cannot cancel your own approved leave here$/, key: 'requestHrCancelOwn' },
  { re: /^leave was already converted to unpaid$/, key: 'requestHrCancelConverted' },
  { re: /^not allowed to cancel this request$/, key: 'requestCancelNotAllowed' },
  { re: /^procurement has started booking this trip$/, key: 'requestEditBookingStarted' },
  { re: /^an extended trip cannot become an hourly errand$/, key: 'requestEditExtended' },
  // FR-92 strict balance for employees on an overdraft-enabled type.
  { re: /^request exceeds available balance$/, key: 'requestExceedsBalance' },
  // FR-92 convert negative balance to unpaid.
  { re: /^amount exceeds the negative balance$/, key: 'convertExceedsNegative' },
  { re: /^balance is not negative$/, key: 'convertNotNegative' },
  // FR-85 quick add.
  { re: /^amount must be more than 0$/, key: 'balanceAddInvalid' },
  { re: /^amount is too large$/, key: 'balanceAddTooLarge' },
  { re: /^this leave type has no balance$/, key: 'balanceAddNoBalance' },
  { re: /^a reason is required$/, key: 'reasonRequired' },
  { re: /^reason is too long$/, key: 'reasonTooLong' },
  { re: /this leave type cannot be taken hourly/, key: 'hourlyNotAllowed' },
  { re: /end time must be after start time/, key: 'endBeforeStart' },
  { re: /times must fall within working hours/, key: 'outsideWorkHours' },
  { re: /hourly leave exceeds the daily limit/, key: 'hourlyDailyLimit' },
  // FR-57: one hourly leave per person per day.
  { re: /only one hourly leave per day/, key: 'oneHourlyPerDay' },
  { re: /work_settings_hourly_cap_sane/, key: 'invalidHourlySettings' },
  // FR-61 per diem.
  { re: /per diem can only be set on the hr step of an errand/, key: 'perDiemNotApplicable' },
  { re: /per diem applies to daily work errands only/, key: 'perDiemNotApplicable' },
  { re: /per diem must be 0 or more/, key: 'perDiemInvalid' },
  { re: /only the Head of HR can enter per diem on their own errand/, key: 'perDiemOwnNotAllowed' },
  // FR-70 travel booking.
  { re: /own travel booking not saved/, key: 'travelOwnTickNotSaved' },
  { re: /travel booking not saved/, key: 'travelTickNotSaved' },
  { re: /travel booking applies to daily work errands only/, key: 'travelDailyOnly' },
  { re: /trip has already ended/, key: 'travelTripEnded' },
  { re: /booking already started/, key: 'travelBookingStarted' },
  { re: /not allowed to mark travel booking/, key: 'notAllowed' },
  // FR-73 itinerary (private.travel_itinerary_check).
  { re: /^itinerary text is too long$/, key: 'itineraryTooLong' },
  { re: /^invalid itinerary date$/, key: 'itineraryBadDate' },
  { re: /^itinerary date is outside the trip$/, key: 'itineraryDateOutside' },
  { re: /^invalid itinerary time$/, key: 'itineraryBadTime' },
  { re: /^check-out must be after check-in$/, key: 'itineraryCheckOut' },
  { re: /^too many hotel stays$/, key: 'itineraryTooManyStays' },
  { re: /^flight details are required$/, key: 'itineraryFlightRequired' },
  { re: /^hotel details are required$/, key: 'itineraryHotelRequired' },
  { re: /^no hotel means a hotel cost of 0$/, key: 'itineraryNoHotelCost' },
  { re: /^invalid hotel cost$/, key: 'itineraryBadCost' },
  { re: /^each hotel stay needs a cost$/, key: 'itineraryStayCost' },
  { re: /^hotel cost must be the total of the stays$/, key: 'itineraryHotelTotal' },
  { re: /^(invalid itinerary|itinerary is required|itinerary does not match the transport)$/, key: 'itineraryInvalid' },
  // FR-59: hr edits settings, but hours per day stays admin-only.
  { re: /only an admin may change (approval order or )?(the )?hours per day/, key: 'adminOnlySetting' },
  // FR-66 / FR-55: the order switch needs approval_steps edit (RPC and scope trigger).
  { re: /not allowed to change the approval order setting/, key: 'approvalOrderNotAllowed' },
  // FR-65 special leave.
  // FR-77/78 admin panel and SMS.
  { re: /^admin only$/, key: 'notAllowed' },
  { re: /^invalid mobile$/, key: 'smsInvalidMobile' },
  { re: /^sms is off$/, key: 'smsOff' },
  { re: /^no pattern body id for /, key: 'smsNoPatternBody' },
  { re: /^no api key$|sms_settings_live_needs_key/, key: 'smsNoApiKey' },
  { re: /^username required$/, key: 'smsNoUsername' },
  { re: /sms_settings_api_key/, key: 'smsBadApiKey' },
  { re: /sms_settings_sender_line/, key: 'smsBadSenderLine' },
  { re: /sms_settings_site_label/, key: 'smsBadSiteLabel' },
  { re: /sms_settings_header_label/, key: 'smsBadHeaderLabel' },
  { re: /marriage leave was already granted/, key: 'marriageAlreadyGranted' },
  { re: /marriage leave needs marital status single/, key: 'marriageNeedsSingle' },
  { re: /annual leave type not found/, key: 'annualTypeMissing' },
  // FR-55 D4 in private.special_leave_target: the target holds access the caller lacks.
  { re: /not allowed to grant special leave to this employee/, key: 'accessAboveYours' },
  { re: /not allowed to grant special leave/, key: 'notAllowed' },
  { re: /special leave grant was already revoked/, key: 'specialLeaveAlreadyRevoked' },
  { re: /a note is required for bereavement leave/, key: 'specialLeaveNoteRequired' },
  { re: /special leave note is too long|special_leave_grants_note_len/, key: 'specialLeaveNoteTooLong' },
  // Errand (FR-30). The form validates both client-side first, so these only
  // surface when the DB is reached directly or the client check is bypassed.
  { re: /errand location is required/, key: 'errandLocationRequired' },
  { re: /errand location is too long/, key: 'errandLocationTooLong' },
  // Should be unreachable — the serial index is keyed by kind since
  // 20260730130001. Mapped anyway: when it DID fire, the worker saw only the
  // generic "unexpected error" and had nothing to report.
  { re: /duplicate key value.*leave_requests_serial_uniq/, key: 'serialCollision' },
  { re: /replacement must be an active colleague in your department/, key: 'replacementNotColleague' },
  { re: /replacement is on leave during this period/, key: 'replacementAway' },
  // FR-88: the replacement signs or declines; the requester answers a decline.
  { re: /you have already answered this request/, key: 'replacementAlreadyAnswered' },
  { re: /this request is no longer open for your signature/, key: 'replacementRequestClosed' },
  { re: /not allowed to sign this request/, key: 'replacementNotAllowed' },
  { re: /^note is too long \(max 500 characters\)$/, key: 'replacementNoteTooLong' },
  { re: /only a declined replacement can be changed/, key: 'replacementNotDeclined' },
  { re: /choose a different replacement/, key: 'replacementSamePerson' },
  { re: /replacement is the temporary approval delegate/, key: 'replacementIsDelegate' },
  { re: /not allowed to change this request/, key: 'replacementNotAllowed' },
  { re: /target balance must be >= 0/, key: 'balanceNegative' },
  // FR-48: negative balances are allowed down to one year of workdays.
  { re: /target balance is out of range/, key: 'balanceOutOfRange' },
  { re: /at least one working day is required/i, key: 'allWeekWeekend' },
  { re: /invalid weekend days/i, key: 'invalidWeekend' },
  { re: /a reference date is required for every-other-week days/i, key: 'weekendAnchorRequired' },
  { re: /a day cannot be both weekly and every-other-week/i, key: 'weekendOverlap' },
  { re: /holiday date and farsi name are required/i, key: 'holidayFieldsRequired' },
  // FR-40 bulk holiday import.
  { re: /no holidays to import/i, key: 'holidayImportEmpty' },
  { re: /too many holidays in one import/i, key: 'holidayImportTooMany' },
  { re: /duplicate holiday date in import/i, key: 'holidayImportDuplicate' },
  { re: /holiday name is too long/i, key: 'holidayNameTooLong' },
  // FR-45 bulk import v2. The validator catches these first; they surface only
  // if the database disagrees with the preview (e.g. a concurrent edit).
  { re: /balance date is required/, key: 'balanceDateRequired' },
  // FR-49 import modes.
  { re: /an import cannot deactivate an admin account/, key: 'importCannotDeactivateAdmin' },
  { re: /deactivation and department deletion need replace mode|import mode must be/, key: 'importBadMode' },
  { re: /balance date cannot be in the future/, key: 'balanceDateFuture' },
  {
    re: /department code "([A-Z0-9]*)" already exists/,
    key: 'departmentCodeExists',
    params: (m) => ({ code: m[1] }),
  },
  {
    re: /row (\d+): unknown department code "([^"]*)"/,
    key: 'bulkUnknownDepartment',
    params: (m) => ({ row: m[1], code: m[2] }),
  },
  {
    re: /row (\d+): manager with personnel number (\d+) not found/,
    key: 'bulkManagerNotFound',
    params: (m) => ({ row: m[1], personnelNo: m[2] }),
  },
  {
    re: /row (\d+): opening balance is out of range/,
    key: 'bulkBalanceOutOfRange',
    params: (m) => ({ row: m[1] }),
  },
  { re: /holidays were not saved/i, key: 'holidayImportNotSaved' },
  // FR-52 / FR-53. The forms validate first; these surface only if the database disagrees.
  { re: /user_signatures_shape|signature image is invalid/, key: 'signatureInvalid' },
  { re: /photo is locked by HR/, key: 'photoLocked' },
  { re: /not allowed to change this photo/, key: 'photoNotAllowed' },
  { re: /profile_photos_shape|photo data is (?:invalid|required)/, key: 'photoInvalid' },
  { re: /no photo to lock/, key: 'photoMissing' },
  { re: /violates check constraint "epi_|personal info is invalid/, key: 'personalInfoInvalid' },
  {
    re: /unknown personnel number: (\S+)/,
    key: 'personalInfoUnknownPersonnelNo',
    params: (m) => ({ personnelNo: m[1] }),
  },
  { re: /duplicate personnel number in file/, key: 'personalInfoDuplicate' },
  { re: /unknown field: /, key: 'personalInfoUnknownField' },
  { re: /no rows to import|too many rows \(max 2000\)/, key: 'personalInfoImportSize' },
  { re: /personal info was not saved/, key: 'personalInfoNotSaved' },
  // FR-54 clearance form (raised by the app_*_separation RPCs).
  { re: /employee already has an open clearance form/, key: 'clearanceOpenExists' },
  { re: /cannot file a clearance form for yourself/, key: 'clearanceSelf' },
  { re: /not allowed to file a clearance form for this employee/, key: 'accessAboveYours' },
  { re: /^invalid reason$/, key: 'clearanceInvalidReason' },
  { re: /last working day is required/, key: 'clearanceLastDayRequired' },
  { re: /^note is too long$/, key: 'clearanceNoteTooLong' },
  { re: /invalid father name|invalid birth certificate number|violates check constraint "separations_(father_name|birth_cert_no)"/, key: 'clearanceInvalidIdentity' },
  { re: /^invalid rows$|violates check constraint "separation_(units|signoffs)_names"/, key: 'clearanceInvalidRows' },
  { re: /the departing employee cannot sign their own form/, key: 'clearanceLeaverSigner' },
  { re: /you cannot sign your own clearance form/, key: 'clearanceOwnForm' },
  { re: /clearance form not found/, key: 'clearanceNotFound' },
  { re: /form is not open for changes/, key: 'clearanceClosed' },
  { re: /form already applied/, key: 'clearanceApplied' },
  { re: /form is not open for signing/, key: 'clearanceNotSigning' },
  { re: /row already signed/, key: 'clearanceRowSigned' },
  { re: /row has no signer yet/, key: 'clearanceRowUnassigned' },
  { re: /row is not yours to sign/, key: 'clearanceRowNotYours' },
  { re: /signed rows cannot be changed/, key: 'clearanceSignedRowLocked' },
  { re: /form is not awaiting finance/, key: 'clearanceNotAwaitingFinance' },
  { re: /not allowed to sign as finance/, key: 'clearanceFinanceOnly' },
  // FR-55 configurable roles. Specific rules sit above the generic `not allowed`
  // catch-all below, which would otherwise swallow the "not allowed ..." ones.
  { re: /^only the admin can (?:edit|delete|list) role/, key: 'rolesAdminOnly' },
  { re: /^only the admin can transfer admin$/, key: 'transferAdminOnly' },
  { re: /^invalid role name$/, key: 'roleNameInvalid', field: 'role_name' },
  { re: /^role name already used$/, key: 'roleNameUsed', field: 'role_name' },
  // Two concurrent saves of the same name race past the RPC's pre-check to the index.
  { re: /duplicate key value.*roles_company_name_uniq/, key: 'roleNameUsed', field: 'role_name' },
  { re: /^role not found$/, key: 'roleNotFound' },
  { re: /^built-in role cannot be edited$/, key: 'roleBuiltInLocked' },
  { re: /^built-in roles cannot be deleted$/, key: 'roleBuiltInNoDelete' },
  { re: /^wrong password$/, key: 'wrongCurrentPassword', field: 'password' },
  { re: /^you already hold admin$/, key: 'alreadyAdmin' },
  {
    re: /^personnel number does not match an active employee$/,
    key: 'transferTargetMismatch',
    field: 'personnel_no',
  },
  { re: /^admin is moved only by Transfer admin$/, key: 'adminMovesByTransfer' },
  { re: /^not allowed on this employee$/, key: 'accessAboveYours' },
  // Bulk password reset, per target: "not allowed on <personnel no>".
  {
    re: /^not allowed on (\S+)$/,
    key: 'accessAboveYoursOn',
    params: (m) => ({ personnelNo: m[1] }),
  },
  {
    re: /^not allowed to give or remove role (.+)$/,
    key: 'roleChangeNotAllowed',
    params: (m) => ({ role: m[1] }),
  },
  { re: /^unknown role$/, key: 'unknownRole' },
  // app_save_role dependency refusal, e.g. "reports needs people".
  {
    re: /^([a-z_]+) needs ([a-z_]+)$/,
    key: 'permissionNeeds',
    params: (m) => ({ key: m[1], needs: m[2] }),
  },
  {
    re: /^invalid permission (\S+) = (.+)$/,
    key: 'permissionInvalid',
    params: (m) => ({ key: m[1], level: m[2] }),
  },
  { re: /you cannot appoint yourself department manager/, key: 'cannotAppointSelfManager' },
  // Bulk onboarding without leave_balances edit (app_bulk_*_employees).
  { re: /^not allowed to set opening balances$/, key: 'openingBalanceNotAllowed' },
  { re: /not allowed to review requests/i, key: 'notAllowedToReview' },
  { re: /^not allowed$|not allowed to|only admins can|not permitted|role required|only admins or hr can/i, key: 'notAllowed' },
  { re: /not authenticated/i, key: 'notAuthenticated' },
];

export async function localizeDbError(raw: string, locale?: string): Promise<string> {
  let t: Awaited<ReturnType<typeof getTranslations>>;
  try {
    // The admin panel is English only (owner, 2026-11-04): its actions pass 'en'.
    t = locale ? await getTranslations({ locale, namespace: 'dbErrors' }) : await getTranslations('dbErrors');
  } catch {
    return raw;
  }
  for (const rule of RULES) {
    const m = raw.match(rule.re);
    if (m) return t(rule.key, rule.params?.(m));
  }
  console.error('[db-error] unmapped:', raw);
  return t('unexpected');
}

/**
 * The form field a raw database message belongs to, or undefined when it is a
 * page-level problem. Exported for unit tests; `dbErr` is the normal caller.
 */
export function fieldForDbError(raw: string): ErrorField | undefined {
  // The FIRST matching rule, not the first field-carrying one. `localizeDbError`
  // takes the first match too, and the two must agree — otherwise a message
  // produced by rule 3 could be placed by rule 9's field, putting the wrong text
  // under the input.
  return RULES.find((rule) => rule.re.test(raw))?.field;
}

/**
 * Shorthand for action error results: `return dbErr(error.message)`.
 *
 * `field` is additive — every existing caller reads only `.error` and is
 * unaffected, and any result without a field keeps rendering in the banner.
 */
export async function dbErr(raw: string, options: { locale?: string } = {}): Promise<DbErrorResult> {
  return {
    ok: false as const,
    error: await localizeDbError(raw, options.locale),
    field: fieldForDbError(raw),
  };
}
