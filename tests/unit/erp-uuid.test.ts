import { afterEach, describe, expect, it, vi } from 'vitest';
import { newId } from '@/lib/erp/uuid';

const V4 = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;

describe('newId', () => {
  afterEach(() => vi.unstubAllGlobals());

  it('returns a v4 uuid', () => {
    expect(newId()).toMatch(V4);
  });

  it('works without crypto.randomUUID (plain-HTTP LAN origin)', () => {
    const real = globalThis.crypto;
    vi.stubGlobal('crypto', { getRandomValues: real.getRandomValues.bind(real) });
    const a = newId();
    const b = newId();
    expect(a).toMatch(V4);
    expect(a).not.toBe(b);
  });
});
