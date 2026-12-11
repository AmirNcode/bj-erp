'use client';

/**
 * HR reports (FR-37), kept basic on purpose (2026-10 redesign): one full-width
 * bar chart of approved time off by department for the period; for admin and hr
 * each row also shows today's headcount and who is off site today (a dialog
 * lists them). Merged from two side-by-side cards on 2026-12-11 (owner).
 *
 * The five tabular reports from `lib/reports/reports.ts` remain available
 * through the Excel export menu, each as CSV with a UTF-8 BOM (`buildCsv`),
 * which Excel opens directly with Persian text intact. Durations there are
 * decimal days, because HR will sum and sort them.
 */

import { useTranslations } from 'next-intl';
import { useEffect, useMemo, useRef, useState, useTransition } from 'react';
import { useRouter } from 'next/navigation';
import { Download, TriangleAlert } from 'lucide-react';
import type { CalendarEntry } from '@/lib/actions/leave/calendar';
import { downloadCsv } from '@/lib/csv/download';
import { nativeSelectClass } from '@/lib/native-select';
import { formatNumber } from '@/lib/i18n/format';
import {
  departmentTimeOff,
  buildAbsenceByDepartment,
  buildBalanceReport,
  buildHeadcount,
  buildPendingAgeing,
  buildRequestSummary,
  tableToCsvRows,
  type DepartmentTimeOffRow,
} from '@/lib/reports/reports';
import type { ReportData, JalaliMonthOption } from '@/lib/actions/reports';
import { Card } from '@/components/ui/card';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { AbsenceRow } from '../../absences/AbsencesBoard';
import { Button } from '@/components/ui/button';
import { EmptyState } from '@/components/EmptyState';
import { cn } from '@/lib/utils';

type Labels = {
  breadcrumb: string;
  title: string;
  from: string;
  to: string;
  rangeJoin: string;
  export: string;
  download: string;
  empty: string;
  lowCapacity: string;
  colDays: string;
  colHeadcount: string;
  colOffToday: string;
  /** Raw: {department}. */
  offTodayOpen: string;
  absenceChartTitle: string;
  /** Raw: {from} {to}. */
  absenceChartSub: string;
  /** Raw: {days}. */
  totalDays: string;
  /** Raw: {days}. */
  daysValue: string;
  months: Record<string, string>;
  balances: { title: string; name: string; code: string; department: string; manager: string };
  requests: {
    title: string;
    kind: string;
    status: string;
    count: string;
    days: string;
    unpaidDays: string;
  };
  absence: { title: string; department: string; people: string; requests: string; days: string };
  ageing: {
    title: string;
    name: string;
    department: string;
    submitted: string;
    waitingDays: string;
    days: string;
    waitingOn: string;
  };
  headcount: { title: string; department: string; headcount: string; joiners: string };
  kindLeave: string;
  kindErrand: string;
  statuses: Record<string, string>;
  stepLabels: Record<string, string>;
};

/** This screen's copy. */
function useLabels(): Labels {
  const t = useTranslations('reports');
  const tLeave = useTranslations('leave');
  const tReview = useTranslations('review');
  const tSteps = useTranslations('approvals.steps');
  const tNav = useTranslations('nav');
  return {
    breadcrumb: tNav('manage'),
    title: tNav('reports'),
    from: t('from'),
    to: t('to'),
    rangeJoin: t('rangeJoin'),
    export: t('export'),
    download: t('download'),
    empty: t('empty'),
    lowCapacity: t('lowCapacity'),
    colDays: t('colDays'),
    colHeadcount: t('colHeadcount'),
    colOffToday: t('colOffToday'),
    offTodayOpen: t.raw('offTodayOpen'),
    // .raw(): the dashboard fills these as the period and totals change.
    absenceChartTitle: t('absenceChartTitle'),
    absenceChartSub: t.raw('absenceChartSub'),
    totalDays: t.raw('totalDays'),
    daysValue: t.raw('daysValue'),
    months: {
      m1: t('months.m1'), m2: t('months.m2'), m3: t('months.m3'), m4: t('months.m4'),
      m5: t('months.m5'), m6: t('months.m6'), m7: t('months.m7'), m8: t('months.m8'),
      m9: t('months.m9'), m10: t('months.m10'), m11: t('months.m11'), m12: t('months.m12'),
    },
    balances: {
      title: t('balances.title'),
      name: t('balances.name'),
      code: t('balances.code'),
      department: t('balances.department'),
      manager: t('balances.manager'),
    },
    requests: {
      title: t('requests.title'),
      kind: t('requests.kind'),
      status: t('requests.status'),
      count: t('requests.count'),
      days: t('requests.days'),
      unpaidDays: t('requests.unpaidDays'),
    },
    absence: {
      title: t('absence.title'),
      department: t('absence.department'),
      people: t('absence.people'),
      requests: t('absence.requests'),
      days: t('absence.days'),
    },
    ageing: {
      title: t('ageing.title'),
      name: t('ageing.name'),
      department: t('ageing.department'),
      submitted: t('ageing.submitted'),
      waitingDays: t('ageing.waitingDays'),
      days: t('ageing.days'),
      waitingOn: t('ageing.waitingOn'),
    },
    headcount: {
      title: t('headcount.title'),
      department: t('headcount.department'),
      headcount: t('headcount.headcount'),
      joiners: t('headcount.joiners'),
    },
    kindLeave: tReview('kindLeave'),
    kindErrand: tReview('kindErrand'),
    statuses: {
      pending: tLeave('status.pending'),
      approved: tLeave('status.approved'),
      rejected: tLeave('status.rejected'),
      cancelled: tLeave('status.cancelled'),
    },
    stepLabels: {
      manager: tSteps('manager'),
      departmentManager: tSteps('departmentManager'),
      hr: tSteps('hr'),
      security: tSteps('security'),
      admin: tSteps('admin'),
    },
  };
}


