/**
 * Home = role-aware dashboard (FR-20; 2026-10 redesign). Approvers (admin, hr,
 * manager) get today's pulse band and the pending queue with inline decisions;
 * everyone gets their balance usage, the next official holiday and their recent
 * requests. Request entry points live on the Request page, not here.
 */

export const dynamic = 'force-dynamic';

import { timed } from '@/lib/perf/timing';
import { Suspense } from 'react';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { getCachedUser, getCachedRoles, getCachedProfile, getCachedPermissions, getCachedAbsenceWatch } from '@/lib/auth/context';
import { getApprovalCapabilities } from '@/lib/auth/approval-capabilities';
import { homeAbsencesBoard } from '@/lib/nav/tabs';
import { canEditOwnPersonalInfo } from '@/lib/employees/editCapabilities';
import { getPendingApprovalsCached } from '@/lib/leave/pendingApprovalsCache';
import { getCalendarEntries } from '@/lib/actions/leave/calendar';
import { getWorkSettings } from '@/lib/actions/leave/reference';
import { getMyLeaveRequests, getMyCoverDuties, getMyHomeDismissals } from '@/lib/actions/leave/requests';
import { getMyTravelBookings, listPendingExtensions } from '@/lib/actions/travel';
import { getMyTeamDirectory } from '@/lib/actions/team-directory';
import {
  getMyBalanceUsage,
  getNextHoliday,
  getTodayPulse,
} from '@/lib/actions/home';
import { APP_TIME_ZONE, nowInAppTz, todayInAppTz } from '@/lib/appDate';
import { buildHomeBoard } from '@/lib/home/board';
import { daysAgo, shortStaffedOthers } from '@/lib/home/pulse';
import { durationLabelsFrom } from '@/lib/leave/durationLabels';
import { formatDuration } from '@/lib/leave/duration';
import { balanceFigures } from '@/lib/leave/approvalSummary';
import { formatCalendarDate } from '@/lib/leave/calendarMonth';
import { formatTimeRange } from '@/lib/leave/formatTimeRange';
import { formatNumber, localizedLeaveTypeName } from '@/lib/i18n/format';
import { WORK_SETTINGS_FALLBACK } from '@/lib/leave/workSettings';
import { alternatingDaysOff } from '@/lib/leave/weekend';
import { HomeBoard, type PulseCards } from './HomeBoard';
import { ProfileReminderCard } from './ProfileReminderCard';
import { GreySignatureCard } from './GreySignatureCard';
import { ClearanceAwaitingCard } from './ClearanceAwaitingCard';
import { TravelBookingCard } from './TravelBookingCard';
import { ErpWorkCard } from './ErpWorkCard';
import { SalesDeadlinesCard } from './SalesDeadlinesCard';
import { ReplacementSignoffCard } from './ReplacementSignoffCard';
import { createClient } from '@/lib/supabase/server';
import type { PendingRow } from './PendingApprovalsCard';
import { NewRequestsBanner } from '../_components/NewRequestsBanner';
import { BoardSkeleton } from '@/components/Skeletons';
import { Skeleton } from '@/components/ui/skeleton';
import { getUpcomingAbsences } from '@/lib/actions/absences';
import { upcomingAbsenceWindow, UPCOMING_ABSENCE_DAYS } from '@/lib/absences/upcoming';
import { filterWatched, watchedSections } from '@/lib/absences/watch';
import { UpcomingAbsences } from '../absences/UpcomingAbsences';

type Props = {
  params: Promise<{ locale: string }>;
};

/** Most pending rows shown inline; the rest are one link away. */
const PENDING_ROWS = 5;

function greetingKey(at: Date = new Date()) {
  const hour = Number(
    new Intl.DateTimeFormat('en-US', { timeZone: APP_TIME_ZONE, hour: 'numeric', hourCycle: 'h23' }).format(at)
  );
  if (hour >= 5 && hour < 12) return 'greetingMorning' as const;
  if (hour >= 12 && hour < 16) return 'greetingNoon' as const;
  if (hour >= 16 && hour < 20) return 'greetingEvening' as const;
  return 'greetingNight' as const;
}

