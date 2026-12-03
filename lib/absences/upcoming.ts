import { addDays } from '@/lib/leave/isoDate';
import { isWorkingDate, type WorkingDayRule } from '@/lib/leave/weekend';
import type { Absence } from '@/lib/actions/absences';

/** How far ahead the absences look-ahead reaches (owner, 2026-11-02: about a month). */
export const UPCOMING_ABSENCE_DAYS = 30;

/**
 * Days the look-ahead covers: today through `days` days from `today`. An absence
 * shows when it overlaps them, so one already under way is listed too (owner,
 * 2026-11-02: the Home card is the next 30 days only, no day picker).
 */
export function upcomingAbsenceWindow(today: string, days = UPCOMING_ABSENCE_DAYS): { from: string; to: string } {
  return { from: today, to: addDays(today, days) };
}

/**
 * Leave shown on the look-ahead covers working days only (HR, 2026-12-03): the
 * start moves forward and the end back past weekends (incl. the every-other-week
 * day off) and holidays; leave left with no working day is dropped. Days off in
 * the middle of a range stay inside the "from – to" text. Work errands are kept
 * as filed — they may run over a weekend. The calendar is not trimmed.
 * With `window`, leave whose working days all fall outside it is dropped too
 * (e.g. Tue–Thu with Thu off, seen on Thu: nothing left from today on).
 */
export function trimLeaveToWorkingDays(
  absences: Absence[],
  rule: WorkingDayRule,
  window?: { from: string; to: string }
): Absence[] {
  const out: Absence[] = [];
  for (const a of absences) {
    if (a.kind === 'errand') {
      out.push(a);
      continue;
    }
    let start = a.startDate;
    let end = a.endDate;
    while (start <= end && !isWorkingDate(start, rule)) start = addDays(start, 1);
    while (end >= start && !isWorkingDate(end, rule)) end = addDays(end, -1);
    if (start > end) continue;
    if (window && (end < window.from || start > window.to)) continue;
    out.push(start === a.startDate && end === a.endDate ? a : { ...a, startDate: start, endDate: end });
  }
  return out;
}
