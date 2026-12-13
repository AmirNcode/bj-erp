/**
 * Leave request page — server component.
 * Fetches leave types, work settings, and the caller's existing requests server-side.
 * Renders the client-side form + My Requests list.
 */

export const dynamic = 'force-dynamic';

import { timed } from '@/lib/perf/timing';
import { Suspense } from 'react';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { getCachedUser } from '@/lib/auth/context';
import { getActiveLeaveTypes, getWorkSettings } from '@/lib/actions/leave/reference';
import { getMyLeaveRequests } from '@/lib/actions/leave/requests';
import { getMyTravelBookings } from '@/lib/actions/travel';
import { getMyReplacementRequests } from '@/lib/actions/leave/replacement';
import { getRequestEditKeys } from '@/lib/actions/leave/edit';
import { WORK_SETTINGS_FALLBACK } from '@/lib/leave/workSettings';
import { isCallerHrHead } from '@/lib/actions/approval-delegation';
import { getMyBalance } from '@/lib/actions/leave/balances';
import { MyRequestsList } from './MyRequestsList';
import { RequestForms } from './_components/RequestForms';
import { MyBalancesStrip } from './_components/MyBalancesStrip';
import { ListSkeleton } from '@/components/Skeletons';
import { CollapsibleSection } from '@/components/CollapsibleSection';

// Two section headers: both sections load closed.
function RequestPageSkeleton() {
  return <ListSkeleton count={2} />;
}

type Props = {
  params: Promise<{ locale: string }>;
  /** Any `form` value opens the new-request section; `all=1` opens My Requests with every request. */
  searchParams: Promise<{ form?: string; all?: string }>;
};

// ── async child that owns all data fetching ────────────────────────────────
async function RequestPageData({
  locale,
  openForm,
  showAll,
}: {
  locale: string;
  openForm: boolean;
  showAll: boolean;
}) {
  const t = await getTranslations('request');
  // Get the authenticated user
  const user = await getCachedUser();

  if (!user) return null;

  const [types, requestsResult, workSettingsResult, travelBookings, coverResult, editKeys, perDiemAllowed] =
    await timed('request-page-data', () => Promise.all([
      getActiveLeaveTypes().then(async (result) => {
        const leaveTypes = result.ok ? result.types : [];
        const hourlyLeaveTypes = leaveTypes.filter((type) => type.allow_hourly);
        // Either form can preselect a lone type. If both do, it is the same type.
        const lone = leaveTypes.length === 1 ? leaveTypes : hourlyLeaveTypes;
        const initialBalance = lone.length === 1
          ? { typeId: lone[0].id, result: await getMyBalance(lone[0].id) }
          : null;
        return { leaveTypes, hourlyLeaveTypes, initialBalance };
      }),
      getMyLeaveRequests(),
      getWorkSettings(),
      getMyTravelBookings(),
      getMyReplacementRequests(),
      getRequestEditKeys(),
      isCallerHrHead(),
    ]));

  const requests = requestsResult.ok ? requestsResult.requests : [];
  const workSettings = workSettingsResult.ok
    ? workSettingsResult.settings
    : WORK_SETTINGS_FALLBACK;

  return (
    <div className="space-y-4">
      <MyBalancesStrip locale={locale} hoursPerDay={workSettings.hoursPerDay} />
      <CollapsibleSection title={t('newRequestSection')} defaultOpen={openForm} testId="new-request">
        <RequestForms
          {...types}
          perDiemAllowed={perDiemAllowed}
          workSettings={workSettings}
          locale={locale}
        />
      </CollapsibleSection>

      <MyRequestsList
        // A new `?all=1` must re-run the list's opening defaults.
        key={showAll ? 'all' : 'default'}
        requests={requests}
        locale={locale}
        hoursPerDay={workSettings.hoursPerDay}
        showAll={showAll}
        travelBookings={travelBookings}
        coverRequests={coverResult.ok ? coverResult.requests : []}
        viewerId={user.id}
        editKeys={editKeys}
        workWindow={{ start: workSettings.workStart, end: workSettings.workEnd }}
      />
    </div>
  );
}

// ── page shell ─────────────────────────────────────────────────────────────
export default async function RequestPage({ params, searchParams }: Props) {
  const { locale } = await params;
  const { form, all } = await searchParams;
  setRequestLocale(locale);

  const t = await getTranslations('request');

  return (
    <main className="p-6 max-w-3xl mx-auto">
      <h1 className="mb-6 text-2xl font-bold max-md:sr-only">{t('title')}</h1>
      <Suspense fallback={<RequestPageSkeleton />}>
        <RequestPageData locale={locale} openForm={form !== undefined} showAll={all === '1'} />
      </Suspense>
    </main>
  );
}
