'use client';

/**
 * Square segmented control (ERP-UI §3 Tile / List switch; Records / Forms switch with `full`).
 * Buttons with aria-pressed: the choice is local view state, not navigation.
 */
export function Seg<V extends string>({ label, value, options, onChange, full = false }: {
  label: string;
  value: V;
  options: { value: V; label: string; icon?: React.ReactNode; count?: React.ReactNode }[];
  onChange: (v: V) => void;
  full?: boolean;
}) {
  return (
    <div role="group" aria-label={label}
      className={`inline-flex overflow-hidden rounded-md border border-input ${full ? 'w-full' : ''}`}>
      {options.map((o, i) => {
        const on = o.value === value;
        return (
          <button key={o.value} type="button" aria-pressed={on} onClick={() => onChange(o.value)}
            className={`inline-flex items-center justify-center gap-1.5 whitespace-nowrap px-2.5 text-13 outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 ${
              full ? 'h-11 flex-1' : 'h-8'} ${i > 0 ? 'border-s border-input' : ''} ${
              on ? 'bg-secondary font-semibold text-primary' : 'text-muted-foreground hover:text-foreground'}`}>
            {o.icon}
            <span>{o.label}</span>
            {o.count}
          </button>
        );
      })}
    </div>
  );
}
