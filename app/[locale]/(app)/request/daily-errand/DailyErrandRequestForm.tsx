'use client';

import { RequestFormHeading } from '../_components/RequestTypeTabs';
import { useTestAccount } from '../_components/TestAccount';
import { signatureLabelsFrom } from '@/lib/leave/signatureLabels';
import { durationLabelsFrom } from '@/lib/leave/durationLabels';
import { useTranslations } from 'next-intl';
import { useState } from 'react';
import { RequestDelegationFields } from '../_components/RequestDelegationFields';
import { dateObjectToGregorian, type PickerDate } from '@/lib/leave/dateConvert';
import { countCalendarDays } from '@/lib/leave/dailyErrand';
import { isValidErrandLocation } from '@/lib/leave/errand';
import { formatDuration } from '@/lib/leave/duration';
import { submitDailyErrandRequest } from '@/lib/actions/leave/requests';
import type { WorkSettings } from '@/lib/actions/leave/reference';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { RequestSignatureFields, type SignatureLabels } from '../_components/RequestSignature';
import { DateRangeFields, ErrandDetailsFields, FormFeedback, OwnPerDiemField } from '../_components/FormParts';
import { parseRials } from '@/lib/leave/perDiem';
import { useRequestSubmit, useSignature, useRequestDelegation } from '../_components/useRequestForm';

type Labels = {
  dateRange: string;
  startDate: string;
  endDate: string;
  location: string;
  locationPlaceholder: string;
  description: string;
  hint: string;
  submit: string;
  requestingLabel: string;
  success: string;
  errorLabel: string;
  validationSelectDate: string;
  validationLocation: string;
  signature: SignatureLabels;
  ownPerDiemLabel: string;
  ownPerDiemHint: string;
  ownPerDiemInvalid: string;
  ownTravelLabel: string;
  ownTravelHint: string;
  days: string;
  hours: string;
  minutes: string;
  and: string;
};

/** This screen's copy. */
function useLabels(): Labels {
  const t = useTranslations('request');
  const tDailyErrand = useTranslations('dailyErrand');
  const tErrand = useTranslations('errand');
  const tLeave = useTranslations('leave');
  const tSignature = useTranslations('signature');
  const tTravel = useTranslations('travel');
  return {
    dateRange: t('dateRange'),
    startDate: t('startDate'),
    endDate: t('endDate'),
    location: tDailyErrand('location'),
    locationPlaceholder: tDailyErrand('locationPlaceholder'),
    description: tDailyErrand('description'),
    hint: tDailyErrand('hint'),
    submit: tDailyErrand('submit'),
    requestingLabel: t('requestingLabel'),
    success: tDailyErrand('success'),
    errorLabel: t('error'),
    validationSelectDate: tDailyErrand('validationSelectDate'),
    validationLocation: tDailyErrand('validationLocation'),
    signature: signatureLabelsFrom(tSignature),
    ownPerDiemLabel: tErrand('ownPerDiemLabel'),
    ownPerDiemHint: tErrand('ownPerDiemHint'),
    ownPerDiemInvalid: tErrand('ownPerDiemInvalid'),
    ownTravelLabel: tTravel('tickLabel'),
    ownTravelHint: tTravel('ownTickHint'),
    ...durationLabelsFrom(tLeave),
  };
}

type Props = {
  workSettings: WorkSettings;
  locale: string;
  /** The caller is the designated Head of HR: they enter their own per diem and
   *  tick their own travel booking (FR-68, FR-70). */
  perDiemAllowed: boolean;
};

