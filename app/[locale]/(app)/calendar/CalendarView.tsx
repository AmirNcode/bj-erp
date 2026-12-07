'use client';

/**
 * Month time-off view. Renders entries from the reason-less calendar view;
 * `reason` is never part of CalendarEntry, so it cannot leak here (FR-25).
 */

import { signatureLabelsFrom } from '@/lib/leave/signatureLabels';
import { useMemo, useState, useTransition } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { Briefcase, ChevronLeft, ChevronRight, Palmtree } from 'lucide-react';
import { toast } from 'sonner';
import { approveRequest, rejectRequest } from '@/lib/actions/leave/approvals';
import type { DecisionResult } from '@/lib/actions/leave/approvals';
import type { CalendarEntry } from '@/lib/actions/leave/calendar';
import type { WorkSettings } from '@/lib/actions/leave/reference';
import type { VisibleSignatureConsent } from '@/lib/actions/leave/signatures';
import { buildCalendarMonth, formatCalendarDate } from '@/lib/leave/calendarMonth';
import { formatTimeRange } from '@/lib/leave/formatTimeRange';
import { formatNumber, localizedLeaveTypeName } from '@/lib/i18n/format';
import { cn } from '@/lib/utils';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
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
import {
  RequestSignatureFields,
  RequestSignatureViewer,
} from '../request/_components/RequestSignature';

/** This screen's copy. */
function useLabels() {
  const t = useTranslations('calendar');
  const tLeave = useTranslations('leave');
  const tApprovals = useTranslations('approvals');
  const tErrand = useTranslations('errand');
  const tSignature = useTranslations('signature');
  return {
    prevMonth: t('prevMonth'),
    nextMonth: t('nextMonth'),
    legendLeave: t('legend.leave'),
    legendErrand: t('legend.errand'),
    legendDayOff: t('legend.dayOff'),
    leaveCount: (n: string) => t('leaveCount', { n }),
    errandCount: (n: string) => t('errandCount', { n }),
    offOn: t('offOn'),
    noOffThisDay: t('noOffThisDay'),
    returns: t('returns'),
    // ISO weekday order: Monday … Sunday.
    weekdayShort: ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'].map((k) => t(`weekdayShort.${k}`)),
    statusPending: tLeave('status.pending'),
    statusApproved: tLeave('status.approved'),
    approve: tApprovals('approve'),
    reject: tApprovals('reject'),
    approveConfirm: tApprovals('approveConfirm'),
    rejectConfirm: tApprovals('rejectConfirm'),
    rejectReasonLabel: tApprovals('rejectReasonLabel'),
    rejectReasonPlaceholder: tApprovals('rejectReasonPlaceholder'),
    approveSuccess: tApprovals('approveSuccess'),
    rejectSuccess: tApprovals('rejectSuccess'),
    errandBadge: tErrand('badge'),
    requesterSignature: signatureLabelsFrom(tSignature, 'requesterTitle'),
    approverSignature: signatureLabelsFrom(tSignature, 'approverTitle'),
  };
}

type Labels = ReturnType<typeof useLabels>;

type Props = {
  entries: CalendarEntry[];
  locale: string;
  rangeStart: string;
  rangeEnd: string;
  monthLabel: string;
  workSettings: WorkSettings;
  /** Pending request ids the viewer may decide (admin: all; manager: own reports). */
  decidableIds?: string[];
  /** FR-71: per request, the step ids one signature approves. */
  decisionStepIds?: Record<string, string[]>;
  /** Signature metadata already scoped by base-table RLS; images remain lazy. */
  signatureConsents?: VisibleSignatureConsent[];
  /** Today (company timezone) as YYYY-MM-DD, to highlight the current day tile. */
  todayIso?: string;
  /** Links to the previous / next month (`?month=`); the selection carries over. */
  prevHref?: string;
  nextHref?: string;
};

const sevenColumnGridStyle = { gridTemplateColumns: 'repeat(7, minmax(0, 1fr))' };

// Today highlight: #DACC3E at 70% transparency (30% opaque) fill, with a
// darkened-gold border so today reads darker than the surrounding tiles.
const TODAY_TILE_STYLE = {
  backgroundColor: 'rgba(218, 204, 62, 0.3)',
  borderColor: '#837A25',
} as const;

