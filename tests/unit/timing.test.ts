import { afterEach, expect, it, vi } from 'vitest';
import { timed } from '@/lib/perf/timing';

afterEach(() => {
  vi.restoreAllMocks();
  vi.unstubAllEnvs();
});

it('returns the value and logs elapsed milliseconds by default', async () => {
  vi.stubEnv('BJ_PERF_LOG', undefined);
  const info = vi.spyOn(console, 'info').mockImplementation(() => {});
  vi.spyOn(performance, 'now').mockReturnValueOnce(5).mockReturnValueOnce(6);
  expect(await timed('app-layout', async () => 42)).toBe(42);
  expect(info).toHaveBeenCalledExactlyOnceWith('perf app-layout 1ms');
});

it.each([['0', 10], ['1', 0.9]] as const)('stays silent with flag %s and duration %d', async (flag, ms) => {
  vi.stubEnv('BJ_PERF_LOG', flag);
  const info = vi.spyOn(console, 'info').mockImplementation(() => {});
  vi.spyOn(performance, 'now').mockReturnValueOnce(0).mockReturnValueOnce(ms);
  expect(await timed('request-layout', async () => 1)).toBe(1);
  expect(info).not.toHaveBeenCalled();
});

it('propagates the original error', async () => {
  const error = new Error('failed');
  await expect(timed('app-layout', async () => { throw error; })).rejects.toBe(error);
});
