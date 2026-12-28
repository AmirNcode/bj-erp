import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FeedbackList } from '@/app/[locale]/(app)/admin/feedback/FeedbackList';
import { clearFeedback, getFeedback, setFeedbackSaved } from '@/lib/actions/admin-feedback';
import type { FeedbackItem, FeedbackPage } from '@/lib/admin/types';

vi.mock('@/lib/actions/admin-feedback', () => ({ getFeedback: vi.fn(), setFeedbackSaved: vi.fn(), clearFeedback: vi.fn() }));
const get = vi.mocked(getFeedback);
const save = vi.mocked(setFeedbackSaved);
const clear = vi.mocked(clearFeedback);

const NEWEST = '2026-12-28T10:20:30.123456+00:00';
const item = (n: number, change: Partial<FeedbackItem> = {}): FeedbackItem => ({
  id: `0000000${n}-0000-4000-8000-000000000000`,
  created_at: `2026-12-28T10:20:3${n}.000001+00:00`,
  name: `Person ${n}`,
  personnel_no: `200${n}`,
  body: `Text ${n}`,
  meta: { page: '/sales/7?tab=files', locale: 'fa', screen: '390x844', window: '390x700', display: 'standalone', app_version: 'v1', user_agent: 'UA' },
  images: [],
  saved: false,
  ...change,
});
const page = (items: FeedbackItem[], change: Partial<FeedbackPage> = {}): FeedbackPage => ({
  items, newest: NEWEST, next: null, unsaved: items.filter((i) => !i.saved).length, image_bytes: 0, ...change,
});
const list = (stamp: string) => (
  <NextIntlClientProvider locale="en" messages={en}>
    <FeedbackList stamp={stamp} />
  </NextIntlClientProvider>
);
const answer = (first: FeedbackPage) => get.mockResolvedValueOnce({ ok: true, page: first });
const show = async (first: FeedbackPage) => {
  answer(first);
  const view = render(list('1'));
  await act(async () => {});
  return view;
};
const rows = () => screen.queryAllByTestId('feedback-row');
const clearButton = () => screen.getByTestId('feedback-clear') as HTMLButtonElement;
const press = async (el: HTMLElement) => { await act(async () => { fireEvent.click(el); }); };

beforeEach(() => {
  vi.resetAllMocks();
  save.mockResolvedValue({ ok: true });
  clear.mockResolvedValue({ ok: true, count: 2 });
});
afterEach(cleanup);