// ── async child that owns all data fetching ────────────────────────────────
async function HomeBoardData({
  locale,
  userId,
  absences,
}: {
  locale: string;
  userId: string;
  /** Rendered right after the greeting (owner, 2026-11-02). */
  absences: React.ReactNode;
}) {
  const [t, tLeave, tRepl, tErrand, tSummary, roles, capabilities] = await Promise.all([
    getTranslations('home'),
    getTranslations('leave'),
    getTranslations('replacement'),
    getTranslations('errand'),
    getTranslations('approvals.summary'),
    getCachedRoles(userId),
    getApprovalCapabilities(),
  ]);
  const canApprove = capabilities.canApprove;
  // FR-76: security staff without Employee have no requests or balances, so neither card.
  // Live roles (capabilities), not the token claim.
  const timeOff = capabilities.timeOff;

  // Upcoming time off for the team directory (non-approvers only). "Today" in
  // the company timezone, not the server's (UTC).
  const now = nowInAppTz();
  const today = todayInAppTz();
  const rangeEnd = new Date(
    Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate() + 90)
  )
    .toISOString()
    .slice(0, 10);

  // One parallel burst.
  const [
    profile,
    requestsRes,
    usageRes,
    calendarRes,
    directoryRes,
    approvalsRes,
    workSettingsRes,
    coverDutiesRes,
    pulseRes,
    holiday,
    travelBookings,
    dismissedIds,
    pendingExtensions,
  ] = await timed('home-page-data', () => Promise.all([
    timed('home.profile', () => getCachedProfile(userId)),
    timeOff ? timed('home.requests', () => getMyLeaveRequests()) : Promise.resolve(null),
    timeOff ? timed('home.balance-usage', () => getMyBalanceUsage()) : Promise.resolve(null),
    canApprove ? Promise.resolve(null) : timed('home.calendar', () => getCalendarEntries(today, rangeEnd)),
    canApprove ? Promise.resolve(null) : timed('home.directory', () => getMyTeamDirectory()),
    canApprove ? timed('home.approvals', () => getPendingApprovalsCached()) : Promise.resolve(null),
    // Balances and durations are stored in minutes; rendering them as days and
    // hours needs the company day length.
    timed('home.work-settings', () => getWorkSettings()),
    // Requests this person is the named cover for, over the same 90-day window.
    timed('home.cover-duties', () => getMyCoverDuties(today, rangeEnd)),
    canApprove ? timed('home.pulse', () => getTodayPulse()) : Promise.resolve(null),
    timed('home.holiday', () => getNextHoliday()),
    // FR-72: procurement's note under "Show more", and rejected requests removed from Home.
    timed('home.travel', () => getMyTravelBookings()),
    timed('home.dismissals', () => getMyHomeDismissals()),
    // FR-70: trip extensions HR decides ([] for anyone who does not act as travel HR).
    canApprove ? timed('home.extensions', () => listPendingExtensions()) : Promise.resolve([]),
  ]));

  const workSettings = workSettingsRes.ok ? workSettingsRes.settings : WORK_SETTINGS_FALLBACK;
  const hoursPerDay = workSettings.hoursPerDay;
  const durationLabels = durationLabelsFrom(tLeave);
  const duration = (minutes: number) => formatDuration(minutes, hoursPerDay, locale, durationLabels);
  const num = (n: number) => formatNumber(n, locale);
  const date = (iso: string) => formatCalendarDate(iso, locale);

  const pending = approvalsRes?.ok ? approvalsRes.requests : [];
  // Extensions count as waiting on this person too (Home card and the pulse figure).
  const pendingCount = pending.length + pendingExtensions.length;

  const board = buildHomeBoard({
    roles,
    canApprove,
    requests: requestsRes?.ok ? requestsRes.requests : [],
    team: calendarRes?.ok ? calendarRes.entries : [],
    directory: directoryRes?.ok ? directoryRes.members : [],
    pendingCount,
    today,
    workSettings,
    dismissedIds,
  });

  // ── pulse band ───────────────────────────────────────────────────────────
  let pulse: PulseCards | null = null;
  const pulseData = pulseRes?.ok ? pulseRes.pulse : null;
  if (pulseData) {
    const oldest = pending.reduce<number | null>((max, r) => {
      const d = daysAgo(r.submitted_at, today);
      return max === null || d > max ? d : max;
    }, null);
    pulse = {
      present: num(pulseData.present),
      presentOf: t('pulsePresentOf', { present: num(pulseData.present), total: num(pulseData.total) }),
      presentRatio: pulseData.total > 0 ? pulseData.present / pulseData.total : 0,
      onLeave: num(pulseData.onLeave),
      onLeaveSplit:
        pulseData.onLeaveByType.length > 0
          ? pulseData.onLeaveByType
              .map((b) => `${localizedLeaveTypeName(b, locale)} ${num(b.count)}`)
              .join('، ')
          : t('pulseNone'),
      errand: num(pulseData.errandDaily + pulseData.errandHourly),
      errandSplit: t('pulseErrandSplit', {
        daily: num(pulseData.errandDaily),
        hourly: num(pulseData.errandHourly),
      }),
      pending: num(pendingCount),
      pendingSub:
        oldest === null
          ? t('pulseNone')
          : oldest === 0
            ? t('pulseOldestToday')
            : t('pulseOldest', { days: num(oldest) }),
    };
  }

  // ── pending rows ─────────────────────────────────────────────────────────
  const shown = pending.slice(0, PENDING_ROWS);
  const pendingRows: PendingRow[] = shown.map((r) => {
    const typeName =
      r.kind === 'errand'
        ? tErrand('badge')
        : localizedLeaveTypeName({ name_fa: r.leave_type_name_fa, name_en: r.leave_type_name_en }, locale);
    const dates =
      r.unit === 'hour'
        ? `${date(r.start_date)} ${formatTimeRange(r.start_time, r.end_time, locale) ?? ''}`.trim()
        : r.start_date === r.end_date
          ? date(r.start_date)
          : `${date(r.start_date)} — ${date(r.end_date)}`;
    const departmentName =
      locale === 'fa'
        ? r.department_name_fa ?? r.department_name_en
        : r.department_name_en ?? r.department_name_fa;
    const others = pulseData
      ? shortStaffedOthers({ departmentId: r.department_id, employeeId: r.employee_id, pulse: pulseData })
      : null;
    // Same figures as the approve dialog (FR-92): the result may be negative.
    const figures = balanceFigures(r);
    return {
      id: r.id,
      employeeId: r.employee_id,
      employeeName: r.employee_name,
      departmentName: departmentName ?? null,
      summary: [typeName, dates, duration(r.requested_minutes)].join(' ، '),
      cover: r.replacement_name ? `${tRepl('coverLabel')}: ${r.replacement_name}` : null,
      balanceAfter: figures ? (
        <>
          {figures.afterMinutes === null ? tSummary('insufficientBalance') : t.rich('balanceAfter', { value: duration(figures.afterMinutes), bdi: (c) => <bdi>{c}</bdi> })}
          {figures.overdraftMinutes > 0 && (
            <> - {tSummary('overdraft', { value: `⁨${duration(figures.overdraftMinutes)}⁩` })}</>
          )}
          {figures.unpaidMinutes > 0 && (
            <> - {tSummary('unpaid', { value: `⁨${duration(figures.unpaidMinutes)}⁩` })}</>
          )}
        </>
      ) : null,
      warning:
        others !== null && departmentName
          ? t('shortStaffed', { count: num(others), department: departmentName })
          : null,
      rejectionSteps: r.rejection_steps,
      canReject: r.can_reject,
      request: r,
      approveOptions: {
        steps: r.decision_steps,
        hasNaturalStep: r.natural_step !== null,
        canOverride: r.can_override,
        perDiemNatural: r.per_diem_natural,
        perDiemOverride: r.per_diem_override,
        travel: r.travel,
      },
    };
  });

  // ── my balance ───────────────────────────────────────────────────────────
  // Only the remaining amount (owner, 2026-10-07). Types without a balance
  // (unpaid leave) have nothing to show, so they are left out.
  const usage = (usageRes?.ok ? usageRes.usage : [])
    .filter((u) => u.hasBalance)
    .map((u) => ({
      id: u.leaveTypeId,
      name: localizedLeaveTypeName(u, locale),
      remaining: t.rich('balanceRemaining', {
        left: duration(u.leftMinutes),
        b: (chunks) => (
          <b className="font-bold text-foreground">
            <bdi>{chunks}</bdi>
          </b>
        ),
      }),
    }));

  // ── next holiday ─────────────────────────────────────────────────────────
  const nextHoliday = holiday
    ? {
        name: localizedLeaveTypeName(holiday, locale),
        month: formatCalendarDate(holiday.date, locale, 'MMMM'),
        day: formatCalendarDate(holiday.date, locale, 'D'),
        when:
          daysAgo(today, holiday.date) === 0
            ? t('holidayToday', { weekday: formatCalendarDate(holiday.date, locale, 'dddd') })
            : t('holidayIn', {
                weekday: formatCalendarDate(holiday.date, locale, 'dddd'),
                days: num(daysAgo(today, holiday.date)),
              }),
      }
    : null;

  // ── every-other-week day off (e.g. Thursday) ─────────────────────────────
  // One line per configured day: whether its coming occurrence (today when
  // today is that day) is off, and the next off date when it is not.
  const alternating = alternatingDaysOff(today, workSettings).map((d) => {
    const weekday = formatCalendarDate(d.upcoming, locale, 'dddd');
    const isToday = d.upcoming === today;
    const status = isToday
      ? t(d.upcomingOff ? 'alternatingTodayOff' : 'alternatingTodayWork', { weekday })
      : t(d.upcomingOff ? 'alternatingUpcomingOff' : 'alternatingUpcomingWork', { weekday, date: date(d.upcoming) });
    return {
      weekday: d.weekday,
      off: d.upcomingOff,
      status,
      next: d.upcomingOff ? null : t('alternatingNextOff', { weekday, date: date(d.nextOff) }),
    };
  });

  return (
    <div className="flex flex-col gap-5" data-testid="home-board">
      {canApprove && <NewRequestsBanner currentIds={pending.map((r) => r.id)} />}
      <div>
        <p className="text-13 text-muted-foreground">
          {formatCalendarDate(today, locale, 'dddd D MMMM YYYY')}
        </p>
        <h1 className="mt-1 text-2xl font-bold tracking-tight">
          {t.rich(greetingKey(), {
            name: profile?.full_name ?? '',
            bdi: (chunks) => <bdi>{chunks}</bdi>,
          })}
        </h1>
      </div>
      {absences}
      <HomeBoard
        board={board}
        locale={locale}
        hoursPerDay={hoursPerDay}
        travelBookings={travelBookings}
        pulse={pulse}
        pending={
          board.showApprovals
            ? { rows: pendingRows, total: num(pendingCount), count: pendingCount, extensions: pendingExtensions }
            : null
        }
        usage={usage}
        timeOff={timeOff}
        nextHoliday={nextHoliday}
        alternating={alternating}
        coverDuties={
          coverDutiesRes.ok
            ? coverDutiesRes.duties.map((d) => ({
                requestId: d.requestId,
                employeeName: d.employeeName,
                startDate: d.startDate,
                endDate: d.endDate,
                unit: d.unit,
                startTime: d.startTime,
                endTime: d.endTime,
              }))
            : []
        }
      />
    </div>
  );
}

