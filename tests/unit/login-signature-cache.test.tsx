import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, expect, it, vi } from 'vitest';

const calls: string[] = [];
const signInWithCode = vi.fn();
vi.mock('next/image', () => ({ default: () => null }));
vi.mock('@/i18n/navigation', () => ({ Link: ({ children }: { children: React.ReactNode }) => <a>{children}</a> }));
vi.mock('next-intl', () => ({ useTranslations: () => (key: string) => key }));
vi.mock('next/navigation', () => ({
  useRouter: () => ({ push: () => calls.push('push') }),
  useParams: () => ({ locale: 'fa' }),
}));
vi.mock('@/lib/auth/usernameEmail', () => ({ signInWithCode: (...args: unknown[]) => signInWithCode(...args) }));
vi.mock('@/lib/signature/useSavedSignature', () => ({ clearSavedSignatureCache: () => calls.push('clear') }));

import LoginPage from '@/app/[locale]/(auth)/login/page';

afterEach(cleanup);

it('forgets the last person\'s saved signature before the next person\'s pages open', async () => {
  signInWithCode.mockResolvedValue({ error: null, inactive: false, languagePref: 'fa' });
  const { container } = render(<LoginPage />);
  for (const input of container.querySelectorAll('input')) fireEvent.change(input, { target: { value: '1234' } });
  fireEvent.submit(container.querySelector('form')!);
  await waitFor(() => expect(calls).toEqual(['clear', 'push']));
  expect(screen.queryByText('invalidCredentials')).toBeNull();
});
