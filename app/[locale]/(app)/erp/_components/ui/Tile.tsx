import Link from 'next/link';
import { LinkPending } from '@/components/LinkPending';

/** Record / form / table tile (ERP-UI §3): white, 1px border, 3px radius, 14×16 padding, hover = primary border. */
export const tileClass =
  'relative flex min-h-28 flex-col gap-1.5 rounded-md border border-border bg-background px-4 py-3.5 text-foreground outline-none transition-colors hover:border-primary focus-within:border-primary focus-visible:ring-[3px] focus-visible:ring-ring/50';

export function TileLink({ href, className = '', children, label }: {
  href: string; className?: string; children: React.ReactNode; label?: string;
}) {
  return (
    <Link href={href} aria-label={label} className={`${tileClass} ${className}`}>
      {children}
      <LinkPending />
    </Link>
  );
}

export const tileNo = 'text-xs text-muted-foreground tabular-nums';
export const tileTitle = 'text-15 font-semibold leading-snug';
export const tileMeta = 'mt-auto flex flex-wrap items-center gap-1.5 text-13 text-muted-foreground';
/** Grid of tiles: 4 per row at 1280px. */
export const tileGrid = 'grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-4';

/** Phone list row (ERP-UI §3): 60-64px, hairline between rows, title 15px semibold, sub-line 12px muted. */
export const listRow =
  'relative flex min-h-16 items-center gap-3 border-b border-border px-4 py-3 text-foreground last:border-b-0 outline-none hover:bg-row-hover focus-visible:ring-[3px] focus-visible:ring-inset focus-visible:ring-ring/50';

/** Roomy Blueprint list table (home List view, Forms, Automations, Access): 12×16 header, 14×16 cells, hairlines; 12px sides on phones. */
export const roomyTable =
  'data-table w-full text-sm [&_th]:px-4 [&_th]:py-3 [&_td]:px-4 [&_td]:py-3.5 [&_td]:align-middle [&_td]:border-b [&_td]:border-border [&_tbody_tr:last-child_td]:border-b-0 max-md:[&_th]:px-3 max-md:[&_td]:px-3';

/** List view table (Tile / List switch): roomy table, one line per cell. */
export const listTable = `${roomyTable} [&_td]:whitespace-nowrap`;
