// Merge a server row back into the local one after a save (spec §8).
import type { Cells, ErpRow } from '@/lib/erp/types';

/** The server row, except cells in `pending` (field ids still being edited or saved) keep their local value (or stay absent). */
export function mergeAfterSave(local: ErpRow, server: ErpRow, pending: ReadonlySet<string>): ErpRow {
  if (pending.size === 0) return server;
  const cells: Cells = { ...server.cells };
  for (const id of pending) {
    if (id in local.cells) cells[id] = local.cells[id];
    else delete cells[id];
  }
  return { ...server, cells };
}
