import Link from 'next/link';
import { durationLabelsFrom } from '@/lib/leave/durationLabels';
import { useTranslations } from 'next-intl';
import type { ReactNode } from 'react';
import type { HomeBoard as HomeBoardData } from '@/lib/home/board';
import { formatCalendarDate } from '@/lib/leave/calendarMonth';
import { localizedLeaveTypeName } from '@/lib/i18n/format';
import { formatTimeRange } from '@/lib/leave/formatTimeRange';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { EmptyState } from '@/components/EmptyState';
import { cn } from '@/lib/utils';
import { PendingApprovalsCard, type PendingRow } from './PendingApprovalsCard';
import { RecentRequests } from './RecentRequests';
import type { TravelNote } from '../request/_components/RequestDetails';
import type { PendingExtension } from '@/lib/actions/travel';

/** This screen's copy. */
function useLabels() {
  const t = useTranslations('home');
  const tLeave = useTranslations('leave');
  const tRepl = useTranslations('replacement');
  return {
    balancesTitle: t('balancesTitle'),
    recentTitle: t('recentTitle'),
    teamTitle: t('teamTitle'),
    managerLabel: t('managerLabel'),
    teammatesLabel: t('teammatesLabel'),
    rolesLabel: t('rolesLabel'),
    titleLabel: t('titleLabel'),
    upcomingLabel: t('upcomingLabel'),
    noUpcoming: t('noUpcoming'),
    noTeam: t('noTeam'),
    coveringTitle: tRepl('coveringTitle'),
    coveringFor: tRepl('coveringFor'),
    ...durationLabelsFrom(tLeave), // provides days/hours/minutes/and
    pulsePresent: t('pulsePresent'),
    pulseOnLeave: t('pulseOnLeave'),
    pulseErrand: t('pulseErrand'),
    pulsePending: t('pulsePending'),
    nextHolidayTitle: t('nextHolidayTitle'),
    noHoliday: t('noHoliday'),
    alternatingTitle: t('alternatingTitle'),
  };
}

type Labels = ReturnType<typeof useLabels>;

/** Pre-formatted pulse band figures (server-side, locale digits). */
export type PulseCards = {
  present: string;
  presentOf: string;
  /** 0..1 for the progress bar. */
  presentRatio: number;
  onLeave: string;
  onLeaveSplit: string;
  errand: string;
  errandSplit: string;
  pending: string;
  pendingSub: string;
};

type UsageRow = {
  id: string;
  name: string;
  /** "<b>{left}</b> remaining" */
  remaining: ReactNode;
};

type Props = {
  board: HomeBoardData;
  locale: string;
  /** Company day length — balances and durations are stored in minutes. */
  hoursPerDay: number;
  /** FR-70/72: procurement's transport and note on the caller's booked trips. */
  travelBookings: Record<string, TravelNote>;
  /** Approvers only; null when the read failed (cards then show "—"). */
  pulse: PulseCards | null;
  pending: {
    rows: PendingRow[];
    total: string;
    count: number;
    /** FR-70: trip extensions waiting for HR. */
    extensions: PendingExtension[];
  } | null;
  usage: UsageRow[];
  /** FR-76: false for security staff without Employee — no My Recent Requests, no My Balances. */
  timeOff: boolean;
  nextHoliday: { name: string; month: string; day: string; when: string } | null;
  /** Every-other-week days off, soonest first; [] hides the card. */
  alternating: { weekday: number; off: boolean; status: string; next: string | null }[];
  /** Requests where this person is the named cover (D15: never a surprise). */
  coverDuties: {
    requestId: string;
    employeeName: string;
    startDate: string;
    endDate: string;
    unit: 'day' | 'hour';
    startTime: string | null;
    endTime: string | null;
  }[];
};

