import { describe, expect, it } from 'vitest';
import { popPanel, pushPanel, topPanel, type PanelEntry } from '@/lib/erp/panelStack';

const e = (n: number): PanelEntry => ({ rowId: `r${n}`, tableId: 't' });

describe('panelStack', () => {
  it('pushes', () => expect(pushPanel([e(1)], e(2))).toEqual([e(1), e(2)]));
  it('same row on top is a no-op', () => {
    const s = [e(1)];
    expect(pushPanel(s, e(1))).toBe(s);
  });
  it('keeps at most 5, dropping the oldest', () => {
    let s: PanelEntry[] = [];
    for (let i = 1; i <= 6; i++) s = pushPanel(s, e(i));
    expect(s.map((x) => x.rowId)).toEqual(['r2', 'r3', 'r4', 'r5', 'r6']);
  });
  it('pop never empties', () => {
    expect(popPanel([e(1), e(2)])).toEqual([e(1)]);
    expect(popPanel([e(1)])).toEqual([e(1)]);
  });
  it('topPanel', () => {
    expect(topPanel([e(1), e(2)])).toEqual(e(2));
    expect(topPanel([])).toBeUndefined();
  });
});
