import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { SendFeedback } from '@/components/feedback/SendFeedback';
import { ViewAsProvider } from '@/app/[locale]/(app)/_components/ViewAsContext';
import { submitFeedback } from '@/lib/actions/feedback';
import { prepareScreenshot } from '@/lib/feedback/image';

const toast = vi.hoisted(() => ({ success: vi.fn(), error: vi.fn() }));
vi.mock('sonner', () => ({ toast }));
vi.mock('@/lib/actions/feedback', () => ({ submitFeedback: vi.fn() }));
vi.mock('@/lib/feedback/image', async (original) => ({ ...(await original<object>()), prepareScreenshot: vi.fn() }));

const send = vi.mocked(submitFeedback);
const prepare = vi.mocked(prepareScreenshot);
const revoke = vi.fn();
let urls = 0;

beforeEach(() => {
  vi.resetAllMocks();
  URL.revokeObjectURL = revoke;
  send.mockResolvedValue({ ok: true });
  prepare.mockImplementation(async () => ({ ok: true, value: { base64: `/9j/${++urls}`, previewUrl: `blob:${urls}` } }));
  urls = 0;
  window.history.replaceState(null, '', '/en/sales/7?tab=files&q=secret');
});
afterEach(cleanup);

const show = (viewAs = false) =>
  render(
    <NextIntlClientProvider locale="en" messages={en}>
      <ViewAsProvider value={viewAs ? { name: 'X', personnelNo: null, expiresAt: '2027-01-01T00:00:00Z' } : null}>
        <SendFeedback variant="side" />
      </ViewAsProvider>
    </NextIntlClientProvider>
  );
const open = () => fireEvent.click(screen.getByTestId('feedback-open'));
const box = () => screen.getByTestId('feedback-body') as HTMLTextAreaElement;
const type = (value: string) => fireEvent.change(box(), { target: { value } });
const button = () => screen.getByTestId('feedback-send') as HTMLButtonElement;
const pick = async (n: number) => {
  const files = Array.from({ length: n }, (_, i) => new File(['x'], `${i}.png`));
  await act(async () => { fireEvent.change(screen.getByTestId('feedback-files'), { target: { files } }); });
};
const press = async () => { await act(async () => { fireEvent.click(button()); }); };

