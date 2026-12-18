'use client';

/** On / off switch (ERP-UI §3): 32×18 desktop, 40×24 phone, on = success. `label` names the item. */
export function Switch({ checked, onChange, label, disabled = false, pending = false }: {
  checked: boolean; onChange: (v: boolean) => void; label: string; disabled?: boolean; pending?: boolean;
}) {
  return (
    <button type="button" role="switch" aria-checked={checked} aria-label={label} title={label}
      disabled={disabled || pending} aria-busy={pending || undefined}
      onClick={() => onChange(!checked)}
      className={`relative inline-flex h-6 w-10 shrink-0 items-center rounded-full outline-none transition-colors focus-visible:ring-[3px] focus-visible:ring-ring/50 disabled:opacity-50 md:h-[18px] md:w-8 ${
        checked ? 'bg-success' : 'bg-input'} ${pending ? 'animate-pulse' : ''}`}>
      <span aria-hidden="true"
        className={`absolute top-0.5 size-5 rounded-full bg-white transition-[inset-inline-start] md:size-3.5 ${
          checked ? 'start-[calc(100%-1.375rem)] md:start-[calc(100%-1rem)]' : 'start-0.5'}`} />
    </button>
  );
}
