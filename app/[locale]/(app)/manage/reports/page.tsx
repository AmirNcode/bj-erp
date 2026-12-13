/**
 * HR reports (FR-37) — needs the reports permission (FR-55).
 *
 * The period is a URL parameter rather than client state, so a report can be
 * linked, bookmarked and reloaded, and so changing it re-queries the server
 * instead of filtering a snapshot in the browser.
 */

export const dynamic = 'force-dynamic';

import { Suspense } from 'react';
import { localeRedirect } from '@/lib/i18n/redirect';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { getCachedUser, getCachedPermissions, getCachedRoles } from '@/lib/auth/context';
import { can } from '@/lib/permissions/catalog';
import { getReportData, getReportMonths } from '@/lib/actions/reports';
import { getPayrollReport } from '@/lib/actions/payroll';
import { formatCalendarDate } from '@/lib/leave/calendarMonth';
import { getCalendarEntries } from '@/lib/actions/leave/calendar';
import { createClient } from '@/lib/supabase/server';
import { todayInAppTz } from '@/lib/appDate';
import { localizedLeaveTypeName } from '@/lib/i18n/format';
import { ListSkeleton } from '@/components/Skeletons';
import { ReportsDashboard } from './ReportsDashboard';
import { PayrollSection } from './PayrollSection';

type Props = {
  params: Promise<{ locale: string }>;
  searchParams: Promise<{ from?: string; to?: string }>;
};

const ISO = /^\d{4}-\d{2}-\d{2}$/;

async function ReportsData({
  locale,
  from,
  to,
  companyWidePulse,
}: {
  locale: string;
  from?: string;
  to?: string;
  /** Admin or hr: today's figures are company-wide only for them (FR-55 M10). */
  companyWidePulse: boolean;
}) {
  const t = await getTranslations('reports');

  const supabase = await createClient();
  const today = todayInAppTz();
  const [months, todayRes, { data: departments }] = await Promise.all([
    getReportMonths(),
    // hr/admin: company-wide, which is what this screen is for. For anyone else the
    // calendar is team-scoped, which would mislabel a company report: no columns.
    companyWidePulse ? getCalendarEntries(today, today) : null,
    supabase.from('departments').select('id, name_fa, name_en'),
  ]);

  // Default to the CURRENT Jalali year, Farvardin through the month we are in —
  // the range HR asks for most, and the one that makes the annual cap and the
  // carryover boundary legible.
  //
  // Anchor on the month containing today and take its year. An earlier version
  // searched for "month 1 whose end is on or after today", which never matches
  // (Farvardin always ends months before a mid-year today) and silently fell
  // back to the FIRST month on offer — the previous Jalali year.
  const currentMonth = months.find((m) => m.gregorianStart <= today && m.gregorianEnd >= today);
  const defaultFrom =
    months.find((m) => m.jalaliYear === currentMonth?.jalaliYear && m.jalaliMonth === 1)
      ?.gregorianStart ??
    months[0]?.gregorianStart ??
    today;
  const defaultTo = currentMonth?.gregorianEnd ?? today;

  // Only accept a well-formed date from the URL; anything else falls back rather
  // than reaching the query.
  const rangeStart = from && ISO.test(from) ? from : defaultFrom;
  const rangeEnd = to && ISO.test(to) ? to : defaultTo;

  const [result, payroll] = await Promise.all([
    getReportData(rangeStart, rangeEnd),
    getPayrollReport(rangeStart, rangeEnd),
  ]);

  // Department labels follow the UI language (the period's rows join on id).
  const departmentNames: Record<string, string> = { '': t('noDepartment') };
  for (const d of departments ?? []) departmentNames[d.id] = localizedLeaveTypeName(d, locale);
  // A failed read hides today's columns rather than showing nobody off.
  const todayEntries = todayRes?.ok ? todayRes.entries : null;
  if (!result.ok) {
    return (
      <p role="alert" className="text-sm text-destructive" data-testid="reports-error">
        {result.error}
      </p>
    );
  }

  return (
    <div className="flex flex-col gap-8">
      <ReportsDashboard
        data={result.data}
        months={months}
        todayEntries={todayEntries}
        departmentNames={departmentNames}
        locale={locale}
      />
      {payroll.ok ? (
        <PayrollSection
          people={payroll.people}
          hoursPerDay={result.data.hoursPerDay}
          locale={locale}
          rangeLabel={`${formatCalendarDate(rangeStart, locale)} — ${formatCalendarDate(rangeEnd, locale)}`}
        />
      ) : (
        <p role="alert" className="text-sm text-destructive" data-testid="payroll-error">
          {payroll.error}
        </p>
      )}
    </div>
  );
}

export default async function ReportsPage({ params, searchParams }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const user = await getCachedUser();
  if (!user) localeRedirect('/login', locale);

  // Narrower than the /manage layout, which also admits managers.
  const [perms, roles] = await Promise.all([getCachedPermissions(user.id), getCachedRoles(user.id)]);
  if (!can(perms, 'reports', 'read')) {
    localeRedirect('/home', locale);
  }

  const { from, to } = await searchParams;

  return (
    <Suspense fallback={<ListSkeleton count={4} />}>
      <ReportsData
        locale={locale}
        from={from}
        to={to}
        companyWidePulse={roles.includes('admin') || roles.includes('hr')}
      />
    </Suspense>
  );
}
