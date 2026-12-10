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
