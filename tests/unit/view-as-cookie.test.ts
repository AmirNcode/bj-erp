import { afterEach, describe, expect, it, vi } from 'vitest';

// VIEW_AS_COOKIE_ATTRS reads NODE_ENV once at import, so each case re-imports the module.
async function load(env: string) {
  vi.resetModules();
  vi.stubEnv('NODE_ENV', env);
  return import('@/lib/supabase/constants');
}

afterEach(() => { vi.unstubAllEnvs(); });

describe('viewAsCookieAttrs', () => {
  it('keeps Secure in production over https', async () => {
    const { viewAsCookieAttrs } = await load('production');
    expect(viewAsCookieAttrs('https').secure).toBe(true);
  });

  it('keeps Secure in production when the proxy sent no protocol', async () => {
    const { viewAsCookieAttrs } = await load('production');
    expect(viewAsCookieAttrs(null).secure).toBe(true);
    expect(viewAsCookieAttrs(undefined).secure).toBe(true);
  });

  it('drops Secure for a production build served over plain http (LAN test stacks)', async () => {
    const { viewAsCookieAttrs } = await load('production');
    expect(viewAsCookieAttrs('http').secure).toBe(false);
    expect(viewAsCookieAttrs('HTTP, https').secure).toBe(false);
  });

  it('never sets Secure outside production', async () => {
    const { viewAsCookieAttrs } = await load('development');
    expect(viewAsCookieAttrs('https').secure).toBe(false);
  });

  it('keeps the other attributes', async () => {
    const { viewAsCookieAttrs } = await load('production');
    expect(viewAsCookieAttrs('http')).toMatchObject({ httpOnly: true, sameSite: 'lax', path: '/', maxAge: 86400 });
  });
});
