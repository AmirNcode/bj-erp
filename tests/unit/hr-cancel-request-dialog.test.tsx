import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { useEffect } from 'react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { HrCancelRequestDialog } from '@/app/[locale]/(app)/manage/requests/HrCancelRequestDialog';

const mocks = vi.hoisted(() => ({ cancel: vi.fn(), refresh: vi.fn(), success: vi.fn() }));
vi.mock('@/lib/actions/leave/edit', () => ({ hrCancelRequest: mocks.cancel }));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock('sonner', () => ({ toast: { success: mocks.success } }));
vi.mock('@/app/[locale]/(app)/request/_components/RequestSignature', () => ({
  RequestSignatureFields: ({ onChange, onAuthorizedChange }: { onChange: (v: string) => void; onAuthorizedChange: (v: boolean) => void }) => {
    useEffect(() => { onChange('data:image/png;base64,sig'); onAuthorizedChange(true); }, [onChange, onAuthorizedChange]);
    return null;
  },
}));

function open(unpaidMinutes: number) {
  render(
    <NextIntlClientProvider locale="en" messages={en}>
      <HrCancelRequestDialog requestId="r1" requestedMinutes={480} unpaidMinutes={unpaidMinutes} hoursPerDay={8} locale="en" />
    </NextIntlClientProvider>
  );
  fireEvent.click(screen.getByTestId('hr-cancel-r1'));
}
const submit = () => screen.getByTestId('hr-cancel-submit') as HTMLButtonElement;
const reason = () => screen.getByLabelText('Reason for cancelling');

beforeEach(() => {
  vi.clearAllMocks();
  mocks.cancel.mockResolvedValue({ ok: true });
});
afterEach(cleanup);

describe('HrCancelRequestDialog (FR-103)', () => {
  it('shows the paid time going back and the unpaid time removed', () => {
    open(180);
    expect(screen.getByText('Back to the balance: 5 hours')).toBeTruthy();
    expect(screen.getByText(/Unpaid time removed: 3 hours/)).toBeTruthy();
  });
  it('has no unpaid line when nothing was unpaid', () => {
    open(0);
    expect(screen.getByText('Back to the balance: 1 day')).toBeTruthy();
    expect(screen.queryByText(/Unpaid time removed/)).toBeNull();
  });
  it('cannot submit without a reason', () => {
    open(0);
    expect(submit().disabled).toBe(true);
    fireEvent.change(reason(), { target: { value: '  came in  ' } });
    expect(submit().disabled).toBe(false);
  });
  it('sends the trimmed reason and the signature, then refreshes', async () => {
    open(0);
    fireEvent.change(reason(), { target: { value: '  came in  ' } });
    fireEvent.click(submit());
    await waitFor(() => expect(mocks.cancel).toHaveBeenCalledWith({
      requestId: 'r1', reason: 'came in', signatureData: 'data:image/png;base64,sig', signatureAuthorized: true,
    }));
    await waitFor(() => expect(mocks.refresh).toHaveBeenCalled());
    expect(mocks.success).toHaveBeenCalledWith('Leave cancelled.');
  });
  it('shows the error of a refused cancel', async () => {
    mocks.cancel.mockResolvedValue({ ok: false, error: 'nope' });
    open(0);
    fireEvent.change(reason(), { target: { value: 'x' } });
    fireEvent.click(submit());
    expect((await screen.findByTestId('hr-cancel-error')).textContent).toBe('nope');
    expect(mocks.refresh).not.toHaveBeenCalled();
  });
});
