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
  'relative flex min-h-[3.75rem] items-center gap-3 border-b border-border px-4 py-2 text-foreground last:border-b-0 outline-none hover:bg-row-hover focus-visible:ring-[3px] focus-visible:ring-inset focus-visible:ring-ring/50';

/** List view table (Tile / List switch): Blueprint data-table with the frames' 10×12 cells and hairlines. */
export const listTable =
  'data-table w-full text-sm [&_td]:whitespace-nowrap [&_td]:border-b [&_td]:border-border [&_td]:px-3 [&_td]:py-2.5 [&_th]:px-3 [&_th]:py-2.5';
