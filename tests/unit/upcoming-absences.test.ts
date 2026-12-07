import { describe, it, expect } from 'vitest';
import { upcomingAbsenceWindow, UPCOMING_ABSENCE_DAYS, trimLeaveToWorkingDays } from '@/lib/absences/upcoming';
import type { WorkingDayRule } from '@/lib/leave/weekend';
import type { Absence } from '@/lib/actions/absences';

describe('upcomingAbsenceWindow', () => {
  it('starts today and ends 30 days out', () => {
    expect(UPCOMING_ABSENCE_DAYS).toBe(30);
    expect(upcomingAbsenceWindow('2026-11-02')).toEqual({ from: '2026-11-02', to: '2026-12-02' });
  });

  it('crosses a year end', () => {
    expect(upcomingAbsenceWindow('2026-12-20', 30)).toEqual({ from: '2026-12-20', to: '2027-01-19' });
  });
});

describe('trimLeaveToWorkingDays', () => {
  // Fri (ISO 5) off every week; Thu (ISO 4) off every other week, anchored on
  // the week of Thu 2026-12-03 (off). 2026-12-10 (Thu) is a working day.
  const rule: WorkingDayRule = {
    weekendDays: [5],
    biweeklyWeekendDays: [4],
    biweeklyAnchor: '2026-12-03',
    holidays: ['2026-12-07'],
  };
  const base: Absence = {
    id: 'x',
    kind: 'leave',
    unit: 'day',
    employeeName: 'A',
    personnelNo: null,
    departmentNameFa: null,
    departmentNameEn: null,
    leaveTypeNameFa: null,
    leaveTypeNameEn: null,
    startDate: '2026-12-02',
    endDate: '2026-12-04',
    startTime: null,
    endTime: null,
  };
  const leave = (startDate: string, endDate: string, extra: Partial<Absence> = {}): Absence => ({
    ...base,
    startDate,
    endDate,
    ...extra,
  });

  it('pulls the end back off an off Thursday and a Friday', () => {
    const [a] = trimLeaveToWorkingDays([leave('2026-12-02', '2026-12-04')], rule);
    expect([a.startDate, a.endDate]).toEqual(['2026-12-02', '2026-12-02']);
  });

  it('moves the start past days off and skips holidays', () => {
    const [a] = trimLeaveToWorkingDays([leave('2026-12-03', '2026-12-08')], rule);
    expect([a.startDate, a.endDate]).toEqual(['2026-12-05', '2026-12-08']);
    const [b] = trimLeaveToWorkingDays([leave('2026-12-05', '2026-12-07')], rule);
    expect([b.startDate, b.endDate]).toEqual(['2026-12-05', '2026-12-06']);
  });

  it('keeps a working Thursday of the other week', () => {
    const [a] = trimLeaveToWorkingDays([leave('2026-12-09', '2026-12-11')], rule);
    expect([a.startDate, a.endDate]).toEqual(['2026-12-09', '2026-12-10']);
  });

  it('drops leave that falls only on days off', () => {
    expect(trimLeaveToWorkingDays([leave('2026-12-03', '2026-12-04')], rule)).toEqual([]);
    expect(
      trimLeaveToWorkingDays([leave('2026-12-04', '2026-12-04', { unit: 'hour', startTime: '08:00', endTime: '10:00' })], rule)
    ).toEqual([]);
  });

  it('drops leave whose working days all fall outside the window', () => {
    // Tue 12-01 – Thu 12-03 (Thu off) seen on Thu: only Tue–Wed left, both past.
    expect(trimLeaveToWorkingDays([leave('2026-12-01', '2026-12-03')], rule, { from: '2026-12-03', to: '2027-01-02' })).toEqual([]);
    // Ends on the window's last day only after days off: Fri 12-04 → Sat 12-05 start.
    expect(trimLeaveToWorkingDays([leave('2026-12-04', '2026-12-06')], rule, { from: '2026-11-04', to: '2026-12-04' })).toEqual([]);
    const [a] = trimLeaveToWorkingDays([leave('2026-12-01', '2026-12-03')], rule, { from: '2026-12-02', to: '2027-01-01' });
    expect([a.startDate, a.endDate]).toEqual(['2026-12-01', '2026-12-02']);
  });

  it('leaves work errands untouched, weekends included', () => {
    const errand = leave('2026-12-03', '2026-12-04', { kind: 'errand' });
    expect(trimLeaveToWorkingDays([errand], rule)).toEqual([errand]);
  });
});
