import { expect, it, vi } from 'vitest';
import { localeRedirect } from '../../lib/i18n/redirect';

vi.mock('next/navigation', () => ({
  redirect: (path: string) => { throw new Error(path); },
}));

it.each([
  ['/login', 'fa', '/login'],
  ['/login', 'en', '/en/login'],
  ['/', 'fa', '/'],
  ['/', 'en', '/en'],
  ['/login', 'unknown', '/login'],
  ['/manage/employees?filter=reports', 'en', '/en/manage/employees?filter=reports'],
])('redirects %s in %s directly to %s', (path, locale, expected) => {
  expect(() => localeRedirect(path, locale)).toThrow(new Error(expected));
});
