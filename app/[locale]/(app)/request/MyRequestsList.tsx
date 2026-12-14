'use client';

import { useRequestLabels } from './_components/useRequestLabels';
import { useState, useEffect } from 'react';
import { useTranslations } from 'next-intl';
import type { LeaveRequestWithType } from '@/lib/actions/leave/requests';
import { localizedLeaveTypeName } from '@/lib/i18n/format';
import { StatusBadge } from '@/components/StatusBadge';
import { CollapsibleSection } from '@/components/CollapsibleSection';
import { Card } from '@/components/ui/card';
import { RequestCancelButton } from './_components/RequestCancelButton';
import { RequestDetails, type TravelNote } from './_components/RequestDetails';
import { ReplacementRequestCard } from './_components/ReplacementSignoff';
import type { ReplacementRequest } from '@/lib/actions/leave/replacement';
import { isOpenRequest, replacementCanAnswer, requesterMustChooseReplacement } from '@/lib/leave/replacementSignoff';
import { editableUnits, type EditKey } from '@/lib/leave/requestEdit';
import { WORK_SETTINGS_FALLBACK } from '@/lib/leave/workSettings';
import { EditRequestDialog } from '../manage/requests/EditRequestDialog';

type Props = {
  requests: LeaveRequestWithType[];
  locale: string;
  /** Company day length — durations are stored in minutes. */
  hoursPerDay: number;
  /** Open with every request shown (`?all=1`, e.g. from the outcome banner). */
  showAll?: boolean;
  /** FR-70: procurement's transport and note on the caller's booked trips. */
  travelBookings?: Record<string, TravelNote>;
  /** FR-88: requests that name the caller as replacement (open ones are listed first). */
  coverRequests?: ReplacementRequest[];
  /** FR-91: the caller, and the edit permissions they hold. Edit shows on an approved
   *  request only with `edit_requests_own` plus the key of its type (admin: all five). */
  viewerId?: string;
  editKeys?: readonly EditKey[];
  /** Company working hours, for the hourly time choices of the Edit dialog. */
  workWindow?: { start: string; end: string };
};

const DEFAULT_WORK_WINDOW = { start: WORK_SETTINGS_FALLBACK.workStart, end: WORK_SETTINGS_FALLBACK.workEnd };

