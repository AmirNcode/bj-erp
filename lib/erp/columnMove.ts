/**
 * Column drag / Alt+arrow reorder (FR-102 feedback 2026-12-02). The grid shows only the
 * visible columns, primary pinned first; `app_erp_move_field(p_field, p_to)` places the
 * field at index `p_to` of ALL the table's fields (retired and hidden included) ordered
 * by position, after taking it out. This turns "drop before visible column i" into that
 * index, or null when nothing would move. Positions are unique in practice (new fields take
 * max + 1, moves renumber); a tie falls back to id here, to created_at then id in SQL.
 */
type Positioned = { id: string; position: number };

export function moveTarget(
  all: readonly Positioned[],
  visibleIds: readonly string[],
  sourceId: string,
  insertAt: number,
): number | null {
  const from = visibleIds.indexOf(sourceId);
  // Index 0 is the pinned primary column: nothing moves before it, and it never moves.
  if (from < 1) return null;
  const at = Math.max(1, Math.min(visibleIds.length, insertAt));
  if (at === from || at === from + 1) return null;
  const order = [...all].sort((a, b) => a.position - b.position || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    .map((f) => f.id)
    .filter((id) => id !== sourceId);
  if (at < visibleIds.length) {
    const i = order.indexOf(visibleIds[at]); // just before that visible column
    return i < 0 ? null : i;
  }
  const i = order.indexOf(visibleIds[visibleIds.length - 1]); // after the last visible column
  return i < 0 ? null : i + 1;
}

/** The Fields menu's list while dragging: `id` placed before index `insertAt`. Same array when nothing moves. */
export function moveInList(ids: string[], id: string, insertAt: number): string[] {
  const from = ids.indexOf(id);
  if (from < 0 || insertAt === from || insertAt === from + 1) return ids;
  const next = ids.filter((x) => x !== id);
  next.splice(Math.max(0, insertAt > from ? insertAt - 1 : insertAt), 0, id);
  return next;
}

/**
 * The fewest `app_erp_move_field` calls that put the listed fields in the order `wanted`, run one
 * after another. The longest run already in order stays still; each other field goes right after the
 * one before it. Fields not listed (primary, retired) are never moved themselves.
 */
export function orderMoves(all: readonly Positioned[], wanted: readonly string[]): { id: string; to: number }[] {
  let order = [...all].sort((a, b) => a.position - b.position || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0)).map((f) => f.id);
  const target = wanted.filter((id) => order.includes(id));

  const at = target.map((id) => order.indexOf(id));
  const len: number[] = [];
  const prev: number[] = [];
  at.forEach((v, i) => {
    len[i] = 1; prev[i] = -1;
    for (let j = 0; j < i; j++) if (at[j] < v && len[j] + 1 > len[i]) { len[i] = len[j] + 1; prev[i] = j; }
  });
  const still = new Set<string>();
  for (let i = len.indexOf(Math.max(0, ...len)); i >= 0; i = prev[i]) still.add(target[i]);

  const moves: { id: string; to: number }[] = [];
  target.forEach((id, i) => {
    if (still.has(id)) return;
    order = order.filter((x) => x !== id);
    const to = i === 0 ? order.findIndex((x) => target.includes(x)) : order.indexOf(target[i - 1]) + 1;
    order.splice(to, 0, id);
    moves.push({ id, to });
  });
  return moves;
}
