import { describe, expect, it } from 'vitest';
import { rowNumberSize } from '@/app/[locale]/(app)/erp/_components/grid/rowNumber';

describe('rowNumberSize', () => {
  const all = { select: true, open: true };
  it('sizes the number slot by the digits of the last row on the page', () => {
    expect(rowNumberSize(9, all).slot).toBe('calc(var(--text-base) * 0.65)');
    expect(rowNumberSize(10, all).slot).toBe('calc(var(--text-base) * 1.30)');
    expect(rowNumberSize(1200, all).slot).toBe('calc(var(--text-base) * 2.60)');
  });
  it('treats an empty page as one digit', () => {
    expect(rowNumberSize(0, all).slot).toBe(rowNumberSize(1, all).slot);
  });
  it('leaves out the checkbox and the open button when they are not shown', () => {
    expect(rowNumberSize(5, all).column).toContain('calc(48px + max(var(--text-base) * 2, calc(var(--text-base) * 0.65) + 40px))');
    expect(rowNumberSize(5, { select: false, open: false }).column).toContain('calc(24px + max(var(--text-base) * 2, calc(var(--text-base) * 0.65) + 0px))');
  });
});