/** Approve/Reject pair with confirm dialogs — shown on decidable pending entries. */
function DecideButtons({
  id,
  stepIds,
  labels,
  disabled,
  onDecide,
}: {
  id: string;
  stepIds: string[];
  labels: Labels;
  disabled: boolean;
  onDecide: (id: string, successMsg: string, action: (id: string) => Promise<DecisionResult>) => void;
}) {
  const tc = useTranslations('common');
  // Optional rejection note, local to this entry's dialog.
  const [rejectNote, setRejectNote] = useState('');
  const [signatureData, setSignatureData] = useState('');
  const [signatureAuthorized, setSignatureAuthorized] = useState(false);
  const [signatureError, setSignatureError] = useState('');
  return (
    <div className="flex items-center gap-2">
      <AlertDialog
        onOpenChange={(open) => {
          if (open) {
            setSignatureData('');
            setSignatureAuthorized(false);
            setSignatureError('');
          }
        }}
      >
        <AlertDialogTrigger asChild>
          <Button size="sm" disabled={disabled} data-testid={`cal-approve-btn-${id}`}>
            {labels.approve}
          </Button>
        </AlertDialogTrigger>
        <AlertDialogContent size="default">
          <AlertDialogHeader>
            <AlertDialogTitle>{labels.approve}</AlertDialogTitle>
            <AlertDialogDescription>{labels.approveConfirm}</AlertDialogDescription>
          </AlertDialogHeader>
          <RequestSignatureFields
            idPrefix={`cal-approval-${id}`}
            value={signatureData}
            onChange={setSignatureData}
            authorized={signatureAuthorized}
            onAuthorizedChange={setSignatureAuthorized}
            labels={labels.approverSignature}
          />
          {signatureError && (
            <p className="text-sm text-destructive" role="alert">
              {signatureError}
            </p>
          )}
          <AlertDialogFooter>
            <AlertDialogCancel>{tc('dismiss')}</AlertDialogCancel>
            <AlertDialogAction
              onClick={(event) => {
                if (!signatureData) {
                  event.preventDefault();
                  setSignatureError(labels.approverSignature.validationSignature);
                  return;
                }
                if (!signatureAuthorized) {
                  event.preventDefault();
                  setSignatureError(labels.approverSignature.validationAuthorization);
                  return;
                }
                onDecide(id, labels.approveSuccess, (requestId) =>
                  approveRequest(requestId, { signatureData, signatureAuthorized, stepIds })
                );
              }}
              data-testid={`cal-approve-confirm-${id}`}
            >
              {labels.approve}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>

      <AlertDialog>
        <AlertDialogTrigger asChild>
          <Button size="sm" variant="outline" disabled={disabled} data-testid={`cal-reject-btn-${id}`}>
            {labels.reject}
          </Button>
        </AlertDialogTrigger>
        <AlertDialogContent size="sm">
          <AlertDialogHeader>
            <AlertDialogTitle>{labels.reject}</AlertDialogTitle>
            <AlertDialogDescription>{labels.rejectConfirm}</AlertDialogDescription>
          </AlertDialogHeader>

          <div className="space-y-1.5 text-start">
            <Label htmlFor={`cal-reject-reason-${id}`}>{labels.rejectReasonLabel}</Label>
            <Textarea
              id={`cal-reject-reason-${id}`}
              data-testid={`cal-reject-reason-${id}`}
              rows={3}
              maxLength={500}
              placeholder={labels.rejectReasonPlaceholder}
              value={rejectNote}
              onChange={(e) => setRejectNote(e.target.value)}
            />
          </div>

          <AlertDialogFooter>
            <AlertDialogCancel>{tc('dismiss')}</AlertDialogCancel>
            <AlertDialogAction
              variant="destructive"
              onClick={() =>
                onDecide(id, labels.rejectSuccess, (rid) => rejectRequest(rid, rejectNote))
              }
              data-testid={`cal-reject-confirm-${id}`}
            >
              {labels.reject}
            </AlertDialogAction>
          </AlertDialogFooter>
        </AlertDialogContent>
      </AlertDialog>
    </div>
  );
}

