import { describe, expect, it, vi, beforeEach } from 'vitest';

const { getPendingApprovals } = vi.hoisted(() => ({
  getPendingApprovals: vi.fn(async (...args: [boolean?]) => ({ args, ok: true, requests: [] })),
}));

vi.mock('react', async (orig) => ({
  ...(await orig<typeof import('react')>()),
  // Models React's per-argument-list cache: () and (false) are different keys.
  cache: <A extends unknown[], R>(f: (...a: A) => R) => {
    const m = new Map<string, R>();
    return (...a: A) => {
      const k = JSON.stringify(a);
      if (!m.has(k)) m.set(k, f(...a));
      return m.get(k) as R;
    };
  },
}));
vi.mock('@/lib/actions/leave/approvals', () => ({ getPendingApprovals }));

import { getPendingApprovalsCached } from '@/lib/leave/pendingApprovalsCache';

describe('getPendingApprovalsCached', () => {
  beforeEach(() => getPendingApprovals.mockClear());

  it('shares one read between () and (false), and keeps (true) apart', async () => {
    await getPendingApprovalsCached();
    await getPendingApprovalsCached(false);
    expect(getPendingApprovals).toHaveBeenCalledTimes(1);
    expect(getPendingApprovals).toHaveBeenLastCalledWith(false);
    await getPendingApprovalsCached(true);
    expect(getPendingApprovals).toHaveBeenCalledTimes(2);
    expect(getPendingApprovals).toHaveBeenLastCalledWith(true);
  });
});
