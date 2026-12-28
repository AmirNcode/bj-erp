import { cleanup, render, screen } from '@testing-library/react';
import { afterEach, describe, it, expect, vi } from 'vitest';
import { NextIntlClientProvider } from 'next-intl';
import { fullPerms, type Perms } from '@/lib/permissions/catalog';
import { MainNav } from '@/app/[locale]/(app)/_components/MainNav';

let mockPathname = '/fa/home';
vi.mock('next/navigation', () => ({
  usePathname: () => mockPathname,
  useRouter: () => ({ refresh: vi.fn(), prefetch: vi.fn() }),
}));
vi.mock('@/i18n/navigation', () => ({
  usePathname: () => mockPathname,
  useRouter: () => ({ replace: vi.fn() }),
}));
vi.mock('@/lib/actions/profile', () => ({ updateMyPrefs: vi.fn(async () => ({ ok: true })) }));
vi.mock('@/lib/actions/refresh', () => ({ refreshRoute: vi.fn() }));
vi.mock('@/lib/actions/feedback', () => ({ submitFeedback: vi.fn() }));

afterEach(() => {
  mockPathname = '/fa/home';
  cleanup();
});

// The HR preset as seeded (migration 20261013200001), trimmed to what the nav reads.
const HR: Perms = { people: 'edit', people_create: 'edit', departments: 'edit', leave_requests: 'read', reports: 'read', approval_steps: 'edit', leave_balances: 'edit', calendar: 'read', finance: 'read', work_settings: 'edit', holidays: 'edit' };

const messages = {
  nav: { primary: 'ناوبری اصلی', home: 'خانه', request: 'درخواست', calendar: 'تقویم', organization: 'سازمان', profile: 'پروفایل', manage: 'مدیریت', employees: 'کارکنان', departments: 'واحدها', approvals: 'تأییدها', requests: 'بایگانی درخواست‌ها', approvalSteps: 'مراحل تأیید', reports: 'گزارش‌ها', absences: 'غایبین', finance: 'امور مالی', settings: 'تنظیمات', language: 'زبان' },
  profile: { language: 'زبان', langFa: 'فارسی', langEn: 'English' },
  refresh: { updated: 'به‌روزرسانی {time}', pending: '...' },
  feedback: { open: 'ارسال بازخورد' },
};

function renderWithIntl(ui: React.ReactElement) {
  return render(
    <NextIntlClientProvider locale="fa" messages={messages}>
      {ui}
    </NextIntlClientProvider>
  );
}

