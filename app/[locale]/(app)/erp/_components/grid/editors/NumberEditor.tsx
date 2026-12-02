'use client';

import { Input } from '@/components/ui/input';
import type { InputEditorProps } from './TextEditor';

/** A text input (not type=number: Persian digits and separators are accepted and normalised on save). */
export function NumberEditor({ id, value, onChange, label, autoFocus, invalid, describedBy, suffix }: InputEditorProps & { suffix?: string }) {
  return (
    <div className="flex items-center gap-2">
      <Input
        id={id}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        inputMode="decimal"
        dir="ltr"
        aria-label={label}
        aria-invalid={invalid || undefined}
        aria-describedby={describedBy}
        autoFocus={autoFocus}
        className="h-9 text-end tabular-nums"
      />
      {suffix && <span className="shrink-0 text-sm text-muted-foreground">{suffix}</span>}
    </div>
  );
}
