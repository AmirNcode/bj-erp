'use server';

/**
 * HR review and the printable paper form (FR-38). RLS is the authority for both:
 * `leave_requests_select` returns the full row to the requester, their direct
 * manager, security, admin and hr (migration 20260818140001), so neither
 * function re-implements visibility.
 */

import { requireCaller } from '@/lib/auth/context';
import { dbErr, type DbErrorResult } from '@/lib/errors/db-error';
import type { Database } from '@/lib/supabase/types';
import type { StepRole } from '@/lib/leave/approvals';
import type { PrintStep } from '@/lib/leave/paperForm';
import type { ApprovalContextRow, ApprovalSignatures, ApprovalEvidenceKind } from '@/lib/leave/approval-context';
import type { DayPart } from './shared';
import type { RequestExtension } from '@/lib/actions/travel';
import type { RequestCorrection } from '@/lib/travel/extensions';
import { printReplacementStatus, type ReplacementSignoffStatus } from '@/lib/leave/replacementSignoff';

export type ReviewRequestRow = {
  id: string;
  employee_id: string;
  kind: Database['public']['Enums']['request_kind'];
  unit: Database['public']['Enums']['leave_unit'];
  status: Database['public']['Enums']['leave_status'];
  employee_name: string;
  personnel_no: string | null;
  department_name_fa: string | null;
  department_name_en: string | null;
  leave_type_name_fa: string | null;
  leave_type_name_en: string | null;
  start_date: string;
  end_date: string;
  start_time: string | null;
  end_time: string | null;
  day_part: DayPart;
  requested_minutes: number;
  /** FR-103: the part of `requested_minutes` that is unpaid. */
  unpaid_minutes: number;
  /** FR-84: prefills the Correct dialog. */
  per_diem_rials?: number | null;
  serial_year: number;
  serial_seq: number;
  /** Timestamps only — the images stay lazy and are never listed. */
  signature_consent_at: string | null;
  approver_signature_consent_at: string | null;
  created_at: string;
};

/**
 * Every request the caller may read, newest first, for the HR review screen.
 *
 * Deliberately returns pending, approved, rejected AND cancelled: HR asked for
 * the first three, and silently dropping cancelled rows would make the screen
 * disagree with the employee's own list for no stated reason. The UI filters.
 */
export async function getReviewRequests(): Promise<
  { ok: true; requests: ReviewRequestRow[] } | DbErrorResult
> {
  const c = await requireCaller({ perm: ['leave_requests', 'read'] });
  if (!c.ok) return c;

  const { data, error } = await c.supabase
    .from('leave_requests')
    .select(
      `id, employee_id, kind, unit, status, start_date, end_date, start_time, end_time, day_part,
       requested_minutes, unpaid_minutes, per_diem_rials, serial_year, serial_seq, signature_consent_at,
       approver_signature_consent_at, created_at,
       profiles!leave_requests_employee_id_fkey(
         full_name, personnel_no,
         departments!profiles_department_id_fkey(name_fa, name_en)
       ),
       leave_types(name_fa, name_en)`
    )
    .order('created_at', { ascending: false });

  if (error) return dbErr(error.message);

  type Row = {
    id: string;
    employee_id: string;
    kind: Database['public']['Enums']['request_kind'];
    unit: Database['public']['Enums']['leave_unit'];
    status: Database['public']['Enums']['leave_status'];
    start_date: string;
    end_date: string;
    start_time: string | null;
    end_time: string | null;
    day_part: DayPart;
    requested_minutes: number;
    unpaid_minutes: number | null;
    per_diem_rials: number | null;
    serial_year: number;
    serial_seq: number;
    signature_consent_at: string | null;
    approver_signature_consent_at: string | null;
    created_at: string;
    profiles: {
      full_name: string;
      personnel_no: string | null;
      departments: { name_fa: string; name_en: string | null } | null;
    } | null;
    leave_types: { name_fa: string; name_en: string | null } | null;
  };

  return {
    ok: true,
    requests: ((data ?? []) as unknown as Row[]).map((r) => ({
      id: r.id,
      employee_id: r.employee_id,
      kind: r.kind ?? 'leave',
      unit: r.unit ?? 'day',
      status: r.status,
      employee_name: r.profiles?.full_name ?? '—',
      personnel_no: r.profiles?.personnel_no ?? null,
      department_name_fa: r.profiles?.departments?.name_fa ?? null,
      department_name_en: r.profiles?.departments?.name_en ?? null,
      leave_type_name_fa: r.leave_types?.name_fa ?? null,
      leave_type_name_en: r.leave_types?.name_en ?? null,
      start_date: r.start_date,
      end_date: r.end_date,
      start_time: r.start_time,
      end_time: r.end_time,
      day_part: r.day_part,
      requested_minutes: r.requested_minutes,
      unpaid_minutes: r.unpaid_minutes ?? 0,
      per_diem_rials: r.per_diem_rials,
      serial_year: r.serial_year,
      serial_seq: r.serial_seq,
      signature_consent_at: r.signature_consent_at ?? null,
      approver_signature_consent_at: r.approver_signature_consent_at ?? null,
      created_at: r.created_at,
    })),
  };
}

