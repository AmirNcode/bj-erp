// Pure: the stack of row panels opened from link chips (spec §7). No Next.js imports.
export type PanelEntry = { rowId: string; tableId: string };

const MAX_DEPTH = 5;

export function pushPanel(stack: PanelEntry[], e: PanelEntry): PanelEntry[] {
  if (stack[stack.length - 1]?.rowId === e.rowId) return stack;
  return [...stack, e].slice(-MAX_DEPTH);
}

/** Never below one entry. */
export function popPanel(stack: PanelEntry[]): PanelEntry[] {
  return stack.length > 1 ? stack.slice(0, -1) : stack;
}

export const topPanel = (stack: PanelEntry[]): PanelEntry | undefined => stack[stack.length - 1];
