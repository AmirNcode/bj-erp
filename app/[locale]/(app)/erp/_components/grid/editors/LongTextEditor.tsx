'use client';

import { useTranslations } from 'next-intl';
import { Textarea } from '@/components/ui/textarea';
import type { InputEditorProps } from './TextEditor';

/** Enter inserts a newline; Ctrl/Cmd+Enter saves (handled by CellEditor). */
export function LongTextEditor({ id, value, onChange, label, autoFocus, invalid, describedBy }: InputEditorProps) {
  const t = useTranslations('erp.edit');
  const hint = `${id}-hint`;
  return (
    <div className="grid gap-1">
      <Textarea
        id={id}
        value={value}
        onChange={(e) => onChange(e.target.value)}
        rows={4}
        aria-label={label}
        aria-invalid={invalid || undefined}
        aria-describedby={[describedBy, hint].filter(Boolean).join(' ')}
        autoFocus={autoFocus}
        className="min-h-24 whitespace-pre-wrap"
      />
      <p id={hint} className="whitespace-normal text-xs text-muted-foreground">{t('longTextHint')}</p>
    </div>
  );
}