export type PrintableRequest = ReviewRequestRow & {
  employee_code: string;
  job_title: string | null;
  reason: string | null;
  errand_location: string | null;
  /** FR-61 whole Rials; errands only. */
  per_diem_rials?: number | null;
  /** The Head of HR entered it on their own errand at submission. */
  per_diem_by_requester?: boolean;
  decision_note: string | null;
  replacement_name: string | null;
  decided_by_name: string | null;
  decided_at: string | null;
  unpaid_minutes: number;
  /** Both PNGs, eagerly loaded here because a printed page cannot lazy-load. */
  signature_data: string | null;
  approver_signature_data: string | null;
  /**
   * FR-88: the replacement's own signature for the Replacement box. Status is null when no
   * replacement is named; an older request with nobody asked reads `pending` (blank box).
   * A `declined` replacement never has an image.
   */
  replacement_signature_data?: string | null;
  replacement_signature_consent_at?: string | null;
  replacement_signature_status?: ReplacementSignoffStatus | null;
  /**
   * FR-36: one entry per signed step, so the printed sheet can put each
   * signature in its own box (تصویب کننده = manager, HR box = hr, …) instead of
   * assuming a single approver.
   */
  /** FR-70: extensions of a daily errand (the print form lists the approved ones). */
  extensions?: RequestExtension[];
  /** FR-84: HR's corrections of the trip, oldest first. */
  corrections?: RequestCorrection[];
  approvals: {
    stepRole: StepRole;
    /**
     * FR-47: the department manager's signature. It carries role `manager` like
     * the direct manager's, so only the step id tells them apart.
     */
    departmentStep: boolean;
    stepId?: string | null;
    stepOrder?: number;
    named?: boolean;
    expectedName?: string | null;
    evidenceKind?: ApprovalEvidenceKind;
    principalName?: string | null;
    authorityRef?: string | null;
    authorityStatement?: string | null;
    delegateName?: string | null;
    submittedAt?: string | null;
    responsibilityConsentAt?: string | null;
    decision: 'approved' | 'rejected' | null;
    approverName: string | null;
    signatureData: string | null;
    signatureConsentAt: string | null;
    /** Box title: snapshot at signing, else the live step's (spec 2026-11-09). */
    boxLabel?: string | null;
  }[];
  /** The company's active steps for this request's kind: one printed box each. */
  steps: PrintStep[];
  /**
   * The employee's CURRENT balance for this request's leave type, for BJ-F
   * 50210's "متقاضی دارای مرخصی استحقاقی بمدت … روز و … ساعت می باشد" line.
   * Null for errands, which have no leave type. This is the balance as of
   * printing, not as of the request — the screen says so.
   */
  current_balance_minutes: number | null;
};

/**
 * One request with everything the paper form prints.
 *
 * Unlike the list, this DOES pull both signature images: a print view has no
 * opportunity to fetch them on demand, and whoever can reach this row can
 * already open both images through the existing viewers.
 */
export async function getRequestForPrint(
  requestId: string
): Promise<{ ok: true; request: PrintableRequest } | DbErrorResult> {
  const c = await requireCaller();
  if (!c.ok) return c;

  const { data, error } = await c.supabase.rpc('app_request_print', { p_id: requestId });
  if (error) return dbErr(error.message);
  if (!data) return dbErr('request not found');
  const payload = data as unknown as {
    context: ApprovalContextRow; signatures: ApprovalSignatures;
    extensions: RequestExtension[]; corrections: RequestCorrection[];
  };
  const row = payload.context;
  const evidence = payload.signatures;
  const extensions = payload.extensions;
  const corrections = payload.corrections;

  // Keep ledger visibility unchanged. No visible ledger row is not proof of zero balance.
  let currentBalance: number | null = null;
  if (row.leave_type_id) {
    const { data: ledger } = await c.supabase
      .from('leave_ledger')
      .select('balance_after_minutes, seq')
      .eq('employee_id', row.employee_id)
      .eq('leave_type_id', row.leave_type_id)
      .order('seq', { ascending: false })
      .limit(1);
    currentBalance = ledger?.[0]?.balance_after_minutes ?? null;
  }
  return {
    ok: true,
    request: {
      ...row,
      extensions,
      corrections,
      signature_data: evidence.requester_signature_data,
      approver_signature_data: evidence.approver_signature_data ?? null,
      replacement_signature_data: evidence.replacement_signature_data ?? null,
      replacement_signature_consent_at: evidence.replacement_signature_consent_at ?? null,
      replacement_signature_status: printReplacementStatus(row.replacement_name, evidence.replacement_status),
      // Pending steps are kept too: each gets its (empty) box on the sheet.
      approvals: evidence.approvals.map((a) => ({
        stepId: a.step_id,
        stepOrder: a.step_order,
        named: a.named,
        expectedName: a.expected_name,
        stepRole: a.step_role,
        departmentStep: a.manager_scope === 'department' && !a.named,
        evidenceKind: a.evidence_kind,
        principalName: a.principal_name,
        authorityRef: a.authority_ref ?? a.grant_id,
        authorityStatement: a.statement ?? a.authority_statement
          ?? (typeof a.evidence?.statement === 'string' ? a.evidence.statement : null),
        delegateName: typeof a.evidence?.delegate_name === 'string' ? a.evidence.delegate_name : null,
        submittedAt: typeof a.evidence?.submitted_at === 'string' ? a.evidence.submitted_at : null,
        responsibilityConsentAt: typeof a.evidence?.consent_at === 'string' ? a.evidence.consent_at : null,
        decision: a.decision,
        approverName: a.signer_name,
        // Automatic and exempt steps can never display a person's signature.
        signatureData: ['automatic', 'hr_exempt'].includes(a.evidence_kind) ? null : a.signature_data ?? null,
        signatureConsentAt: a.signed_at,
        boxLabel: a.box_label ?? null,
      })),
      steps: (evidence.steps ?? []).map((s) => ({
        stepId: s.step_id, stepOrder: s.step_order, boxLabel: s.box_label,
      })),
      current_balance_minutes: currentBalance,
    },
  };
}