// ── FR-52/53 nudge: two tiny own-row reads, streamed separately ─────────────
async function ProfileReminder({ locale, userId }: { locale: string; userId: string }) {
  const supabase = await createClient();
  const [{ data: info }, { count }] = await timed('home.profile-reminder', () => Promise.all([
    supabase.from('employee_personal_info').select('complete').eq('employee_id', userId).maybeSingle(),
    supabase.from('user_signatures').select('user_id', { count: 'exact', head: true }).eq('user_id', userId),
  ]));
  // FR-63: only someone who may edit their own personal information
  // (personal_info_own) is asked to complete it; everyone else's is kept up to date by HR.
  const needsInfo = info && canEditOwnPersonalInfo(await getCachedPermissions(userId)) ? !info.complete : false;
  const needsSignature = count === 0;
  // A saved signature may still have a grey background (checked in the browser).
  if (!needsInfo && !needsSignature) return <GreySignatureCard userId={userId} />;
  return (
    <>
      <ProfileReminderCard locale={locale} needsInfo={needsInfo} needsSignature={needsSignature} />
      {!needsSignature && <GreySignatureCard userId={userId} />}
    </>
  );
}

// ── FR-56/75: absence watchers with the Home tile see who is out next ──────
// Owner, 2026-11-02: only the next 30 days, no day picker, and only the request
// types the watcher follows (Manage › Approval steps).
async function HomeAbsences({ locale, userId }: { locale: string; userId: string }) {
  const watch = await getCachedAbsenceWatch(userId);
  if (!homeAbsencesBoard(watch)) return null;
  const ahead = upcomingAbsenceWindow(todayInAppTz());
  const upcoming = await timed('home.absences', () => getUpcomingAbsences(ahead.from, ahead.to));
  return upcoming.ok ? (
    <div data-testid="home-absences">
      {/* The function already filters a watcher's rows; this also filters an admin's (who gets all). */}
      <UpcomingAbsences
        absences={filterWatched(upcoming.absences, watch)}
        days={UPCOMING_ABSENCE_DAYS}
        locale={locale}
        sections={watchedSections(watch)}
      />
    </div>
  ) : (
    <p role="alert" className="text-sm text-destructive" data-testid="home-absences">
      {upcoming.error}
    </p>
  );
}

