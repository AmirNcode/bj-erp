import { describe, expect, it } from 'vitest';
import { moveInList, moveTarget, orderMoves } from '@/lib/erp/columnMove';

// a = primary; h = hidden; r = retired (both absent from the visible list).
const all = [
  { id: 'a', position: 0 }, { id: 'b', position: 1 }, { id: 'h', position: 2 },
  { id: 'c', position: 3 }, { id: 'r', position: 4 }, { id: 'd', position: 5 },
];
const visible = ['a', 'b', 'c', 'd'];

/** What app_erp_move_field does with p_to, to check the result end to end. */
function apply(fieldId: string, to: number) {
  const ids = all.map((f) => f.id).filter((id) => id !== fieldId);
  ids.splice(to, 0, fieldId);
  return ids;
}

describe('moveTarget', () => {
  it('moves a column before an earlier visible one', () => {
    const to = moveTarget(all, visible, 'd', 1)!;
    expect(apply('d', to)).toEqual(['a', 'd', 'b', 'h', 'c', 'r']);
  });

  it('moves a column before a later visible one, past a hidden field', () => {
    const to = moveTarget(all, visible, 'b', 3)!;
    expect(apply('b', to)).toEqual(['a', 'h', 'c', 'r', 'b', 'd']);
  });

  it('moves a column after the last visible one', () => {
    const to = moveTarget(all, visible, 'b', 4)!;
    expect(apply('b', to)).toEqual(['a', 'h', 'c', 'r', 'd', 'b']);
  });

  it('returns null for a drop on either side of the column itself', () => {
    expect(moveTarget(all, visible, 'c', 2)).toBeNull();
    expect(moveTarget(all, visible, 'c', 3)).toBeNull();
  });

  it('never moves the primary column or anything before it', () => {
    expect(moveTarget(all, visible, 'a', 3)).toBeNull();
    const to = moveTarget(all, visible, 'c', 0)!; // clamped to just after the primary
    expect(apply('c', to)).toEqual(['a', 'c', 'b', 'h', 'r', 'd']);
  });

  it('ignores a field that is not visible', () => {
    expect(moveTarget(all, visible, 'h', 1)).toBeNull();
  });

  it('orders equal positions by id', () => {
    const tied = [{ id: 'a', position: 0 }, { id: 'c', position: 1 }, { id: 'b', position: 1 }];
    const to = moveTarget(tied, ['a', 'b', 'c'], 'c', 1)!;
    expect(to).toBe(1); // before b: [a, b] without c → index of b
  });
});

describe('moveInList', () => {
  it('drops before an index, in both directions, and keeps the array when nothing moves', () => {
    const ids = ['b', 'c', 'd'];
    expect(moveInList(ids, 'd', 0)).toEqual(['d', 'b', 'c']);
    expect(moveInList(ids, 'b', 3)).toEqual(['c', 'd', 'b']);
    expect(moveInList(ids, 'c', 1)).toBe(ids);
    expect(moveInList(ids, 'c', 2)).toBe(ids);
  });
});

describe('orderMoves', () => {
  const run = (wanted: string[]) => {
    const moves = orderMoves(all, wanted);
    let ids = all.map((f) => f.id);
    for (const m of moves) { ids = ids.filter((x) => x !== m.id); ids.splice(m.to, 0, m.id); }
    return { ids, count: moves.length };
  };
  it('needs no move for the saved order', () => expect(run(['b', 'h', 'c', 'd']).count).toBe(0));
  it('moves one field once, even from one end to the other', () => {
    expect(run(['h', 'c', 'd', 'b']).count).toBe(1);
    expect(run(['d', 'b', 'h', 'c']).count).toBe(1);
  });
  it('reaches every order of the listed fields and leaves the primary first', () => {
    const perms = (a: string[]): string[][] => (a.length < 2 ? [a] : a.flatMap((x, i) => perms(a.filter((_, j) => j !== i)).map((r) => [x, ...r])));
    for (const p of perms(['b', 'h', 'c', 'd'])) {
      const { ids } = run(p);
      expect(ids.filter((x) => p.includes(x))).toEqual(p);
      expect(ids[0]).toBe('a');
    }
  });
});
