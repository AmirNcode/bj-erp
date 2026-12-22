import { cleanup, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';

const saveWhitenedSignature = vi.fn();
const whitenSavedImage = vi.fn();
let viewAs: object | null = null;
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: vi.fn() }) }));
vi.mock('next-intl', () => ({ useTranslations: () => (key: string) => key }));
vi.mock('@/app/[locale]/(app)/_components/ViewAsContext', () => ({ useViewAs: () => viewAs }));
vi.mock('@/app/[locale]/(app)/request/_components/RequestSignature', () => ({ SignatureCanvas: () => null }));
vi.mock('@/lib/actions/signature', () => ({
  saveWhitenedSignature: (...args: unknown[]) => saveWhitenedSignature(...args),
}));
// jsdom does not decode images: anything named grey is grey.
vi.mock('@/lib/signature/useGreySignature', () => ({
  signatureIsGrey: async (data: string) => data === 'grey',
  useGreySignature: (data: string | null) => data === 'grey',
}));
vi.mock('@/lib/signature/process', () => ({
  loadDataUrl: async () => ({}),
  whitenSavedImage: () => whitenSavedImage(),
}));

import { SavedSignatureCard } from '@/app/[locale]/(app)/profile/SavedSignatureCard';

const initial = { signatureData: 'grey', source: 'upload' as const, updatedAt: '2026-12-01T08:00:00+00:00' };
const image = () => screen.getByTestId('saved-signature-image');

beforeEach(() => {
  viewAs = null;
  saveWhitenedSignature.mockReset().mockResolvedValue({ ok: true });
  whitenSavedImage.mockReset().mockReturnValue('white');
});
afterEach(cleanup);

it('shows the cleaned signature without a warning and stores it', async () => {
  render(<SavedSignatureCard initial={initial} />);
  expect(image().className).toContain('invisible');
  await waitFor(() => expect(image().getAttribute('src')).toBe('white'));
  expect(image().className).not.toContain('invisible');
  expect(screen.queryByTestId('saved-signature-grey')).toBeNull();
  expect(saveWhitenedSignature).toHaveBeenCalledExactlyOnceWith({ signatureData: 'white', updatedAt: '2026-12-01T08:00:00+00:00' });
});

it('View as: shows the cleaned signature and never writes', async () => {
  viewAs = { name: 'x' };
  render(<SavedSignatureCard initial={initial} />);
  await waitFor(() => expect(image().getAttribute('src')).toBe('white'));
  expect(saveWhitenedSignature).not.toHaveBeenCalled();
});

it('keeps the original and warns when it cannot be cleaned safely', async () => {
  whitenSavedImage.mockReturnValue(null);
  render(<SavedSignatureCard initial={initial} />);
  expect(await screen.findByTestId('saved-signature-grey')).toBeTruthy();
  expect(image().getAttribute('src')).toBe('grey');
});
