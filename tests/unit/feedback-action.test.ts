import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const mocks = vi.hoisted(() => ({ rpc: vi.fn(), cookie: vi.fn(), requireCaller: vi.fn() }));
vi.mock('next/headers', () => ({
  cookies: async () => ({ has: mocks.cookie }),
  headers: async () => new Headers({ 'user-agent': 'Real UA' }),
}));
vi.mock('@/lib/auth/context', () => ({ requireCaller: mocks.requireCaller }));
vi.mock('next-intl/server', () => ({ getTranslations: async () => (key: string) => key }));

import { submitFeedback } from '@/lib/actions/feedback';
import { dbErr } from '@/lib/errors/db-error';

const ID = '1a2b3c4d-0000-4000-8000-000000000001';
const jpeg = (n = 30) => Buffer.concat([Buffer.from([0xff, 0xd8, 0xff]), Buffer.alloc(n - 3, 0x41)]).toString('base64');
const client = { page: '/x', locale: 'fa', screen: '390x844', window: '390x700', display: 'browser' as const };
const input = { id: ID, body: ' سلام\u0000 ', images: [{ base64: jpeg() }], client };
let errors: ReturnType<typeof vi.spyOn>;

beforeEach(() => {
  vi.clearAllMocks();
  vi.stubEnv('APP_VERSION', 'v-test');
  errors = vi.spyOn(console, 'error').mockImplementation(() => {});
  mocks.cookie.mockReturnValue(false);
  mocks.requireCaller.mockResolvedValue({ ok: true, supabase: { rpc: mocks.rpc } });
  mocks.rpc.mockResolvedValue({ error: null });
});
afterEach(() => {
  vi.unstubAllEnvs();
  errors.mockRestore();
});

describe('submitFeedback', () => {
  it('sends the cleaned text; version and browser come from the server', async () => {
    const forged = { ...client, app_version: 'fake', user_agent: 'fake', ip: '1.2.3.4' };
    expect(await submitFeedback({ ...input, client: forged })).toEqual({ ok: true });
    expect(mocks.rpc).toHaveBeenCalledWith('app_submit_feedback', {
      p_id: ID,
      p_body: 'سلام',
      p_meta: { ...client, app_version: 'v-test', user_agent: 'Real UA' },
      p_images: [jpeg()],
    });
  });

  it('refuses during View as and without a session', async () => {
    mocks.cookie.mockImplementation((name: string) => name === 'bj-view-as');
    expect(await submitFeedback(input)).toMatchObject({ ok: false, error: 'viewAsReadOnly' });
    mocks.cookie.mockReturnValue(false);
    mocks.requireCaller.mockResolvedValue({ ok: false, error: 'notAuthenticated' });
    expect(await submitFeedback(input)).toMatchObject({ ok: false, error: 'notAuthenticated' });
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it.each([
    ['4 images', { images: Array.from({ length: 4 }, () => ({ base64: jpeg() })) }],
    ['a PNG', { images: [{ base64: Buffer.from('\x89PNG\r\n\x1a\n0000', 'latin1').toString('base64') }] }],
    ['broken base64', { images: [{ base64: '/9j/not base64!' }] }],
    ['a wrong length', { images: [{ base64: '/9j/A' }] }],
    ['409,601 bytes', { images: [{ base64: jpeg(409_601) }] }],
    ['no list', { images: 'x' as unknown as { base64: string }[] }],
    ['an empty entry', { images: [null] as unknown as { base64: string }[] }],
    ['a bad id', { id: 'x' }],
    ['no text', { body: ' \n' }],
    ['2,001 characters', { body: 'x'.repeat(2001) }],
    ['text that is not text', { body: 5 as unknown as string }],
  ])('refuses %s before the database', async (_name, change) => {
    expect(await submitFeedback({ ...input, ...change })).toMatchObject({ ok: false, error: 'feedbackInvalid' });
    expect(mocks.rpc).not.toHaveBeenCalled();
  });

  it('accepts exactly 409,600 bytes and 2,000 emoji', async () => {
    expect(await submitFeedback({ ...input, body: '😀'.repeat(2000), images: [{ base64: jpeg(409_600) }] })).toEqual({ ok: true });
  });

  it('passes known refusals on', async () => {
    mocks.rpc.mockResolvedValue({ error: { code: 'P0001', message: 'feedback: daily limit' } });
    expect(await submitFeedback(input)).toMatchObject({ ok: false, error: 'feedbackDailyLimit' });
    mocks.rpc.mockResolvedValue({ error: { code: '25006', message: 'cannot execute INSERT in a read-only transaction' } });
    expect(await submitFeedback(input)).toMatchObject({ ok: false, error: 'viewAsReadOnly' });
    expect(errors).not.toHaveBeenCalled();
  });

  it('logs the code of an unexpected error, never its message', async () => {
    mocks.rpc.mockResolvedValue({ error: { code: '22P05', message: 'PRIVATE TEXT' } });
    expect(await submitFeedback(input)).toMatchObject({ ok: false, error: 'unexpected' });
    expect(errors).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(errors.mock.calls)).toContain('22P05');
    expect(JSON.stringify(errors.mock.calls)).not.toContain('PRIVATE');
  });
});

describe('feedback messages', () => {
  it.each([
    ['feedback: invalid input', 'feedbackInvalid'],
    ['feedback: daily limit', 'feedbackDailyLimit'],
    ['feedback: storage full', 'feedbackStorageFull'],
    ['feedback: gone', 'feedbackGone'],
  ])('%s is mapped and not logged', async (raw, key) => {
    expect((await dbErr(raw)).error).toBe(key);
    expect(errors).not.toHaveBeenCalled();
  });
});
