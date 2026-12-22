import { cache } from 'react';
import { getPendingApprovals } from '@/lib/actions/leave/approvals';

/** One approval-queue read per server request, shared by the layout badge and the page (spec D5). */
const cached = cache((includeReview: boolean) => getPendingApprovals(includeReview));
export function getPendingApprovalsCached(includeReview = false) {
  return cached(includeReview);
}