function Bar({ ratio, className }: { ratio: number; className?: string }) {
  const pct = Math.round(Math.min(Math.max(ratio, 0), 1) * 100);
  return (
    <div className={cn('h-1.5 overflow-hidden rounded-full bg-muted', className)}>
      <div className="h-full rounded-full bg-primary" style={{ width: `${pct}%` }} />
    </div>
  );
}

function PulseCard({
  label,
  value,
  sub,
  children,
  tinted,
}: {
  label: string;
  value: string;
  sub: string;
  children?: ReactNode;
  tinted?: boolean;
}) {
  return (
    <div
      className={cn(
        'h-full rounded-xl border px-[18px] py-4 shadow-sm',
        tinted ? 'border-primary/30 bg-secondary transition-colors hover:bg-primary/10' : 'bg-card'
      )}
    >
      <p className={cn('text-13', tinted ? 'font-semibold text-primary' : 'text-muted-foreground')}>
        {label}
      </p>
      <p
        className={cn(
          'mt-1 text-3xl font-bold leading-tight',
          tinted && 'text-secondary-foreground'
        )}
      >
        {value}
      </p>
      {children}
      <p className="mt-1 truncate text-xs text-muted-foreground">{sub}</p>
    </div>
  );
}

export function HomeBoard({
  board,
  locale,
  hoursPerDay,
  travelBookings,
  pulse,
  pending,
  usage,
  timeOff,
  nextHoliday,
  alternating,
  coverDuties,
}: Props) {
  const labels = useLabels();
  const manager = board.directory.find((member) => member.relation === 'manager');
  const teammates = board.directory.filter((member) => member.relation === 'teammate');
  const none = '—';

  const formatDate = (date: string) => formatCalendarDate(date, locale);
  const titleFor = (member: HomeBoardData['directory'][number]) =>
    locale === 'fa'
      ? member.departmentNameFa ?? member.departmentNameEn ?? '—'
      : member.departmentNameEn ?? member.departmentNameFa ?? '—';

  return (
    <>
      {/* Pulse band — approvers (admin, hr, manager). Scoped server-side. */}
      {board.showApprovals && (
        <div className="grid grid-cols-2 gap-3.5 lg:grid-cols-4" data-testid="home-pulse">
          <PulseCard
            label={labels.pulsePresent}
            value={pulse?.present ?? none}
            sub={pulse?.presentOf ?? none}
          >
            <Bar ratio={pulse?.presentRatio ?? 0} className="mt-2" />
          </PulseCard>
          <PulseCard
            label={labels.pulseOnLeave}
            value={pulse?.onLeave ?? none}
            sub={pulse?.onLeaveSplit ?? none}
          />
          <PulseCard
            label={labels.pulseErrand}
            value={pulse?.errand ?? none}
            sub={pulse?.errandSplit ?? none}
          />
          <Link
            href={`/${locale}/manage/approvals`}
            data-testid="home-approvals-card"
            className="block rounded-xl focus-visible:outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50"
          >
            <PulseCard
              tinted
              label={labels.pulsePending}
              value={pulse?.pending ?? String(board.pendingCount)}
              sub={pulse?.pendingSub ?? none}
            />
          </Link>
        </div>
      )}

      <div className="grid items-start gap-5 lg:grid-cols-[minmax(0,1fr)_340px]">
        <div className="flex min-w-0 flex-col gap-5">
          {pending && (
            <PendingApprovalsCard
              rows={pending.rows}
              total={pending.total}
              count={pending.count}
              extensions={pending.extensions}
              locale={locale}
              hoursPerDay={hoursPerDay}
            />
          )}

          {timeOff && (
            <Card>
              <CardHeader>
                <CardTitle>{labels.recentTitle}</CardTitle>
              </CardHeader>
              <CardContent>
                <RecentRequests
                  requests={board.recent}
                  locale={locale}
                  hoursPerDay={hoursPerDay}
                  travelBookings={travelBookings}
                />
              </CardContent>
            </Card>
          )}

          {/* Non-approvers keep the My Team panel. */}
          {!board.showApprovals && (
            <Card>
              <CardHeader>
                <CardTitle>{labels.teamTitle}</CardTitle>
              </CardHeader>
              <CardContent>
                {board.directory.length === 0 ? (
                  <EmptyState message={labels.noTeam} />
                ) : (
                  <div className="space-y-4" data-testid="home-my-team">
                    {manager && (
                      <section>
                        <h3 className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
                          {labels.managerLabel}
                        </h3>
                        <TeamMemberRow
                          member={manager}
                          title={titleFor(manager)}
                          labels={labels}
                          locale={locale}
                        />
                      </section>
                    )}

                    <section>
                      <h3 className="text-xs font-semibold uppercase tracking-wide text-muted-foreground">
                        {labels.teammatesLabel}
                      </h3>
                      {teammates.length === 0 ? (
                        <p className="mt-2 text-sm text-muted-foreground">{labels.noTeam}</p>
                      ) : (
                        <div className="mt-2 divide-y divide-border">
                          {teammates.map((member) => (
                            <TeamMemberRow
                              key={member.id}
                              member={member}
                              title={titleFor(member)}
                              labels={labels}
                              locale={locale}
                            />
                          ))}
                        </div>
                      )}
                    </section>
                  </div>
                )}
              </CardContent>
            </Card>
          )}
        </div>

        <aside className="flex min-w-0 flex-col gap-5">
          {/* Named as someone's cover — D15 surfaces it here instead of gating approval. */}
          {coverDuties.length > 0 && (
            <Card className="border-primary/30 bg-primary/5" data-testid="home-covering">
              <CardHeader>
                <CardTitle className="text-primary">{labels.coveringTitle}</CardTitle>
              </CardHeader>
              <CardContent>
                <ul className="space-y-1 text-sm text-primary/90">
                  {/* An hourly cover is one date plus a window — rendering the same
                      date twice with no hours read as a full day off. */}
                  {coverDuties.map((duty) => (
                    <li key={duty.requestId}>
                      {labels.coveringFor} <bdi>{duty.employeeName}</bdi> -{' '}
                      {duty.unit === 'hour'
                        ? `${formatDate(duty.startDate)} - ${formatTimeRange(duty.startTime, duty.endTime, locale)}`
                        : duty.startDate === duty.endDate
                          ? formatDate(duty.startDate)
                          : `${formatDate(duty.startDate)} — ${formatDate(duty.endDate)}`}
                    </li>
                  ))}
                </ul>
              </CardContent>
            </Card>
          )}

          {timeOff && (
            <Card className="gap-4 px-5 py-5" data-testid="home-balances">
              <h2 className="text-base font-semibold">{labels.balancesTitle}</h2>
              {usage.length === 0 ? (
                <EmptyState message="—" />
              ) : (
                <ul className="space-y-4">
                  {usage.map((u) => (
                    <li
                      key={u.id}
                      data-testid={`home-balance-${u.id}`}
                      className="flex flex-wrap items-baseline justify-between gap-x-3 gap-y-0.5"
                    >
                      <span className="text-sm text-muted-foreground">{u.name}</span>
                      {/* Wraps under the name when the card is too narrow for one line. */}
                      <span className="min-w-0 text-sm text-muted-foreground">{u.remaining}</span>
                    </li>
                  ))}
                </ul>
              )}
            </Card>
          )}

          <Card className="flex-row items-center gap-4 px-5 py-5" data-testid="home-next-holiday">
            {nextHoliday ? (
              <>
                <div
                  aria-hidden="true"
                  className="w-14 shrink-0 overflow-hidden rounded-md border text-center"
                >
                  <div className="truncate bg-primary px-1 py-0.5 text-11 text-primary-foreground">
                    {nextHoliday.month}
                  </div>
                  <div className="py-1 text-2xl font-bold leading-tight">{nextHoliday.day}</div>
                </div>
                <div className="min-w-0">
                  <p className="text-xs text-muted-foreground">{labels.nextHolidayTitle}</p>
                  <p className="font-semibold">{nextHoliday.name}</p>
                  <p className="text-xs text-muted-foreground">{nextHoliday.when}</p>
                </div>
              </>
            ) : (
              <div>
                <p className="text-xs text-muted-foreground">{labels.nextHolidayTitle}</p>
                <p className="text-sm text-muted-foreground">{labels.noHoliday}</p>
              </div>
            )}
          </Card>

          {alternating.length > 0 && (
            <Card className="gap-3 px-5 py-5" data-testid="home-alternating-day-off">
              <h2 className="text-xs text-muted-foreground">{labels.alternatingTitle}</h2>
              <ul className="space-y-3">
                {alternating.map((d) => (
                  <li key={d.weekday} data-testid={`home-alternating-${d.weekday}`} className="flex gap-2.5">
                    <span
                      aria-hidden="true"
                      className={cn('mt-1.5 size-2 shrink-0 rounded-full', d.off ? 'bg-primary' : 'bg-muted-foreground/40')}
                    />
                    <div className="min-w-0">
                      <p className="font-semibold">{d.status}</p>
                      {d.next && <p className="text-xs text-muted-foreground">{d.next}</p>}
                    </div>
                  </li>
                ))}
              </ul>
            </Card>
          )}
        </aside>
      </div>
    </>
  );
}

