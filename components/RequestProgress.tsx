'use client';

/**
 * Expandable approval progress of one request (FR-64): every step in order,
 * who signed it and when, and who it still waits on. Loaded on first expand,
 * so the Home list costs nothing until someone asks; `defaultOpen` (a pending
 * request on My Requests) loads it on mount instead.
 */

import { useCallback, useEffect, useState, useTransition } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { CircleCheck, CircleDashed, CircleX, ChevronDown } from 'lucide-react';
import { getRequestProgress, type ProgressStep } from '@/lib/actions/leave/progress';
import type { RequestExtension } from '@/lib/actions/travel';
import type { RequestCorrection } from '@/lib/travel/extensions';
import { correctionChanges, describeSnapshot } from '@/lib/leave/requestChanges';
import { formatDuration } from '@/lib/leave/duration';
import { WORK_SETTINGS_FALLBACK } from '@/lib/leave/workSettings';
import { durationLabelsFrom } from '@/lib/leave/durationLabels';
import { formatRials } from '@/lib/leave/perDiem';
import { formatCalendarDate } from '@/lib/leave/calendarMonth';
import { formatNumber, formatPersianConsentTimestamp } from '@/lib/i18n/format';
import { cn } from '@/lib/utils';

export function RequestProgress({
  requestId,
  defaultOpen = false,
  hoursPerDay,
}: {
  requestId: string;
  defaultOpen?: boolean;
  /** Company day length: lets an edit line show the duration as days and hours. */
  hoursPerDay?: number;
}) {
  const t = useTranslations('requestProgress');
  const te = useTranslations('approvalEvidence');
  const tSteps = useTranslations('approvals.steps');
  const tx = useTranslations('travel.extension');
  const tc = useTranslations('travel.correction');
  const tEdit = useTranslations('requestEdit');
  const tLeave = useTranslations('leave');
  const tReq = useTranslations('request');
  const locale = useLocale();
  const [open, setOpen] = useState(defaultOpen);
  const [steps, setSteps] = useState<ProgressStep[] | null>(null);
  const [error, setError] = useState('');
  const [configurationChanged, setConfigurationChanged] = useState(false);
  const [legacyReconciliation, setLegacyReconciliation] = useState(false);
  const [extensions, setExtensions] = useState<RequestExtension[]>([]);
  const [corrections, setCorrections] = useState<RequestCorrection[]>([]);
  const [isPending, startTransition] = useTransition();

  const load = useCallback(
    () =>
      startTransition(async () => {
        const res = await getRequestProgress(requestId);
        if (res.ok) {
          setSteps(res.steps);
          setConfigurationChanged(res.configurationChanged === true);
          setLegacyReconciliation(res.legacyReconciliationRequired === true);
          setExtensions(res.extensions ?? []);
          setCorrections(res.corrections ?? []);
          setError('');
        }
        else setError(res.error);
      }),
    [requestId]
  );

  // Open from the start: load once on mount rather than on the first click.
  useEffect(() => {
    if (defaultOpen) load();
  }, [defaultOpen, load]);

  const toggle = () => {
    const next = !open;
    setOpen(next);
    if (next && steps === null && !isPending) load();
  };

  // Explicit map, not tSteps(label): dynamic message keys are avoided here.
  const stepName: Record<ProgressStep['label'], string> = {
    manager: tSteps('manager'),
    departmentManager: tSteps('departmentManager'),
    hr: tSteps('hr'),
    security: tSteps('security'),
    admin: tSteps('admin'),
    employee: tSteps('employee'),
  };

  const panelId = `progress-${requestId}`;

  return (
    <div className="mt-1.5">
      <button
        type="button"
        onClick={toggle}
        aria-expanded={open}
        aria-controls={panelId}
        className="inline-flex items-center gap-1 text-xs font-medium text-primary hover:underline"
        data-testid={`progress-toggle-${requestId}`}
      >
        {t('toggle')}
        <ChevronDown className={cn('size-3.5 transition-transform', open && 'rotate-180')} aria-hidden="true" />
      </button>

      {open && (
        <div id={panelId} className="mt-2 rounded-lg border bg-muted/30 p-3" data-testid={`progress-${requestId}`}>
          {isPending && steps === null && <p className="text-xs text-muted-foreground">{t('loading')}</p>}
          {error && (
            <p role="alert" className="text-xs text-destructive">
              {error}
            </p>
          )}
          {legacyReconciliation && <p className="mb-2 text-xs text-warning">{te('legacyReconciliation')}</p>}
          {configurationChanged && <p className="mb-2 text-xs text-warning">{te('configurationChanged')}</p>}
          {steps !== null && steps.length === 0 && (
            <p className="text-xs text-muted-foreground">{t('none')}</p>
          )}
          {steps !== null && steps.length > 0 && (
            <ol className="space-y-2.5">
              {steps.map((s, i) => {
                const title = s.named ? (s.expectedName ?? s.signerName ?? stepName.employee) : stepName[s.label];
                return (
                  <li
                    key={s.stepId ?? `legacy-${i}`}
                    className="flex items-start gap-2.5"
                    data-testid={`progress-step-${requestId}-${i}`}
                    data-state={s.decision ?? 'waiting'}
                  >
                    {s.decision === 'approved' || s.evidenceKind === 'hr_exempt' ? (
                      <CircleCheck className="mt-0.5 size-4 shrink-0 text-emerald-600" aria-hidden="true" />
                    ) : s.decision === 'rejected' ? (
                      <CircleX className="mt-0.5 size-4 shrink-0 text-destructive" aria-hidden="true" />
                    ) : (
                      <CircleDashed className="mt-0.5 size-4 shrink-0 text-amber-600" aria-hidden="true" />
                    )}
                    <div className="min-w-0 text-xs">
                      <p className="font-medium">
                        <span className="text-muted-foreground">{formatNumber(i + 1, locale)}. </span>
                        {title}
                      </p>
                      {s.historicalHrExemption && <p className="text-warning">{te('historicalHrExemption')}</p>}
                      <p className="text-muted-foreground">
                        {s.evidenceKind === 'automatic'
                          ? te('automaticStatement', { principal: s.principalName ?? '—' })
                          : s.evidenceKind === 'hr_exempt'
                            ? te('hrExempt')
                            : s.evidenceKind === 'delegated'
                              ? te(s.decision === 'rejected' ? 'delegatedRejection' : 'delegatedSignature', { signer: s.signerName ?? '—', principal: s.principalName ?? '—' })
                              : s.decision === 'approved'
                          ? t('approvedBy', { name: s.signerName ?? '—' })
                          : s.decision === 'rejected'
                            ? t('rejectedBy', { name: s.signerName ?? '—' })
                            : s.expectedName && !s.named
                              ? t('waitingOnPerson', { name: s.expectedName })
                              : t('waiting')}
                        {s.signedAt && <> · {formatPersianConsentTimestamp(s.signedAt, locale)}</>}
                        {s.authorityRef && <span className="block break-all">{te('authorityRef', { ref: s.authorityRef })}</span>}
                      </p>
                    </div>
                  </li>
                );
              })}
            </ol>
          )}
          {extensions.length > 0 && (
            <div className="mt-3 border-t pt-2 text-xs" data-testid={`progress-extensions-${requestId}`}>
              <p className="font-medium">{tx('historyTitle')}</p>
              <ul className="mt-1 space-y-1">
                {extensions.map((e) => (
                  <li key={`${e.new_end_date}-${e.status}-${e.decided_at ?? ''}`}>
                    {tx('historyLine', { date: formatCalendarDate(e.new_end_date, locale), reason: e.reason })}
                    <span className="text-muted-foreground"> · {tx(`status.${e.status}`)}
                      {e.evidence === 'exempt' && <> · {tx('exempt')}</>}
                      {e.decided_by_name && e.evidence !== 'exempt' && <> · {e.decided_by_name}</>}
                      {e.decided_at && <> · {formatPersianConsentTimestamp(e.decided_at, locale)}</>}
                    </span>
                  </li>
                ))}
              </ul>
            </div>
          )}
          {corrections.length > 0 && (
            <div className="mt-3 border-t pt-2 text-xs" data-testid={`progress-corrections-${requestId}`}>
              <p className="font-medium">{tEdit('historyTitle')}</p>
              <ul className="mt-1 space-y-1">
                {correctionChanges(corrections).map((c) => {
                  const describe = (s: Parameters<typeof describeSnapshot>[0]) => describeSnapshot(s, {
                    locale, hoursPerDay, durationLabels: durationLabelsFrom(tLeave),
                    dayPartLabels: { am: tReq('dayPartAm'), pm: tReq('dayPartPm') },
                  });
                  const when = formatPersianConsentTimestamp(c.at, locale);
                  const before = describe(c.before);
                  const after = describe(c.after);
                  if (c.kind === 'cancel') {
                    return (
                      <li key={c.at}>
                        <bdi>{tEdit('cancelLine', { name: c.by ?? '—', reason: c.reason })}</bdi>
                        <span className="text-muted-foreground">{' · '}{when}</span>
                      </li>
                    );
                  }
                  const unpaidPart = c.unpaidAfter !== null && c.unpaidAfter > 0 && c.unpaidAfter !== c.unpaidBefore
                    ? tEdit('unpaidPart', { amount: formatDuration(c.unpaidAfter, hoursPerDay ?? WORK_SETTINGS_FALLBACK.hoursPerDay, locale, durationLabelsFrom(tLeave)) })
                    : '';
                  return (
                    <li key={c.at}>
                      {/* A per-diem-only correction leaves the dates as they were: no "x → x" line. */}
                      {before !== after && <><bdi>{tEdit('line', { before, after })}{unpaidPart}</bdi>{' '}</>}
                      {c.after.perDiem !== c.before.perDiem && c.after.perDiem !== null && (
                        <>{tc('perDiem', { amount: formatRials(c.after.perDiem, locale) })}{' '}</>
                      )}
                      <span dir="auto">{c.reason}</span>
                      <span className="text-muted-foreground">
                        {' · '}{c.by ? tEdit('by', { name: c.by, date: when }) : when}
                      </span>
                    </li>
                  );
                })}
              </ul>
            </div>
          )}
        </div>
      )}
    </div>
  );
}