export function MyRequestsList({
  requests,
  locale,
  hoursPerDay,
  showAll = false,
  travelBookings = {},
  coverRequests = [],
  viewerId = '',
  editKeys = [],
  workWindow = DEFAULT_WORK_WINDOW,
}: Props) {
  const labels = useRequestLabels();
  const t = useTranslations('request');
  const tRepl = useTranslations('replacement');
  const [localRequests, setLocalRequests] = useState(requests);
  const [errorMsg, setErrorMsg] = useState('');

  // Sync localRequests when the server re-renders with fresh data (e.g. after
  // router.refresh() surfaces a newly-submitted request). This server→local
  // resync is the intended use of the effect, not a derived-state smell.
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- intentional prop→state sync
    setLocalRequests(requests);
  }, [requests]);

  // Pending requests are what people come to check; decided ones wait behind
  // "show previous". With nothing pending, opening the section shows them all.
  const pendingCount = localRequests.filter((r) => r.status === 'pending').length;
  const openCover = coverRequests.filter((r) => isOpenRequest(r.status));
  const [open] = useState(
    () =>
      showAll ||
      requests.some((r) => r.status === 'pending') ||
      // FR-88: something waits on the caller as replacement, or as requester after a decline.
      openCover.some((r) => replacementCanAnswer({ status: r.status, signoffStatus: r.signoff_status })) ||
      requests.some((r) => requesterMustChooseReplacement({ status: r.status, signoffStatus: r.replacement_signoff_status }))
  );
  const [previousShown, setPreviousShown] = useState(showAll);
  const showEverything = previousShown || pendingCount === 0;
  const visible = showEverything
    ? localRequests
    : localRequests.filter((r) => r.status === 'pending');
  const hiddenCount = localRequests.length - visible.length;

  const statusLabels = {
    pending: labels.statusPending,
    approved: labels.statusApproved,
    rejected: labels.statusRejected,
    cancelled: labels.statusCancelled,
    awaitingTravel: labels.statusAwaitingTravel,
  };

  return (
    <CollapsibleSection title={labels.myRequests} defaultOpen={open} testId="my-requests">

      {errorMsg && (
        <div className="rounded-lg bg-destructive/10 border border-destructive/20 px-4 py-3 text-sm text-destructive mb-4">
          <strong>{labels.errorLabel}:</strong> {errorMsg}
        </div>
      )}

      {openCover.length > 0 && (
        <div className="mb-4 space-y-3" data-testid="my-cover-requests">
          <h3 className="text-sm font-semibold">{tRepl('asReplacementTitle')}</h3>
          {openCover.map((req) => (
            <ReplacementRequestCard key={req.request_id} req={req} locale={locale} hoursPerDay={hoursPerDay} />
          ))}
        </div>
      )}

      {localRequests.length === 0 ? (
        <p className="text-muted-foreground text-sm">{labels.noRequests}</p>
      ) : (
        <div className="space-y-3">
          {visible.map((req) => {
            // Every row here is the caller's own request.
            const editRow = { ...req, employee_id: viewerId };
            const editUnits = viewerId ? editableUnits(editRow, { id: viewerId, keys: editKeys }) : [];
            return (
              <Card
                key={req.id}
                className="p-4 gap-0"
                data-testid={`request-row-${req.id}`}
              >
                <div className="flex items-start justify-between gap-3">
                  <div className="flex-1 min-w-0">
                    {/* An errand has no leave type — it is tagged instead, so a
                        work trip never reads as time off. */}
                    <div className="flex items-center gap-2">
                      {req.kind === 'errand' && (
                        <span
                          className="inline-flex shrink-0 items-center rounded-sm border border-primary/40 bg-primary/10 px-2 py-0.5 text-11 font-semibold text-primary"
                          data-testid={`errand-badge-${req.id}`}
                        >
                          {labels.errandBadge}
                        </span>
                      )}
                      {req.kind === 'errand' ? (
                        <div
                          className="font-medium text-sm text-foreground truncate"
                          data-testid={`errand-location-${req.id}`}
                          title={req.errand_location ?? undefined}
                        >
                          {labels.errandLocation}: {req.errand_location ?? '—'}
                        </div>
                      ) : (
                        <div className="font-medium text-sm text-foreground truncate">
                          {req.leave_types ? localizedLeaveTypeName(req.leave_types, locale) : '—'}
                        </div>
                      )}
                    </div>
                    <RequestDetails
                      req={req}
                      locale={locale}
                      hoursPerDay={hoursPerDay}
                      travel={travelBookings[req.id]}
                      progressOpen={req.status === 'pending'}
                    />
                  </div>

                  <div className="flex flex-col items-end gap-2 shrink-0">
                    {/* Status badge */}
                    <span data-testid={`status-badge-${req.id}`}>
                      <StatusBadge
                        status={
                          req.status === 'approved' && travelBookings[req.id]?.pending
                            ? 'awaitingTravel'
                            : (req.status as 'pending' | 'approved' | 'rejected' | 'cancelled')
                        }
                        labels={statusLabels}
                      />
                    </span>

                    {editUnits.length > 0 && (
                      <EditRequestDialog request={editRow} units={editUnits} locale={locale} workWindow={workWindow} hoursPerDay={hoursPerDay} own />
                    )}

                    <RequestCancelButton
                      requestId={req.id}
                      status={req.status}
                      startDate={req.start_date}
                      onCancelled={() =>
                        setLocalRequests((prev) =>
                          prev.map((item) =>
                            item.id === req.id ? { ...item, status: 'cancelled' } : item
                          )
                        )
                      }
                      onError={setErrorMsg}
                    />
                  </div>
                </div>
              </Card>
            );
          })}
          {hiddenCount > 0 && (
            <button
              type="button"
              onClick={() => setPreviousShown(true)}
              data-testid="show-previous-requests"
              className="w-full rounded-xl border border-dashed px-4 py-3 text-sm font-medium text-primary transition-colors hover:bg-muted/40 focus-visible:outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50"
            >
              {t('showPrevious', { count: hiddenCount })}
            </button>
          )}
        </div>
      )}
    </CollapsibleSection>
  );
}
