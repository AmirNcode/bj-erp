import { beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({ rpc: vi.fn(), getUser: vi.fn() }));
vi.mock('@/lib/supabase/server', () => ({
  createClient: async () => ({ rpc: mocks.rpc, auth: { getUser: mocks.getUser } }),
}));

import { GET } from '@/app/api/feedback/[id]/[n]/route';

const ID = '1a2b3c4d-0000-4000-8000-000000000001';
const get = (id = ID, n = '1') => GET(new Request('http://x/'), { params: Promise.resolve({ id, n }) });
const JPEG = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0, 1, 2, 3]);

beforeEach(() => {
  vi.clearAllMocks();
  mocks.getUser.mockResolvedValue({ data: { user: { id: 'admin' } } });
  mocks.rpc.mockResolvedValue({ data: JPEG.toString('base64'), error: null });
});

function expectPrivate(response: Response) {
  expect(response.headers.get('cache-control')).toBe('private, no-store');
  expect(response.headers.get('x-content-type-options')).toBe('nosniff');
  expect(response.headers.get('content-security-policy')).toBe("default-src 'none'");
}

describe('GET /api/feedback/[id]/[n]', () => {
  it('gives the admin the exact JPEG', async () => {
    const response = await get(ID, '3');
    expect(response.status).toBe(200);
    expect(response.headers.get('content-type')).toBe('image/jpeg');
    expect(Buffer.from(await response.arrayBuffer()).equals(JPEG)).toBe(true);
    expect(mocks.rpc).toHaveBeenCalledWith('app_admin_feedback_image', { p_id: ID, p_position: 3 });
    expectPrivate(response);
  });

  it('refuses a signed-out caller', async () => {
    mocks.getUser.mockResolvedValue({ data: { user: null } });
    const response = await get();
    expect(response.status).toBe(401);
    expect(mocks.rpc).not.toHaveBeenCalled();
    expectPrivate(response);
  });

  it.each([['not-an-id', '1'], [ID, '0'], [ID, '4'], [ID, '1.0'], [ID, 'x']])('answers 404 for %s / %s', async (id, n) => {
    const response = await get(id, n);
    expect(response.status).toBe(404);
    expect(mocks.rpc).not.toHaveBeenCalled();
    expectPrivate(response);
  });

  it('answers 404 for a refused caller and for a missing image alike', async () => {
    mocks.rpc.mockResolvedValueOnce({ data: null, error: { code: '42501', message: 'admin only' } });
    const refused = await get();
    mocks.rpc.mockResolvedValueOnce({ data: null, error: null });
    const missing = await get();
    for (const response of [refused, missing]) {
      expect(response.status).toBe(404);
      expectPrivate(response);
    }
    expect(await refused.text()).toBe(await missing.text());
  });
});
