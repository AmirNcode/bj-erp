'use client';

import { Input } from '@/components/ui/input';

export type InputEditorProps = {
  id: string;
  value: string;
  onChange: (v: string) => void;
  label: string;
  autoFocus?: boolean;
  invalid?: boolean;
  describedBy?: string;
};

export function TextEditor({ id, value, onChange, label, autoFocus, invalid, describedBy, ltr, inputMode, suffix }: InputEditorProps & {
  ltr?: boolean; inputMode?: React.HTMLAttributes<HTMLInputElement>['inputMode']; suffix?: string;
}) {
  const input = (
    <Input
      id={id}
      value={value}
      onChange={(e) => onChange(e.target.value)}
      aria-label={label}
      aria-invalid={invalid || undefined}
      aria-describedby={describedBy}
      autoFocus={autoFocus}
      dir={ltr ? 'ltr' : undefined}
      inputMode={inputMode}
      className="h-9"
    />
  );
  if (!suffix) return input;
  return (
    <div className="flex items-center gap-2">
      {input}
      <span className="shrink-0 text-sm text-muted-foreground">{suffix}</span>
    </div>
  );
}
