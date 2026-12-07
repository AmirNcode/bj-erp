'use client';

import { useTranslations } from 'next-intl';
import { Briefcase, Palmtree } from 'lucide-react';
import type { Absence } from '@/lib/actions/absences';
import { Card } from '@/components/ui/card';
import { formatNumber } from '@/lib/i18n/format';
import { AbsenceRow } from './AbsencesBoard';

/**
 * Approved absences in the next `days` days (today included, so one already
 * under way shows too), split into work errands and leave, each in start-date
 * order — so HR can enter them into the attendance (fingerprint) system. Owner,
 * 2026-11-02: a fixed window, no picker; the calendar shows anything further.
 * `sections` leaves out a section none of whose request types the watcher follows (FR-75).
 */
export function UpcomingAbsences({
  absences,
  days,
  locale,
  sections = { leave: true, errands: true },
}: {
  absences: Absence[];
  days: number;
  locale: string;
  sections?: { leave: boolean; errands: boolean };
}) {
  const t = useTranslations('absences');
  const n = formatNumber(days, locale);
  const errands = absences.filter((a) => a.kind === 'errand');
  const leave = absences.filter((a) => a.kind !== 'errand');
  const section = (title: string, icon: React.ReactNode, list: Absence[], empty: string, testId: string) => (
    <section data-testid={testId}>
      <h3 className="flex items-center gap-2 pt-2 text-sm font-semibold">
        {icon}
        {title}
        <span className="text-muted-foreground">({formatNumber(list.length, locale)})</span>
      </h3>
      {list.length === 0 ? (
        <p className="py-3 text-sm text-muted-foreground">{empty}</p>
      ) : (
        <ul className="divide-y">
          {list.map((a) => (
            <AbsenceRow key={a.id} a={a} locale={locale} withDate />
          ))}
        </ul>
      )}
    </section>
  );
  return (
    <Card className="gap-2 p-4" data-testid="absences-upcoming">
      <h2 className="text-lg font-semibold">{t('upcomingTitle', { days: n })}</h2>
      <p className="text-xs text-muted-foreground">{t('upcomingHint', { days: n })}</p>
      {sections.errands &&
        section(t('errandsSection'), <span aria-hidden="true" className="inline-flex items-center rounded-sm bg-errand px-1.5 py-0.5 text-white"><Briefcase className="size-3" /></span>, errands, t('errandsEmpty', { days: n }), 'absences-upcoming-errands')}
      {sections.errands && sections.leave && <div className="border-t" />}
      {sections.leave &&
        section(t('leaveSection'), <span aria-hidden="true" className="inline-flex items-center rounded-sm bg-primary px-1.5 py-0.5 text-primary-foreground"><Palmtree className="size-3" /></span>, leave, t('leaveEmpty', { days: n }), 'absences-upcoming-leave')}
    </Card>
  );
}