describe('MainNav', () => {
  it('shows Organization in the side panel only — mobile reaches it from Profile', () => {
    renderWithIntl(<MainNav roles={['employee']} perms={{}} locale="fa" />);
    const link = screen.getByTestId('nav-organization');
    expect(link.getAttribute('href')).toBe('/fa/organization');
    expect(link.closest('li')?.className).toContain('hidden');
    expect(link.closest('li')?.className).toContain('md:block');
  });

  it('offers Send feedback above Help, with a title for the narrow rail', () => {
    renderWithIntl(<MainNav roles={['employee']} perms={{}} locale="fa" />);
    const button = screen.getByTestId('feedback-open');
    expect(button.title).toBe('ارسال بازخورد');
    expect(button.className).toContain('nav-link');
    expect(button.querySelector('.nav-label')?.textContent).toBe('ارسال بازخورد');
    expect(button.compareDocumentPosition(screen.getByTestId('nav-help')) & Node.DOCUMENT_POSITION_FOLLOWING).toBeTruthy();
  });

  it('renders a link per role-visible tab with its testid', () => {
    renderWithIntl(<MainNav roles={['employee']} perms={{}} locale="fa" />);
    expect(screen.getByTestId('nav-home')).toBeTruthy();
    expect(screen.getByTestId('nav-calendar')).toBeTruthy();
    // Profile sits in the side-panel footer and, on mobile, in the bar.
    expect(screen.getByTestId('nav-profile')).toBeTruthy();
    expect(screen.getByTestId('nav-profile-tab')).toBeTruthy();
    expect(screen.queryByTestId('nav-manage')).toBeNull();
    expect(screen.queryByTestId('nav-manage-tab')).toBeNull();
    expect(screen.queryByTestId('nav-settings')).toBeNull();
  });
  it('shows the manage group for managers, without admin-only items', () => {
    renderWithIntl(<MainNav roles={['manager']} perms={{}} locale="fa" />);
    // Employees needs people read (2026-11-02); a plain manager gets Approvals only.
    expect(screen.queryByTestId('nav-manage')).toBeNull();
    expect(screen.getByTestId('nav-manage-tab').getAttribute('href')).toBe('/fa/manage');
    expect(screen.getByTestId('nav-approvals')).toBeTruthy();
    expect(screen.queryByTestId('nav-reports')).toBeNull();
    expect(screen.queryByTestId('nav-settings')).toBeNull();
  });
  it('admin gets settings as its own item', () => {
    renderWithIntl(<MainNav roles={['admin']} perms={fullPerms()} locale="fa" />);
    expect(screen.getByTestId('nav-settings')).toBeTruthy();
    expect(screen.getByTestId('nav-reports')).toBeTruthy();
  });
  it('keeps the manage tab active on any manage page', () => {
    mockPathname = '/fa/manage/approvals';
    renderWithIntl(<MainNav roles={['manager']} perms={{ people: 'read' }} locale="fa" />);
    expect(screen.getByTestId('nav-manage-tab').getAttribute('aria-current')).toBe('page');
    expect(screen.getByTestId('nav-approvals').getAttribute('aria-current')).toBe('page');
    expect(screen.getByTestId('nav-manage').getAttribute('aria-current')).toBeNull();
  });
  it('highlights the active tab and marks it as the current page', () => {
    renderWithIntl(<MainNav roles={['employee']} perms={{}} locale="fa" />);

    const homeLink = screen.getByTestId('nav-home');
    // Blueprint: primary text + a rule on mobile, white on the blue side panel.
    expect(homeLink.className).toMatch(/text-primary/);
    expect(homeLink.className).toMatch(/md:text-white/);
    expect(homeLink.getAttribute('aria-current')).toBe('page');
  });
  it('also highlights active tabs when next-intl returns an unprefixed pathname', () => {
    mockPathname = '/home';

    renderWithIntl(<MainNav roles={['employee']} perms={{}} locale="fa" />);

    expect(screen.getByTestId('nav-home').getAttribute('aria-current')).toBe('page');
  });
  it('renders the language switch with the current locale pressed', () => {
    renderWithIntl(<MainNav roles={['employee']} perms={{}} locale="fa" />);
    expect(screen.getByTestId('nav-lang-fa').getAttribute('aria-pressed')).toBe('true');
    expect(screen.getByTestId('nav-lang-en').getAttribute('aria-pressed')).toBe('false');
  });
  it('hr preset: reports, the archive and settings (FR-59)', () => {
    renderWithIntl(<MainNav roles={['hr']} perms={HR} locale="fa" />);
    expect(screen.getByTestId('nav-reports')).toBeTruthy();
    expect(screen.getByTestId('nav-approvals')).toBeTruthy();
    expect(screen.queryByTestId('nav-requests')).toBeNull();
    expect(screen.getByTestId('nav-settings')).toBeTruthy();
  });
  it('hr preset: Finance in the Manage group, no absences link (ruling a)', () => {
    renderWithIntl(<MainNav roles={['hr']} perms={HR} locale="fa" />);
    expect(screen.getAllByTestId('nav-finance')).toHaveLength(1);
    expect(screen.queryByTestId('nav-absences')).toBeNull();
  });
  it('the finance preset gets the Finance tab and no Manage', () => {
    renderWithIntl(<MainNav roles={['employee', 'finance']} perms={{ clearance: 'read', finance: 'read' }} locale="fa" />);
    expect(screen.getByTestId('nav-finance').getAttribute('href')).toBe('/fa/finance');
    expect(screen.queryByTestId('nav-manage-tab')).toBeNull();
  });
  it('the security preset gets no absences tab or link without a watcher row (FR-75)', () => {
    renderWithIntl(
      <MainNav roles={['employee', 'security']} perms={{ people: 'read', leave_balances: 'read', leave_requests: 'read', calendar: 'read' }} locale="fa" />
    );
    expect(screen.queryByTestId('nav-absences')).toBeNull();
  });
  it('a holidays-only role gets Settings and no Manage group', () => {
    renderWithIntl(<MainNav roles={['employee']} perms={{ holidays: 'edit' }} locale="fa" />);
    expect(screen.getByTestId('nav-settings')).toBeTruthy();
    expect(screen.queryByTestId('nav-manage-tab')).toBeNull();
  });
});
