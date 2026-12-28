import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { AppShell } from '@/app/[locale]/(app)/_components/AppShell';
import { PageHeader } from '@/app/[locale]/(app)/_components/PageHeader';
import {
  PageRefreshButton,
  formatUpdatedTime,
} from '@/app/[locale]/(app)/_components/PageRefreshButton';
import { refreshRoute } from '@/lib/actions/refresh';

const routerRefresh = vi.fn();

vi.mock('next/navigation', () => ({
  usePathname: () => '/en/home',
  useRouter: () => ({ refresh: routerRefresh, prefetch: vi.fn() }),
}));

vi.mock('@/i18n/navigation', () => ({
  usePathname: () => '/home',
  useRouter: () => ({ replace: vi.fn() }),
}));
vi.mock('@/lib/actions/profile', () => ({ updateMyPrefs: vi.fn() }));
// AppShell renders the outcome banner; its server action pulls in the Supabase client.
vi.mock('@/lib/actions/leave/outcomes', () => ({ getMyRequestOutcomes: vi.fn() }));
vi.mock('@/lib/actions/view-as', () => ({ endViewAs: vi.fn() }));
vi.mock('@/lib/actions/feedback', () => ({ submitFeedback: vi.fn() }));

vi.mock('@/lib/actions/refresh', () => ({
  refreshRoute: vi.fn(async () => ({ ok: true, refreshedAt: '2026-06-30T21:00:00.000Z' })),
}));

afterEach(() => {
  cleanup();
  vi.clearAllMocks();
});

const messages = {
  nav: { primary: 'Primary', home: 'Home', request: 'Request', calendar: 'Calendar', organization: 'Organization', profile: 'Profile', manage: 'Manage', employees: 'Employees', departments: 'Departments', approvals: 'Approvals', requests: 'Request archive', approvalSteps: 'Approval steps', reports: 'Reports', absences: 'Absences', finance: 'Finance', settings: 'Settings', language: 'Language' },
  profile: { language: 'Language', langFa: 'فارسی', langEn: 'English' },
  refresh: {
    updated: 'Updated {time}',
    pending: 'Updating...',
  },
};

function renderWithIntl(ui: React.ReactElement, locale = 'en') {
  return render(
    <NextIntlClientProvider locale={locale} messages={messages}>
      {ui}
    </NextIntlClientProvider>
  );
}

describe('PageRefreshButton', () => {
  it('formats the server/client label in the company timezone', () => {
    expect(formatUpdatedTime(new Date('2026-07-30T04:30:00.000Z'), 'en')).toBe('8:00 AM');
  });

  it('invalidates the current path and refreshes the route when clicked', async () => {
    renderWithIntl(<PageRefreshButton />);

    fireEvent.click(screen.getByTestId('page-refresh-button'));

    await waitFor(() => {
      expect(refreshRoute).toHaveBeenCalledWith('/en/home');
      expect(routerRefresh).toHaveBeenCalled();
    });
  });
});

describe('PageHeader', () => {
  it('renders the page title without another update pill', () => {
    renderWithIntl(<PageHeader title="Welcome, Amir" />);

    expect(screen.getByRole('heading', { name: 'Welcome, Amir' })).toBeTruthy();
    expect(screen.queryByTestId('page-refresh-button')).toBeNull();
  });
});

describe('AppShell side panel', () => {

  it.each(['en', 'fa'])('in %s, has the phone top bar and one refresh control just before the profile link', (locale) => {
    const { container } = renderWithIntl(
      <AppShell
        roles={['employee']}
        perms={{}}
        locale={locale}
        appName="BJ"
        profile={{ name: 'Amir', subtitle: 'Employee, profile' }}
      >
        <p>content</p>
      </AppShell>,
      locale
    );

    // The only header is the phone top bar (hidden from md up).
    const headers = container.querySelectorAll('header');
    expect(headers).toHaveLength(1);
    expect(headers[0].getAttribute('data-testid')).toBe('mobile-top-bar');
    expect(headers[0].className).toMatch(/md:hidden/);
    const refresh = screen.getAllByTestId('page-refresh-button');
    expect(refresh).toHaveLength(1);
    const profile = screen.getByTestId('nav-profile');
    expect(profile.textContent).toContain('Amir');
    expect(
      refresh[0].compareDocumentPosition(profile) & Node.DOCUMENT_POSITION_FOLLOWING
    ).toBeTruthy();
    // The language switch sits directly below the profile link.
    expect(
      profile.compareDocumentPosition(screen.getByTestId('nav-lang-en')) &
        Node.DOCUMENT_POSITION_FOLLOWING
    ).toBeTruthy();
  });
});