function TeamMemberRow({
  member,
  title,
  labels,
  locale,
}: {
  member: HomeBoardData['directory'][number];
  title: string;
  labels: Labels;
  locale: string;
}) {
  // Role names are English in both languages (FR-55 D11).
  const tRoles = useTranslations('roles');
  const roleText = member.roles.map((r) => (tRoles.has(r) ? tRoles(r) : r)).join(', ') || '—';

  return (
    <div className="py-3 first:pt-2 last:pb-0" data-testid={`team-member-${member.id}`}>
      <div className="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between">
        <div className="min-w-0">
          <div className="text-sm font-semibold text-foreground">{member.fullName}</div>
          <div className="mt-1 flex flex-wrap gap-x-4 gap-y-1 text-xs text-muted-foreground">
            <span>
              {labels.rolesLabel}: <bdi data-testid={`team-member-roles-${member.id}`}>{roleText}</bdi>
            </span>
            <span>
              {labels.titleLabel}: {title}
            </span>
            {member.managerName && member.relation !== 'manager' && (
              <span>
                {labels.managerLabel}: {member.managerName}
              </span>
            )}
          </div>
        </div>

        <div className="sm:min-w-56">
          <div className="text-xs font-semibold text-muted-foreground">
            {labels.upcomingLabel}
          </div>
          {member.upcomingTimeOff.length === 0 ? (
            <p className="mt-1 text-xs text-muted-foreground">{labels.noUpcoming}</p>
          ) : (
            <div className="mt-1 space-y-1.5">
              {member.upcomingTimeOff.map((leave) => {
                const typeName = localizedLeaveTypeName(
                  { name_fa: leave.leave_type_name_fa, name_en: leave.leave_type_name_en },
                  locale
                );
                const color = leave.leave_type_color ?? '#64748b';
                return (
                  <div key={leave.id} className="flex items-center gap-2 text-xs">
                    <span
                      className="h-2 w-2 shrink-0 rounded-full"
                      style={{ backgroundColor: color }}
                    />
                    <span className="text-muted-foreground">
                      {formatCalendarDate(leave.start_date, locale)}
                      {leave.start_date !== leave.end_date
                        ? ` — ${formatCalendarDate(leave.end_date, locale)}`
                        : ''}{' '}
                      - {typeName}
                    </span>
                  </div>
                );
              })}
            </div>
          )}
        </div>
      </div>
    </div>
  );
}
