import { describe, expect, it } from 'vitest';
import {
  buildCalendarMonth,
  currentCalendarMonthRange,
  formatCalendarDate,
} from '@/lib/leave/calendarMonth';
import type { CalendarEntry } from '@/lib/actions/leave/calendar';
import { WORK_SETTINGS_FALLBACK } from '@/lib/leave/workSettings';

const baseEntry = {
  kind: 'leave',
  employee_id: 'employee',
  leave_type_name_fa: 'مرخصی استحقاقی',
  leave_type_name_en: 'Annual Leave',
  leave_type_color: '#2563eb',
  day_part: 'full',
  unit: 'day',
  start_time: null,
  end_time: null,
  status: 'approved',
} satisfies Omit<CalendarEntry, 'id' | 'employee_name' | 'start_date' | 'end_date'>;

function entry(
  id: string,
  employeeName: string,
  startDate: string,
  endDate: string
): CalendarEntry {
  return {
    ...baseEntry,
    id,
    employee_id: id,
    employee_name: employeeName,
    start_date: startDate,
    end_date: endDate,
  };
}

describe('currentCalendarMonthRange', () => {
  it('uses the active Jalali month', () => {
    expect(currentCalendarMonthRange(new Date(Date.UTC(2026, 5, 30)))).toEqual({
      rangeStart: '2026-06-22',
      rangeEnd: '2026-07-22',
      monthLabel: 'Tir 1405',
    });
  });
});

describe('buildCalendarMonth weekdays', () => {
  it('carries ISO weekday + long name for each header, in week order', () => {
    const month = buildCalendarMonth({
      entries: [],
      rangeStart: '2026-06-01',
      rangeEnd: '2026-06-30',
      locale: 'en',
      workSettings: { ...WORK_SETTINGS_FALLBACK, holidays: [] },
    });
    expect(month.weekdays).toHaveLength(7);
    expect(month.weekdays.map((d) => d.isoDay).sort()).toEqual([1, 2, 3, 4, 5, 6, 7]);
    expect(month.weekdays.find((d) => d.isoDay === 1)?.longName).toBe('Monday');
  });
});

describe('buildCalendarMonth', () => {
  it('groups multi-day leave entries into each covered day and caps visible names', () => {
    const month = buildCalendarMonth({
      entries: [
        entry('1', 'Ava', '2026-06-29', '2026-06-30'),
        entry('2', 'Ben', '2026-06-30', '2026-06-30'),
        entry('3', 'Cy', '2026-06-30', '2026-07-01'),
      ],
      rangeStart: '2026-06-01',
      rangeEnd: '2026-06-30',
      locale: 'en',
      workSettings: { ...WORK_SETTINGS_FALLBACK, weekendDays: [5], holidays: [] },
    });

    const june29 = month.days.find((day) => day.iso === '2026-06-29');
    const june30 = month.days.find((day) => day.iso === '2026-06-30');

    expect(june29?.count).toBe(1);
    expect(june30?.count).toBe(3);
    expect(june30?.visibleNames).toEqual(['Ava', 'Ben']);
    expect(june30?.hasMore).toBe(true);
    expect(june30?.entries.map((e) => e.returnDate)).toEqual([
      '2026-07-01',
      '2026-07-01',
      '2026-07-02',
    ]);
  });

  it('shows the same multi-day employee on every working day they are off', () => {
    const month = buildCalendarMonth({
      entries: [entry('1', 'Ava', '2026-07-09', '2026-07-13')],
      rangeStart: '2026-07-01',
      rangeEnd: '2026-07-31',
      locale: 'en',
      workSettings: { ...WORK_SETTINGS_FALLBACK, weekendDays: [5], holidays: [] },
    });

    for (const iso of ['2026-07-09', '2026-07-11', '2026-07-12', '2026-07-13']) {
      expect(month.days.find((day) => day.iso === iso)?.visibleNames).toContain('Ava');
    }
    // 2026-07-10 is a Friday: no leave shown (HR, 2026-12-03).
    expect(month.days.find((day) => day.iso === '2026-07-10')?.visibleNames).toEqual([]);
  });

  // Fri off every week; Thu off every other week (off on 2026-12-03, working on 2026-12-10).
  const offDaysRule = {
    ...WORK_SETTINGS_FALLBACK,
    weekendDays: [5],
    biweeklyWeekendDays: [4],
    biweeklyAnchor: '2026-12-03',
    holidays: ['2026-12-07'],
  };
  const errand = (id: string, name: string, start: string, end: string): CalendarEntry => ({
    ...entry(id, name, start, end),
    kind: 'errand',
  });

  it('marks weekends, the every-other-week day off and holidays as off days', () => {
    const month = buildCalendarMonth({
      entries: [],
      rangeStart: '2026-11-22',
      rangeEnd: '2026-12-21',
      locale: 'en',
      workSettings: offDaysRule,
    });
    const off = (iso: string) => month.days.find((day) => day.iso === iso)?.offDay;
    expect(off('2026-12-03')).toBe(true); // off Thursday
    expect(off('2026-12-04')).toBe(true); // Friday
    expect(off('2026-12-07')).toBe(true); // holiday
    expect(off('2026-12-10')).toBe(false); // working Thursday
    expect(off('2026-12-05')).toBe(false);
  });

  it('hides leave on off days, keeps errands, and counts each kind', () => {
    const month = buildCalendarMonth({
      entries: [
        entry('1', 'Ava', '2026-12-02', '2026-12-05'),
        { ...entry('2', 'Ben', '2026-12-04', '2026-12-04'), status: 'pending' },
        errand('3', 'Cy', '2026-12-03', '2026-12-05'),
      ],
      rangeStart: '2026-11-22',
      rangeEnd: '2026-12-21',
      locale: 'en',
      workSettings: offDaysRule,
    });
    const day = (iso: string) => month.days.find((d) => d.iso === iso)!;

    for (const iso of ['2026-12-03', '2026-12-04']) {
      expect(day(iso).entries.map((e) => e.id)).toEqual(['3']);
      expect([day(iso).leaveCount, day(iso).errandCount, day(iso).count]).toEqual([0, 1, 1]);
      expect(day(iso).visibleNames).toEqual(['Cy']);
    }
    expect([day('2026-12-02').leaveCount, day('2026-12-02').errandCount]).toEqual([1, 0]);
    expect([day('2026-12-05').leaveCount, day('2026-12-05').errandCount]).toEqual([1, 1]);
  });
});

describe('formatCalendarDate', () => {
  it('uses English digits when locale is English, even for Jalali dates', () => {
    expect(formatCalendarDate('2026-06-30', 'en')).toBe('1405/04/09');
  });

  it('uses Persian digits when locale is Persian', () => {
    expect(formatCalendarDate('2026-06-30', 'fa')).toBe('۱۴۰۵/۰۴/۰۹');
  });
});