describe('Admin › User Feedback', () => {
  it('shows text as text, the reference, the sender and links to the images', async () => {
    await show(page([item(1, { body: '<b>x</b>\nline 2', images: [1, 2] }), item(2, { name: null, personnel_no: null })]));
    const [first, second] = rows();
    expect(within(first).getByText(/<b>x<\/b>/)).toBeTruthy();
    expect(first.querySelector('b')).toBeNull();
    expect(first.textContent).toContain('00000001');
    expect(first.textContent).not.toContain('00000001-0000');
    expect(first.textContent).toContain('Person 1');
    expect(first.textContent).toContain('2001');
    const images = [...first.querySelectorAll('img')].map((i) => i.getAttribute('src'));
    expect(images).toEqual([1, 2].map((n) => `/api/feedback/${item(1).id}/${n}`));
    expect(first.querySelector('a')?.getAttribute('href')).toBe(images[0]);
    expect(within(second).getAllByText('—').length).toBeGreaterThanOrEqual(1);
    expect(first.textContent).toContain('Reported by the browser');
    expect(first.textContent).toContain('/sales/7?tab=files');
  });

  it('saving and unsaving updates the row and the count', async () => {
    await show(page([item(1), item(2)]));
    expect(clearButton().textContent).toContain('(2)');
    const button = within(rows()[0]).getByTestId('feedback-save');
    await press(button);
    expect(save).toHaveBeenLastCalledWith(item(1).id, true);
    expect(button.getAttribute('aria-pressed')).toBe('true');
    expect(clearButton().textContent).toContain('(1)');
    await press(button);
    expect(save).toHaveBeenLastCalledWith(item(1).id, false);
    expect(clearButton().textContent).toContain('(2)');
  });

  it('a refused save changes nothing and says why', async () => {
    save.mockResolvedValue({ ok: false, error: 'Gone' });
    await show(page([item(1)]));
    await press(within(rows()[0]).getByTestId('feedback-save'));
    expect(screen.getByRole('alert').textContent).toBe('Gone');
    expect(clearButton().textContent).toContain('(1)');
  });

  it('clears up to the newest item of the first page, also after Load more', async () => {
    await show(page([item(3), item(2)], { next: '2026-12-28T10:20:32.000001+00:00', unsaved: 3 }));
    get.mockResolvedValueOnce({ ok: true, page: page([item(1, { saved: true })], { newest: 'older', unsaved: 2 }) });
    await press(screen.getByTestId('feedback-more'));
    expect(get).toHaveBeenCalledWith('2026-12-28T10:20:32.000001+00:00');
    expect(rows()).toHaveLength(3);
    expect(screen.queryByTestId('feedback-more')).toBeNull();

    fireEvent.click(clearButton());
    expect(screen.getByRole('alertdialog').textContent).toContain('Clear 2 unsaved feedback items?');
    expect(clear).not.toHaveBeenCalled();
    get.mockResolvedValueOnce({ ok: true, page: page([item(1, { saved: true })]) });
    await press(screen.getByTestId('feedback-clear-confirm'));
    expect(clear).toHaveBeenCalledWith(NEWEST);
    expect(get).toHaveBeenLastCalledWith(null);
    expect(rows()).toHaveLength(1);
    expect(clearButton().disabled).toBe(true);
  });

  it('a page refresh loads the list again and keeps nothing old', async () => {
    const { rerender } = await show(page([item(3), item(2)], { next: 'older', unsaved: 3 }));
    answer(page([item(1)], { unsaved: 3 }));
    await press(screen.getByTestId('feedback-more'));
    // Item 1 was cleared in another tab.
    const later = '2026-12-28T11:00:00.000001+00:00';
    answer(page([item(4), item(3), item(2)], { newest: later }));
    rerender(list('2'));
    await act(async () => {});
    expect(rows().map((r) => r.textContent!.match(/Person \d/)![0])).toEqual(['Person 4', 'Person 3', 'Person 2']);
    expect(clearButton().textContent).toContain('(3)');
    answer(page([]));
    fireEvent.click(clearButton());
    await press(screen.getByTestId('feedback-clear-confirm'));
    expect(clear).toHaveBeenCalledWith(later);
  });

  it('an old answer never replaces a newer one', async () => {
    let late: (r: { ok: true; page: FeedbackPage }) => void = () => {};
    get.mockImplementationOnce(() => new Promise((resolve) => { late = resolve; }));
    const { rerender } = render(list('1'));
    answer(page([item(2)]));
    rerender(list('2'));
    await act(async () => {});
    await act(async () => late({ ok: true, page: page([item(1)]) }));
    expect(rows().map((r) => r.textContent!.match(/Person \d/)![0])).toEqual(['Person 2']);
  });

  it('says that it is loading, and why it could not', async () => {
    get.mockResolvedValueOnce({ ok: false, error: 'Not allowed' });
    render(list('1'));
    expect(screen.getByRole('status').textContent).toBe(en.admin.feedback.loading);
    await act(async () => {});
    expect(screen.queryByRole('status')).toBeNull();
    expect(screen.getByRole('alert').textContent).toBe('Not allowed');
  });

  it('stays out of usage recordings', async () => {
    await show(page([item(1)]));
    expect(rows()[0].closest('.rr-block')).toBeTruthy();
  });

  it('has nothing to clear when everything is saved, and says when there is nothing', async () => {
    await show(page([item(1, { saved: true })]));
    expect(clearButton().disabled).toBe(true);
    cleanup();
    await show(page([], { newest: null, image_bytes: 52_428_800 }));
    expect(screen.getByText(en.admin.feedback.none)).toBeTruthy();
    expect(clearButton().disabled).toBe(true);
    expect(document.body.textContent).toContain('50 of 100 MB for screenshots');
  });
});
