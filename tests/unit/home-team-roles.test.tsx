import { cleanup, render, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { HomeBoard } from '@/app/[locale]/(app)/home/HomeBoard';
import { Constants } from '@/lib/supabase/types';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';

vi.mock('@/app/[locale]/(app)/home/PendingApprovalsCard', () => ({ PendingApprovalsCard: () => null }));
vi.mock('@/app/[locale]/(app)/home/RecentRequests', () => ({ RecentRequests: () => null }));

afterEach(cleanup);

function renderTeam(locale: 'fa' | 'en', roles: string[]) {
  render(
    <NextIntlClientProvider locale={locale} messages={locale === 'fa' ? fa : en}>
      <HomeBoard
        board={{
          showApprovals: false,
          pendingCount: 0,
          recent: [],
          directory: [{
            id: 'm1', fullName: 'Sample Person', employeeCode: '1', relation: 'manager', roles,
            departmentNameFa: null, departmentNameEn: null, managerName: null, upcomingTimeOff: [],
          }],
        }}
        locale={locale}
        hoursPerDay={8}
        travelBookings={{}}
        pulse={null}
        pending={null}
        usage={[]}
        timeOff={false}
        nextHoliday={null}
        alternating={[]}
        coverDuties={[]}
      />
    </NextIntlClientProvider>
  );
  return screen.getByTestId('team-member-roles-m1').textContent;
}

// FR-55 D11: role names are English in both languages.
describe.each(['fa', 'en'] as const)('team card role names (%s)', (locale) => {
  it('shows the role names, not the stored keys', () => {
    expect(renderTeam(locale, ['manager', 'employee'])).toBe('Manager, Employee');
  });

  it('shows a dash with no built-in role', () => {
    expect(renderTeam(locale, [])).toBe('—');
  });

  it('shows a name the messages do not know as it is', () => {
    expect(renderTeam(locale, ['Night Shift Lead'])).toBe('Night Shift Lead');
  });

  it('has a name for every role in the database', () => {
    const names = (locale === 'fa' ? fa : en).roles as Record<string, string>;
    expect(Constants.public.Enums.app_role.filter((r) => !names[r])).toEqual([]);
  });
});