// ── page shell: paints instantly, all data streams in via Suspense ─────────
export default async function HomePage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  // Local JWT check only — no network. The greeting needs the profile row, so
  // it lives inside the Suspense child.
  const user = await getCachedUser();
  if (!user) return null;

  return (
    <>
      <Suspense fallback={null}>
        <ProfileReminder locale={locale} userId={user.id} />
      </Suspense>
      <Suspense fallback={null}>
        <ClearanceAwaitingCard locale={locale} />
      </Suspense>
      <Suspense fallback={null}>
        <TravelBookingCard locale={locale} userId={user.id} />
      </Suspense>
      {/* FR-94: own Sales deadlines that are overdue or close (holders of the hidden module only). */}
      <Suspense fallback={null}>
        <SalesDeadlinesCard locale={locale} userId={user.id} />
      </Suspense>
      {/* FR-105: ERP assigned-work summary (holders of ERP access only). */}
      <Suspense fallback={null}>
        <ErpWorkCard locale={locale} userId={user.id} />
      </Suspense>
      {/* FR-88: sign as replacement, or answer a replacement's decline. */}
      <Suspense fallback={null}>
        <ReplacementSignoffCard locale={locale} />
      </Suspense>
      <Suspense
        fallback={
          <div className="space-y-5">
            <Skeleton className="h-8 w-44" />
            <BoardSkeleton />
          </div>
        }
      >
        <HomeBoardData
          locale={locale}
          userId={user.id}
          absences={
            <Suspense fallback={null}>
              <HomeAbsences locale={locale} userId={user.id} />
            </Suspense>
          }
        />
      </Suspense>
    </>
  );
}
