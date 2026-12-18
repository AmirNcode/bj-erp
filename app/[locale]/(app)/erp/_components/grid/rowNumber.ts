/**
 * Sizes of the grid's sticky "No." column, as CSS lengths. The number slot is as wide as the page's longest
 * row number, so the open button sits right after it and lines up on every row; it grows with the text size.
 */
export function rowNumberSize(lastNumber: number, { select, open }: { select: boolean; open: boolean }): { slot: string; column: string } {
  const digits = String(Math.max(1, lastNumber)).length;
  const slot = `calc(var(--text-base) * ${(digits * 0.65).toFixed(2)})`;
  // Cell padding 24 + checkbox 16 and gap 8; then the number with gap 8 and button 32, or the header's own word.
  const column = `calc(${select ? 48 : 24}px + max(var(--text-base) * 2, ${slot} + ${open ? 40 : 0}px))`;
  return { slot, column };
}