export function CalendarView({
  entries,
  locale,
  rangeStart,
  rangeEnd,
  monthLabel,
  workSettings,
  decidableIds,
  decisionStepIds,
  signatureConsents,
  todayIso,
  prevHref,
  nextHref,
}: Props) {
  const labels = useLabels();
  const isFa = locale !== 'en';
  const router = useRouter();
  const [isPending, startTransition] = useTransition();
  // Ids decided in this session — hides the buttons instantly; router.refresh()
  // then re-fetches the entries so the status text/row catches up.
  const [decidedIds, setDecidedIds] = useState<ReadonlySet<string>>(new Set());
  const decidableSet = useMemo(() => new Set(decidableIds ?? []), [decidableIds]);
  const signatureConsentById = useMemo(
    () => new Map((signatureConsents ?? []).map((item) => [item.requestId, item])),
    [signatureConsents]
  );
  const canDecide = (entry: CalendarEntry) =>
    entry.status === 'pending' && decidableSet.has(entry.id) && !decidedIds.has(entry.id);

  const decide = (
    id: string,
    successMsg: string,
    action: (id: string) => Promise<DecisionResult>
  ) => {
    startTransition(async () => {
      const res = await action(id);
      if (res.ok) {
        setDecidedIds((prev) => new Set(prev).add(id));
        toast.success(successMsg);
        router.refresh();
      } else {
        toast.error(res.error);
      }
    });
  };
  const month = useMemo(
    () =>
      buildCalendarMonth({
        entries,
        rangeStart,
        rangeEnd,
        locale,
        workSettings,
      }),
    [entries, locale, rangeEnd, rangeStart, workSettings]
  );
  // Default selection: today (when it falls in the displayed month), else the
  // first day with time-off, else the month start.
  const todayInMonth = todayIso
    ? month.days.find((day) => day.inMonth && day.iso === todayIso)?.iso
    : undefined;
  const firstBusyDay = month.days.find((day) => day.inMonth && day.count > 0)?.iso ?? rangeStart;
  const [selectedIso, setSelectedIso] = useState(todayInMonth ?? firstBusyDay);
  // After moving to another month the old pick is not in it: fall back to that month's default.
  const selectedDay =
    month.days.find((day) => day.inMonth && day.iso === selectedIso) ??
    month.days.find((day) => day.iso === (todayInMonth ?? firstBusyDay)) ??
    month.days[0];

  const fmt = (iso: string) => formatCalendarDate(iso, locale);
  // An errand carries no leave type (the view LEFT JOINs), so it is named by its
  // tag instead. محل ماموریت and شرح ماموریت are never in CalendarEntry — a
  // teammate sees that someone is out, not where or why (FR-25).
  const typeName = (entry: CalendarEntry) =>
    entry.kind === 'errand'
      ? labels.errandBadge
      : localizedLeaveTypeName(
          { name_fa: entry.leave_type_name_fa, name_en: entry.leave_type_name_en },
          locale
        );
  /** Errands have no type colour; they use the errand teal, as on the day's tag. */
  const entryColor = (entry: CalendarEntry) =>
    entry.kind === 'errand' ? 'var(--errand)' : entry.leave_type_color ?? '#64748b';
  const statusLabel = (entry: CalendarEntry) =>
    entry.status === 'approved' ? labels.statusApproved : labels.statusPending;
  /**
   * An hourly absence — hourly leave or any errand — is ONE date plus a time
   * window. Rendering only the dates told teammates a two-hour absence was a
   * whole day off, which is what 20260729130010 put `unit`/times on the view to
   * prevent. This is also a decision surface: a manager approves from here.
   */
  const rangeLabel = (entry: CalendarEntry) =>
    entry.unit === 'hour'
      ? `${fmt(entry.start_date)} · ${formatTimeRange(entry.start_time, entry.end_time, locale)}`
      : entry.start_date === entry.end_date
        ? fmt(entry.start_date)
        : `${fmt(entry.start_date)} — ${fmt(entry.end_date)}`;

  const renderMonth = () => (
    <div className="space-y-4">
      <div
        className="grid gap-1 text-center text-xs font-semibold text-muted-foreground"
        style={sevenColumnGridStyle}
      >
        {month.weekdayLabels.map((label, i) => {
          const day = month.weekdays[i];
          const short = labels.weekdayShort[day.isoDay - 1];
          return (
            <div key={day.isoDay} className="py-1" title={day.longName}>
              {/* aria-label is ignored on a plain div, so the full name is sr-only text. */}
              <span className="sr-only">{day.longName}</span>
              {isFa ? (
                <span aria-hidden="true">{short}</span>
              ) : (
                <>
                  <span aria-hidden="true" className="sm:hidden">{short}</span>
                  <span aria-hidden="true" className="hidden sm:inline">{label}</span>
                </>
              )}
            </div>
          );
        })}
      </div>

      <div
        className="grid gap-1 sm:gap-2"
        style={sevenColumnGridStyle}
        data-testid="calendar-month-grid"
      >
        {month.days.map((day) => {
          const isToday = day.inMonth && day.iso === todayIso;
          return (
          <button
            key={day.iso}
            type="button"
            aria-pressed={selectedDay?.iso === day.iso}
            aria-label={[
              day.ariaLabel,
              day.offDay && labels.legendDayOff,
              day.leaveCount > 0 && labels.leaveCount(formatNumber(day.leaveCount, locale)),
              day.errandCount > 0 && labels.errandCount(formatNumber(day.errandCount, locale)),
            ]
              .filter(Boolean)
              .join(isFa ? '، ' : ', ')}
            data-off-day={day.offDay ? 'true' : undefined}
            data-testid={`calendar-day-${day.iso}`}
            data-today={isToday ? 'true' : undefined}
            onClick={() => setSelectedIso(day.iso)}
            style={isToday ? TODAY_TILE_STYLE : undefined}
            className={cn(
              'relative min-h-14 min-w-0 rounded-lg border p-1 text-start transition-colors sm:min-h-24 sm:p-2',
              'focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2',
              !day.inMonth
                ? 'border-border/50 bg-muted/40 text-muted-foreground/60'
                : day.offDay
                  ? 'border-border bg-muted/70 text-card-foreground hover:border-primary/50'
                  : day.count > 0
                    ? 'border-primary/40 bg-primary/10 text-card-foreground hover:border-primary/50'
                    : 'border-border bg-card text-card-foreground hover:border-primary/50',
              selectedDay?.iso === day.iso && 'ring-2 ring-primary ring-offset-2'
            )}
          >
            <span className="flex flex-wrap items-start justify-between gap-0.5">
            <span className="text-11 font-semibold sm:text-xs">{day.dayLabel}</span>
            {day.count > 0 && (
              <span aria-hidden="true" className="flex flex-wrap justify-end gap-0.5 sm:gap-1">
                {day.leaveCount > 0 && (
                  <CountTag
                    testId={`calendar-day-count-${day.iso}`}
                    className="bg-primary text-primary-foreground"
                    icon={<Palmtree />}
                    value={formatNumber(day.leaveCount, locale)}
                  />
                )}
                {day.errandCount > 0 && (
                  <CountTag
                    testId={`calendar-day-errands-${day.iso}`}
                    className="bg-errand text-white"
                    icon={<Briefcase />}
                    value={formatNumber(day.errandCount, locale)}
                  />
                )}
              </span>
            )}
            </span>
            <span className="mt-1 flex min-w-0 flex-col gap-0.5 text-10 leading-tight sm:mt-2 sm:text-xs">
              {day.visibleNames.map((name) => (
                <span key={name} className="truncate">
                  {name}
                </span>
              ))}
              {day.hasMore && <span>...</span>}
            </span>
          </button>
          );
        })}
      </div>

      <Card className="gap-0 p-4" data-testid="calendar-day-detail">
        <CardContent className="p-0">
          <h2 className="text-sm font-semibold">
            {labels.offOn} {selectedDay ? fmt(selectedDay.iso) : monthLabel}
          </h2>

          {!selectedDay || selectedDay.entries.length === 0 ? (
            <p className="mt-2 text-sm text-muted-foreground">{labels.noOffThisDay}</p>
          ) : (
            <div className="mt-3 divide-y divide-border">
              {selectedDay.entries.map((entry) => {
                const color = entryColor(entry);
                const range = rangeLabel(entry);

                return (
                  <div
                    key={entry.id}
                    data-testid={`cal-entry-${entry.id}`}
                    className="flex items-start gap-3 py-3 first:pt-0 last:pb-0"
                  >
                    <span
                      className="mt-1 h-2.5 w-2.5 rounded-full"
                      style={{ backgroundColor: color }}
                    />
                    <div className="min-w-0 flex-1">
                      <div className="text-sm font-medium">{entry.employee_name}</div>
                      <div className="text-xs text-muted-foreground">
                        {typeName(entry)} · {range}
                      </div>
                      {/* An hourly absence ends the same day, so "returns
                          <next working day>" would be plainly wrong. */}
                      {entry.unit !== 'hour' && (
                        <div className="text-xs text-muted-foreground">
                          {labels.returns} {fmt(entry.returnDate)}
                        </div>
                      )}
                      {canDecide(entry) && (
                        <div className="mt-2">
                          <DecideButtons id={entry.id} stepIds={decisionStepIds?.[entry.id] ?? []} labels={labels} disabled={isPending} onDecide={decide} />
                        </div>
                      )}
                      <RequestSignatureViewer
                        requestId={entry.id}
                        consentAt={signatureConsentById.get(entry.id)?.requesterConsentAt ?? null}
                        labels={labels.requesterSignature}
                        locale={locale}
                      />
                      <RequestSignatureViewer
                        requestId={entry.id}
                        consentAt={signatureConsentById.get(entry.id)?.approverConsentAt ?? null}
                        labels={labels.approverSignature}
                        locale={locale}
                        kind="approver"
                      />
                    </div>
                    <span
                      className={cn(
                        'text-xs',
                        entry.status === 'approved' ? 'text-success' : 'text-warning'
                      )}
                    >
                      {statusLabel(entry)}
                    </span>
                  </div>
                );
              })}
            </div>
          )}
        </CardContent>
      </Card>
    </div>
  );

  return (
    <div data-testid="calendar-view">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-x-4 gap-y-2">
      <div className="flex items-center gap-1" data-testid="calendar-month-nav">
          {prevHref && (
            <Button asChild variant="ghost" size="icon" className="size-8">
              <Link href={prevHref} scroll={false} aria-label={labels.prevMonth} data-testid="calendar-prev-month">
                <ChevronLeft aria-hidden="true" className="rtl:rotate-180" />
              </Link>
            </Button>
          )}
          <div className="min-w-28 text-center text-sm font-medium text-muted-foreground" data-testid="calendar-month-label">
            {monthLabel}
          </div>
          {nextHref && (
            <Button asChild variant="ghost" size="icon" className="size-8">
              <Link href={nextHref} scroll={false} aria-label={labels.nextMonth} data-testid="calendar-next-month">
                <ChevronRight aria-hidden="true" className="rtl:rotate-180" />
              </Link>
            </Button>
          )}
      </div>
      <ul className="flex flex-wrap items-center gap-x-4 gap-y-1 text-xs text-muted-foreground" data-testid="calendar-legend">
        <li className="flex items-center gap-1.5">
          <CountTag className="bg-primary text-primary-foreground" icon={<Palmtree />} />
          {labels.legendLeave}
        </li>
        <li className="flex items-center gap-1.5">
          <CountTag className="bg-errand text-white" icon={<Briefcase />} />
          {labels.legendErrand}
        </li>
        <li className="flex items-center gap-1.5">
          <span aria-hidden="true" className="size-4 rounded-sm border border-border bg-muted/70" />
          {labels.legendDayOff}
        </li>
      </ul>
      </div>

      {renderMonth()}
    </div>
  );
}

/**
 * A day's count tag: leave (navy) or work errand (teal), each with its own icon so
 * the two never differ by colour alone. Without `value` it is the legend's swatch.
 * Icons show from `sm` up; phone cells are too narrow for icon + number twice.
 */
function CountTag({
  className,
  icon,
  value,
  testId,
}: {
  className: string;
  icon: React.ReactNode;
  value?: string;
  testId?: string;
}) {
  return (
    <span
      data-testid={testId}
      aria-hidden={value === undefined ? 'true' : undefined}
      className={cn(
        'inline-flex min-w-4 items-center justify-center gap-0.5 rounded-sm px-1 py-0.5 text-10 font-semibold sm:min-w-5 sm:px-1.5',
        '[&_svg]:size-3 [&_svg]:shrink-0',
        value !== undefined && '[&_svg]:hidden sm:[&_svg]:block',
        className
      )}
    >
      {icon}
      {value}
    </span>
  );
}