describe('SendFeedback', () => {
  it('needs text, and at most 2,000 characters', () => {
    show(); open();
    expect(button().disabled).toBe(true);
    type('  \n ');
    expect(button().disabled).toBe(true);
    type('x'.repeat(2001));
    expect(button().disabled).toBe(true);
    type('😀'.repeat(2000));
    expect(button().disabled).toBe(false);
  });

  it('sends text, images and the page where the dialog was opened, then closes empty', async () => {
    show(); open();
    window.history.replaceState(null, '', '/en/home');
    type('It broke');
    await pick(2);
    await press();
    const sent = send.mock.calls[0][0];
    expect(sent).toMatchObject({ body: 'It broke', images: [{ base64: '/9j/1' }, { base64: '/9j/2' }] });
    expect(sent.client).toMatchObject({ page: '/sales/7?tab=files', locale: 'en', display: 'browser' });
    expect(sent.client.window).toMatch(/^\d+x\d+$/);
    expect(toast.success).toHaveBeenCalledWith(en.feedback.sent);
    await waitFor(() => expect(screen.queryByTestId('feedback-body')).toBeNull());
    expect(revoke.mock.calls.flat()).toEqual(['blob:1', 'blob:2']);
    open();
    expect(box().value).toBe('');
    expect(screen.queryAllByTestId('feedback-preview')).toHaveLength(0);
    type('Again');
    await press();
    expect(send.mock.calls[1][0].id).not.toBe(sent.id);
  });

  it('a refusal keeps everything; an unchanged retry has the same id, an edited one a new id', async () => {
    send.mockResolvedValueOnce({ ok: false, error: 'Too many today' });
    send.mockRejectedValueOnce(new Error('connection lost'));
    send.mockRejectedValueOnce(new Error('connection lost'));
    show(); open();
    type('It broke');
    await pick(1);
    await press();
    expect(screen.getByRole('alert').textContent).toBe('Too many today');
    expect(box().value).toBe('It broke');
    expect(screen.getAllByTestId('feedback-preview')).toHaveLength(1);
    await press();
    expect(screen.getByRole('alert').textContent).toBe(en.feedback.offline);
    type('It broke again');
    await press();
    fireEvent.click(screen.getByRole('button', { name: en.feedback.remove }));
    await press();
    const ids = send.mock.calls.map(([input]) => input.id);
    expect(ids[1]).toBe(ids[0]);
    expect(ids[2]).not.toBe(ids[1]);
    expect(ids[3]).not.toBe(ids[2]);
    expect(send.mock.calls[3][0].images).toEqual([]);
  });

  it('takes 3 images and refuses more', async () => {
    show(); open();
    await pick(4);
    expect(screen.getAllByTestId('feedback-preview')).toHaveLength(3);
    expect(prepare).toHaveBeenCalledTimes(3);
    expect(screen.getByRole('alert').textContent).toBe(en.feedback.tooMany);
    expect((screen.getByTestId('feedback-add') as HTMLButtonElement).disabled).toBe(true);
  });

  it('prepares images one after another and says why one was refused', async () => {
    let release = () => {};
    prepare.mockImplementationOnce(() => new Promise((resolve) => { release = () => resolve({ ok: false, reason: 'unsupported' }); }));
    show(); open();
    type('x');
    await pick(2);
    expect(prepare).toHaveBeenCalledTimes(1);
    expect(button().disabled).toBe(true);
    await act(async () => release());
    expect(prepare).toHaveBeenCalledTimes(2);
    expect(screen.getAllByTestId('feedback-preview')).toHaveLength(1);
    expect(screen.getByRole('alert').textContent).toBe(en.feedback.unsupported);
  });

  it('a refused file keeps the id of an unsent report, an added one changes it', async () => {
    send.mockResolvedValue({ ok: false, error: 'No' });
    show(); open(); type('Same');
    await press();
    prepare.mockResolvedValueOnce({ ok: false, reason: 'unsupported' });
    await pick(1);
    await press();
    await pick(1);
    await press();
    const ids = send.mock.calls.map((c) => c[0].id);
    expect(ids[1]).toBe(ids[0]);
    expect(ids[2]).not.toBe(ids[0]);
  });

  it('previews stay out of usage recordings', async () => {
    show(); open();
    await pick(1);
    expect(screen.getByTestId('feedback-preview').className).toContain('rr-block');
  });

  it('closing discards the images, also one still being prepared', async () => {
    let release = () => {};
    show(); open();
    await pick(1);
    prepare.mockImplementationOnce(() => new Promise((resolve) => { release = () => resolve({ ok: true, value: { base64: '/9j/z', previewUrl: 'blob:late' } }); }));
    await pick(1);
    fireEvent.keyDown(box(), { key: 'Escape' });
    await waitFor(() => expect(screen.queryByTestId('feedback-body')).toBeNull());
    await act(async () => release());
    expect(revoke.mock.calls.flat()).toEqual(['blob:1', 'blob:late']);
    open();
    expect(screen.queryAllByTestId('feedback-preview')).toHaveLength(0);
  });

  it('a send that takes over 30 seconds can be left, and says how it ended', async () => {
    vi.useFakeTimers();
    try {
      let finish: (r: { ok: true }) => void = () => {};
      let breakOff = () => {};
      send.mockImplementationOnce(() => new Promise((resolve) => { finish = resolve; }));
      show(); open(); type('Slow');
      await press();
      fireEvent.keyDown(box(), { key: 'Escape' });
      expect(screen.queryByTestId('feedback-body')).toBeTruthy();
      expect(screen.queryByRole('status')).toBeNull();
      await act(async () => { vi.advanceTimersByTime(30_000); });
      expect(screen.getByRole('status').textContent).toBe(en.feedback.slow);
      await act(async () => { fireEvent.keyDown(box(), { key: 'Escape' }); });
      expect(screen.queryByTestId('feedback-body')).toBeNull();

      // A new report is being written when the old one arrives: it must stay open.
      open(); type('Second');
      await act(async () => finish({ ok: true }));
      expect(toast.success).toHaveBeenCalledTimes(1);
      expect(box().value).toBe('Second');

      send.mockImplementationOnce(() => new Promise((_, reject) => { breakOff = () => reject(new Error('gone')); }));
      await press();
      await act(async () => { vi.advanceTimersByTime(30_000); });
      await act(async () => { fireEvent.keyDown(box(), { key: 'Escape' }); });
      await act(async () => breakOff());
      expect(toast.error).toHaveBeenCalledWith(en.feedback.offline);
    } finally {
      vi.useRealTimers();
    }
  });

  it('is hidden during View as', () => {
    show(true);
    expect(screen.queryByTestId('feedback-open')).toBeNull();
  });
});
