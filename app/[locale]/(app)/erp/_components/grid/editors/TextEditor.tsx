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

export function TextEditor({ id, value, onChange, label, autoFocus, invalid, describedBy }: InputEditorProps) {
  return (
    <Input
      id={id}
      value={value}
      onChange={(e) => onChange(e.target.value)}
      aria-label={label}
      aria-invalid={invalid || undefined}
      aria-describedby={describedBy}
      autoFocus={autoFocus}
      className="h-9"
    />
  );
}