export function DailyErrandRequestForm({ workSettings, locale, perDiemAllowed }: Props) {
  const labels = useLabels();
  const [startDate, setStartDate] = useState<PickerDate | null>(null);
  const [endDate, setEndDate] = useState<PickerDate | null>(null);
  const [location, setLocation] = useState('');
  const [description, setDescription] = useState('');
  const [perDiem, setPerDiem] = useState('');
  const [travelBooking, setTravelBooking] = useState(false);
  const signature = useSignature();
  const { success, error, isPending, submit } = useRequestSubmit(labels.success);
  const testAccount = useTestAccount();

  const startIso = startDate ? dateObjectToGregorian(startDate) : '';
  const endIso = endDate ? dateObjectToGregorian(endDate) : '';
  const requestedMinutes =
    countCalendarDays(startIso, endIso) * Math.round(workSettings.hoursPerDay * 60);

  const delegation = useRequestDelegation(startIso && endIso ? { start: startIso, end: endIso, unit: 'day', dayPart: 'full', replacementId: null } : null);

  const handleSubmit = (event: React.FormEvent) => {
    event.preventDefault();
    const perDiemRials = perDiemAllowed && perDiem.trim() !== '' ? parseRials(perDiem) : null;
    const problem =
      !startIso || !endIso
        ? labels.validationSelectDate
        : !isValidErrandLocation(location)
          ? labels.validationLocation
          : Number.isNaN(perDiemRials)
            ? labels.ownPerDiemInvalid
            : signature.problem(labels.signature) ?? delegation.problem();

    submit(
      problem,
      () =>
        submitDailyErrandRequest({
          start: startIso,
          end: endIso,
          location: location.trim(),
          description: description || undefined,
          signatureData: signature.data,
          signatureAuthorized: signature.authorized,
          perDiemRials,
          travelBooking: perDiemAllowed && travelBooking,
          ...delegation.submission,
        }),
      () => {
        setStartDate(null);
        setEndDate(null);
        setLocation('');
        setDescription('');
        setPerDiem('');
        setTravelBooking(false);
        signature.reset();
      }
    );
  };

  return (
    <Card className="rounded-t-none">
      <CardContent>
        <RequestFormHeading name="dailyErrand" />
        <form onSubmit={handleSubmit} className="space-y-5" data-testid="daily-errand-form">
          <p className="rounded-lg border border-border bg-secondary/40 px-4 py-3 text-sm text-muted-foreground">
            {labels.hint}
          </p>

          <DateRangeFields
            locale={locale}
            legend={labels.dateRange}
            start={startDate}
            end={endDate}
            onStartChange={setStartDate}
            onEndChange={setEndDate}
            startField={{
              id: 'daily_errand_start',
              testId: 'daily-errand-start-date',
              label: labels.startDate,
            }}
            endField={{
              id: 'daily_errand_end',
              testId: 'daily-errand-end-date',
              label: labels.endDate,
            }}
          />

          <ErrandDetailsFields
            idPrefix="daily_errand"
            testIdPrefix="daily-errand"
            location={location}
            description={description}
            onLocationChange={setLocation}
            onDescriptionChange={setDescription}
            labels={labels}
          />

          {perDiemAllowed && (
            <OwnPerDiemField idPrefix="daily_errand" testIdPrefix="daily-errand" value={perDiem} onChange={setPerDiem} labels={labels} />
          )}

          {perDiemAllowed && (
            <label className="flex items-start gap-2 text-sm">
              <input
                type="checkbox"
                className="mt-1 size-4"
                checked={travelBooking}
                onChange={(e) => setTravelBooking(e.target.checked)}
                data-testid="daily-errand-travel-booking"
              />
              <span>
                <span className="font-medium">{labels.ownTravelLabel}</span>
                <span className="block text-xs text-muted-foreground">{labels.ownTravelHint}</span>
              </span>
            </label>
          )}

          <RequestDelegationFields idPrefix="daily-errand" delegation={delegation} workSettings={workSettings} locale={locale} showCover={false} />

          <RequestSignatureFields
            idPrefix="daily-errand"
            {...signature.fieldProps}
            labels={labels.signature}
          />

          {requestedMinutes > 0 && (
            <div
              className="rounded-lg bg-secondary px-4 py-3 text-sm"
              data-testid="daily-errand-preview"
            >
              {labels.requestingLabel}:{' '}
              <strong>
                {formatDuration(requestedMinutes, workSettings.hoursPerDay, locale, labels)}
              </strong>
            </div>
          )}

          <FormFeedback
            success={success}
            error={error}
            errorLabel={labels.errorLabel}
            successTestId="daily-errand-success"
            errorTestId="daily-errand-error"
          />

          <Button pending={isPending}
            type="submit"
            disabled={isPending || delegation.blocked || testAccount}
            className="w-full"
            data-testid="daily-errand-submit"
          >
            {isPending ? '...' : labels.submit}
          </Button>
        </form>
      </CardContent>
    </Card>
  );
}
