import type { ListOption } from '@/lib/erp/types';

/** Tag tones from docs/ERP-UI.md §3 (status colours). Text always sits on the tag. */
export type Tone = 'open' | 'warn' | 'neutral' | 'success' | 'danger' | 'kind';

const TONES: Record<Tone, string> = {
  open: 'bg-secondary text-primary',
  kind: 'bg-secondary text-primary',
  warn: 'bg-warning-foreground text-warning-tag-foreground',
  neutral: 'bg-neutral-tag text-neutral-tag-foreground',
  success: 'bg-success-foreground text-success',
  danger: 'bg-danger-tag text-destructive',
};

export const tagClass = (tone: Tone) =>
  `inline-flex items-center whitespace-nowrap rounded-sm px-1.5 py-0.5 text-xs font-medium ${TONES[tone]}`;

export function Tag({ tone = 'neutral', children, className = '' }: { tone?: Tone; children: React.ReactNode; className?: string }) {
  return <span className={`${tagClass(tone)} ${className}`}>{children}</span>;
}

/** A list option's colour as a tag tone (Status chips, calendar chips, grouped headers). */
export function optionTone(color: ListOption['color'] | undefined): Tone {
  switch (color) {
    case 'green': return 'success';
    case 'red': return 'danger';
    case 'yellow': case 'orange': return 'warn';
    case 'blue': case 'purple': return 'open';
    default: return 'neutral';
  }
}

/** The count tag next to a section or tab title. */
export function Count({ n, label }: { n: number | string; label?: string }) {
  return (
    <span className="rounded-sm bg-secondary px-1.5 py-px text-11 font-semibold text-primary tabular-nums" aria-label={label}>
      {n}
    </span>
  );
}