type Props = {
  data: ReportData;
  months: JalaliMonthOption[];
  /**
   * Today's calendar entries (approved and pending). Null hides the headcount and
   * off-today columns: the calendar is company-wide for admin and hr only (FR-55 M10).
   */
  todayEntries: CalendarEntry[] | null;
  /** Department id → label in the UI language; `''` = no department. */
  departmentNames: Record<string, string>;
  locale: string;
};

/** One Excel button; a small menu picks which report to export. */
function ExportMenu({
  items,
  label,
}: {
  items: { id: string; title: string; disabled: boolean; onSelect: () => void }[];
  label: string;
}) {
  const [open, setOpen] = useState(false);
  const ref = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) return;
    const close = (e: MouseEvent | KeyboardEvent) => {
      if (e instanceof KeyboardEvent ? e.key === 'Escape' : !ref.current?.contains(e.target as Node)) {
        setOpen(false);
      }
    };
    document.addEventListener('mousedown', close);
    document.addEventListener('keydown', close);
    return () => {
      document.removeEventListener('mousedown', close);
      document.removeEventListener('keydown', close);
    };
  }, [open]);

  return (
    <div ref={ref} className="relative">
      <Button
        type="button"
        variant="outline"
        className="rounded-md"
        aria-haspopup="menu"
        aria-expanded={open}
        onClick={() => setOpen((v) => !v)}
        data-testid="report-export"
      >
        <Download aria-hidden="true" />
        {label}
      </Button>
      {open && (
        <ul
          role="menu"
          className="absolute end-0 z-20 mt-1 min-w-56 overflow-hidden rounded-xl border bg-popover py-1 text-sm shadow-md"
        >
          {items.map((item) => (
            <li key={item.id} role="none">
              <button
                type="button"
                role="menuitem"
                disabled={item.disabled}
                onClick={() => {
                  item.onSelect();
                  setOpen(false);
                }}
                data-testid={`report-download-${item.id}`}
                className="w-full whitespace-nowrap px-3 py-2 text-start transition-colors hover:bg-muted/60 disabled:opacity-50"
              >
                {item.title}
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

export function ReportsDashboard({ data, months, todayEntries, departmentNames, locale }: Props) {
  const labels = useLabels();
  const router = useRouter();
  const [isPending, startTransition] = useTransition();
  const num = (n: number) => formatNumber(n, locale);

  const monthLabel = (m: JalaliMonthOption) =>
    `${labels.months[`m${m.jalaliMonth}`] ?? m.jalaliMonth} ${formatNumber(m.jalaliYear, locale, { useGrouping: false })}`;

  // The range lives in the URL so a report can be linked and reloaded, and so
  // the server re-queries rather than filtering in the browser. Applies as soon
  // as either select changes.
  const applyRange = (from: string, to: string) =>
    startTransition(() => {
      router.replace(`/${locale}/manage/reports?from=${from}&to=${to}`, { scroll: false });
    });

  const tables = useMemo(() => {
    const { employees, ledger, leaveTypes, requests, hoursPerDay, today, rangeStart, rangeEnd } =
      data;
    return {
      balances: buildBalanceReport({
        employees,
        ledger,
        leaveTypes,
        hoursPerDay,
        labels: labels.balances,
      }),
      requests: buildRequestSummary({
        requests,
        hoursPerDay,
        labels: {
          ...labels.requests,
          kindLeave: labels.kindLeave,
          kindErrand: labels.kindErrand,
          statuses: labels.statuses,
        },
      }),
      absence: buildAbsenceByDepartment({
        requests,
        employees,
        hoursPerDay,
        labels: labels.absence,
      }),
      ageing: buildPendingAgeing({
        requests,
        employees,
        today,
        hoursPerDay,
        labels: { ...labels.ageing, stepLabels: labels.stepLabels },
      }),
      headcount: buildHeadcount({
        employees,
        rangeStart,
        rangeEnd,
        labels: labels.headcount,
      }),
    };
  }, [data, labels]);

  const rows = useMemo(
    () =>
      departmentTimeOff({
        requests: data.requests,
        employees: data.employees,
        hoursPerDay: data.hoursPerDay,
        today: data.today,
        todayEntries,
        departmentName: (id) => departmentNames[id] ?? departmentNames[''] ?? '—',
      }),
    [data, todayEntries, departmentNames]
  );
  const showToday = todayEntries !== null;
  const maxDays = rows.reduce((m, r) => Math.max(m, r.days), 0);
  const totalAbsence = Math.round(rows.reduce((sum, r) => sum + r.days, 0) * 100) / 100;
  const personnelNo = useMemo(
    () => new Map(data.employees.map((e) => [e.id, e.personnelNo])),
    [data.employees]
  );
  const [openRow, setOpenRow] = useState<DepartmentTimeOffRow | null>(null);

  const fromMonth = months.find((m) => m.gregorianStart === data.rangeStart);
  const toMonth = months.find((m) => m.gregorianEnd === data.rangeEnd);

  const stem = `bj-${data.rangeStart}-${data.rangeEnd}`;
  const exportItems = [
    { id: 'balances', title: labels.balances.title, table: tables.balances, file: 'balances' },
    { id: 'requests', title: labels.requests.title, table: tables.requests, file: 'requests' },
    { id: 'absence', title: labels.absence.title, table: tables.absence, file: 'absence' },
    { id: 'ageing', title: labels.ageing.title, table: tables.ageing, file: 'waiting' },
    { id: 'headcount', title: labels.headcount.title, table: tables.headcount, file: 'headcount' },
  ].map((r) => ({
    id: r.id,
    title: r.title,
    disabled: r.table.rows.length === 0,
    onSelect: () => downloadCsv(tableToCsvRows(r.table), `${stem}-${r.file}.csv`),
  }));

  const selectClass = cn(nativeSelectClass, 'h-9 w-auto rounded-md bg-card');

  return (
    <div className="flex flex-col gap-5" data-testid="reports-dashboard">
      <div className="flex flex-col gap-3 lg:flex-row lg:items-end lg:justify-between">
        <div>
          <p className="text-xs text-muted-foreground">{labels.breadcrumb}</p>
          <h1 className="text-2xl font-bold tracking-tight">{labels.title}</h1>
        </div>
        <div className={cn('flex flex-wrap items-center gap-2', isPending && 'opacity-70')}>
          <select
            aria-label={labels.from}
            value={data.rangeStart}
            onChange={(e) => applyRange(e.target.value, data.rangeEnd)}
            className={selectClass}
            data-testid="report-from"
          >
            {months.map((m) => (
              <option key={m.gregorianStart} value={m.gregorianStart}>
                {monthLabel(m)}
              </option>
            ))}
          </select>
          <span className="text-sm text-muted-foreground">{labels.rangeJoin}</span>
          <select
            aria-label={labels.to}
            value={data.rangeEnd}
            onChange={(e) => applyRange(data.rangeStart, e.target.value)}
            className={selectClass}
            data-testid="report-to"
          >
            {months.map((m) => (
              <option key={m.gregorianEnd} value={m.gregorianEnd}>
                {monthLabel(m)}
              </option>
            ))}
          </select>
          <ExportMenu items={exportItems} label={labels.export} />
        </div>
      </div>

      <Card className="gap-4 px-[22px] py-5" data-testid="report-absence-chart">
        <div className="flex items-start justify-between gap-3">
          <div>
            <h2 className="text-base font-semibold">{labels.absenceChartTitle}</h2>
            <p className="text-13 text-muted-foreground">
              {labels.absenceChartSub
                .replace('{from}', fromMonth ? monthLabel(fromMonth) : data.rangeStart)
                .replace('{to}', toMonth ? monthLabel(toMonth) : data.rangeEnd)}
            </p>
          </div>
          <span className="whitespace-nowrap text-sm font-semibold">
            {labels.totalDays.replace('{days}', num(totalAbsence))}
          </span>
        </div>
        {rows.length === 0 ? (
          <EmptyState message={labels.empty} />
        ) : (
          <ul
            className={cn(
              'grid items-center gap-x-4 gap-y-3 text-sm',
              // Phones drop the bar so the full department name keeps its room.
              showToday
                ? 'grid-cols-[minmax(0,1fr)_auto_auto_auto] sm:grid-cols-[minmax(0,15rem)_minmax(2.5rem,1fr)_auto_auto_auto]'
                : 'grid-cols-[minmax(0,1fr)_auto] sm:grid-cols-[minmax(0,15rem)_minmax(2.5rem,1fr)_auto]'
            )}
          >
            <li aria-hidden="true" className="contents text-xs font-medium text-muted-foreground">
              <span />
              <span className="hidden sm:block" />
              <span className="text-end">{labels.colDays}</span>
              {showToday && <span className="text-end">{labels.colHeadcount}</span>}
              {showToday && (
                <span className="text-end" data-testid="report-off-today-header">
                  {labels.colOffToday}
                </span>
              )}
            </li>
            {rows.map((row) => {
              const off = row.offToday?.length ?? 0;
              return (
                <li key={row.id} className="contents" data-testid={`report-dept-${row.id || 'none'}`}>
                  <span className="min-w-0 break-words">{row.department}</span>
                  <span className="hidden h-3.5 sm:block">
                    {row.days > 0 && (
                      <span
                        className="block h-full rounded-[3px] bg-primary"
                        style={{ width: `${maxDays > 0 ? Math.max((row.days / maxDays) * 100, 2) : 0}%` }}
                      />
                    )}
                  </span>
                  <span className="whitespace-nowrap text-end tabular-nums text-muted-foreground">
                    {labels.daysValue.replace('{days}', num(row.days))}
                  </span>
                  {showToday && (
                    <span className="text-end tabular-nums text-muted-foreground">{num(row.headcount ?? 0)}</span>
                  )}
                  {showToday && (
                    <span
                      className={cn(
                        'flex items-center justify-end gap-1 tabular-nums',
                        row.low ? 'text-warning' : 'text-muted-foreground'
                      )}
                      title={row.low ? labels.lowCapacity : undefined}
                    >
                      {row.low && <TriangleAlert aria-label={labels.lowCapacity} className="size-3.5 shrink-0" />}
                      {off > 0 ? (
                        <button
                          type="button"
                          onClick={() => setOpenRow(row)}
                          aria-label={labels.offTodayOpen.replace('{department}', row.department)}
                          className="rounded-sm font-semibold underline underline-offset-2 hover:text-primary focus-visible:outline-2 focus-visible:outline-ring"
                          data-testid="report-off-today"
                        >
                          {num(off)}
                        </button>
                      ) : (
                        num(0)
                      )}
                    </span>
                  )}
                </li>
              );
            })}
          </ul>
        )}
      </Card>

      <OffTodayDialog
        row={openRow}
        onClose={() => setOpenRow(null)}
        personnelNo={personnelNo}
        locale={locale}
      />
    </div>
  );
}

/** Who in one department is off site today, with what and until when. */
function OffTodayDialog({
  row,
  onClose,
  personnelNo,
  locale,
}: {
  row: DepartmentTimeOffRow | null;
  onClose: () => void;
  personnelNo: Map<string, string | null>;
  locale: string;
}) {
  const t = useTranslations('reports');
  const list = row?.offToday ?? [];
  return (
    <Dialog open={row !== null} onOpenChange={(open) => !open && onClose()}>
      <DialogContent closeLabel={t('close')} className="max-h-[85vh] overflow-y-auto" data-testid="report-off-today-dialog">
        <DialogHeader>
          <DialogTitle>{t('offTodayTitle', { department: row?.department ?? '' })}</DialogTitle>
          <DialogDescription>
            {t('offTodaySub', {
              n: formatNumber(list.length, locale),
              total: formatNumber(row?.headcount ?? 0, locale),
            })}
          </DialogDescription>
        </DialogHeader>
        <ul className="divide-y">
          {list.map((e) => (
            <AbsenceRow
              key={e.id}
              locale={locale}
              a={{
                id: e.id,
                kind: e.kind,
                unit: e.unit,
                employeeName: e.employee_name,
                personnelNo: personnelNo.get(e.employee_id) ?? null,
                // The dialog's title already names the department.
                departmentNameFa: null,
                departmentNameEn: null,
                leaveTypeNameFa: e.leave_type_name_fa,
                leaveTypeNameEn: e.leave_type_name_en,
                startDate: e.start_date,
                endDate: e.end_date,
                startTime: e.start_time,
                endTime: e.end_time,
              }}
            />
          ))}
        </ul>
      </DialogContent>
    </Dialog>
  );
}
