'use client';

/**
 * Choice buttons instead of a dropdown for ≤ 6 options (ERP-UI §3): bordered boxes with a radio dot
 * (or a checkbox with `multiple`); selected = primary border + choice fill.
 */
type Opt<V> = { value: V; label: string; help?: string; icon?: React.ReactNode; disabled?: boolean };

export function ChoiceButtons<V extends string>(props: {
  label: string; options: Opt<V>[]; columns?: 1 | 2 | 3;
} & ({ multiple?: false; value: V | null; onChange: (v: V) => void } | { multiple: true; value: V[]; onChange: (v: V[]) => void })) {
  const { label, options, columns = 3 } = props;
  const on = (v: V) => (props.multiple ? props.value.includes(v) : props.value === v);
  const pick = (v: V) => {
    if (props.multiple) props.onChange(on(v) ? props.value.filter((x) => x !== v) : [...props.value, v]);
    else props.onChange(v);
  };
  const cols = columns === 1 ? '' : columns === 2 ? 'sm:grid-cols-2' : 'sm:grid-cols-3';
  return (
    <div role={props.multiple ? 'group' : 'radiogroup'} aria-label={label} className={`grid grid-cols-1 gap-2 ${cols}`}>
      {options.map((o) => {
        const sel = on(o.value);
        return (
          <button key={o.value} type="button" disabled={o.disabled}
            role={props.multiple ? 'checkbox' : 'radio'} aria-checked={sel}
            onClick={() => pick(o.value)}
            className={`flex min-h-11 items-start gap-2.5 rounded-md border px-3 py-2.5 text-start outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 disabled:opacity-50 ${
              sel ? 'border-primary bg-choice' : 'border-input bg-background hover:border-primary'}`}>
            <span aria-hidden="true" className={`mt-0.5 inline-flex size-4 shrink-0 items-center justify-center border ${
              props.multiple ? 'rounded-sm' : 'rounded-full'} ${sel ? 'border-primary bg-primary' : 'border-input bg-background'}`}>
              {sel && (props.multiple
                ? <svg viewBox="0 0 12 12" className="size-3 text-white"><path d="M2.5 6.2 5 8.5l4.5-5" fill="none" stroke="currentColor" strokeWidth="1.8" /></svg>
                : <span className="size-1.5 rounded-full bg-white" />)}
            </span>
            {o.icon && <span aria-hidden="true" className="mt-0.5 text-primary">{o.icon}</span>}
            <span className="flex min-w-0 flex-col gap-0.5">
              <span className="text-sm font-medium">{o.label}</span>
              {o.help && <span className="text-xs text-muted-foreground">{o.help}</span>}
            </span>
          </button>
        );
      })}
    </div>
  );
}
