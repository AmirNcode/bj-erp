'use client';

import { useSearchParams } from 'next/navigation';
import { useTranslations } from 'next-intl';
import type { LeaveType, WorkSettings } from '@/lib/actions/leave/reference';
import { useSavedSignature } from '@/lib/signature/useSavedSignature';
import { LeaveRequestForm } from '../LeaveRequestForm';
import { HourlyRequestForm } from '../hourly/HourlyRequestForm';
import { DailyErrandRequestForm } from '../daily-errand/DailyErrandRequestForm';
import { ErrandRequestForm } from '../errand/ErrandRequestForm';
import { RequestTypeTabs, type FormKey } from './RequestTypeTabs';
import { RequestDefaults, type InitialBalance } from './RequestDefaults';

type Props = {
  leaveTypes: LeaveType[];
  hourlyLeaveTypes: LeaveType[];
  workSettings: WorkSettings;
  perDiemAllowed: boolean;
  locale: string;
  initialBalance: InitialBalance | null;
};

export function RequestForms({ leaveTypes, hourlyLeaveTypes, perDiemAllowed, initialBalance, ...common }: Props) {
  const form = useSearchParams().get('form');
  const active = form === 'hourly' || form === 'daily-errand' || form === 'errand' ? form : 'daily';
  const t = useTranslations('hourly');
  const saved = useSavedSignature();

  function select(next: FormKey) {
    if (next === active) return;
    const url = new URL(window.location.href);
    url.searchParams.set('form', next);
    window.history.pushState(null, '', url.href);
  }

  function selectedForm() {
    switch (active) {
      case 'hourly':
        return hourlyLeaveTypes.length ? (
          <HourlyRequestForm {...common} leaveTypes={hourlyLeaveTypes} />
        ) : (
          <p
            className="rounded-xl rounded-t-none border border-border bg-secondary/40 px-4 py-3 text-sm text-muted-foreground"
            data-testid="hourly-unavailable"
          >
            {t('unavailable')}
          </p>
        );
      case 'daily-errand':
        return <DailyErrandRequestForm {...common} perDiemAllowed={perDiemAllowed} />;
      case 'errand':
        return <ErrandRequestForm {...common} />;
      default:
        return <LeaveRequestForm {...common} leaveTypes={leaveTypes} />;
    }
  }

  return (
    <>
      <RequestTypeTabs active={active} onSelect={select} />
      <RequestDefaults.Provider value={{ saved, initialBalance }}>
        <div key={active} role="tabpanel" id="request-panel" aria-labelledby={`request-tab-${active}`}>
          {selectedForm()}
        </div>
      </RequestDefaults.Provider>
    </>
  );
}
