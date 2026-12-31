'use client';

import { useTranslations } from 'next-intl';
import { TriangleAlert } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { ModalContent } from '../ErpModal';

/**
 * Confirm dialog (ERP-UI §3): centred, 520px, the title is a question with the count, what will
 * happen as a list, warnings in an amber note, a "can't undo" line, Cancel + the verb button.
 */
export function ConfirmDialog({ open, onOpenChange, title, intro, items, warnings = [], cantUndo, confirmLabel, cancelLabel, onConfirm, pending = false, destructive = false, error, children }: {
  open: boolean;
  onOpenChange: (o: boolean) => void;
  title: string;
  intro?: React.ReactNode;
  items?: React.ReactNode[];
  warnings?: React.ReactNode[];
  cantUndo?: React.ReactNode;
  confirmLabel: string;
  /** Default "Cancel"; "No" when the title is a yes / no question. */
  cancelLabel?: string;
  onConfirm: () => void;
  pending?: boolean;
  destructive?: boolean;
  error?: string | null;
  children?: React.ReactNode;
}) {
  const t = useTranslations('erp.common');
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent className="max-h-[92dvh] overflow-y-auto sm:max-w-[520px]">
        <DialogHeader>
          <DialogTitle className="text-lg">{title}</DialogTitle>
          <DialogDescription className={intro ? 'text-sm text-foreground' : 'sr-only'}>{intro ?? title}</DialogDescription>
        </DialogHeader>
        {items && items.length > 0 && (
          <ul className="flex flex-col gap-1.5 rounded-md border border-border px-4 py-3 text-sm">
            {items.map((x, i) => <li key={i} className="list-inside list-disc">{x}</li>)}
          </ul>
        )}
        {children}
        {warnings.length > 0 && (
          <div role="note" className="flex gap-2 rounded-md border border-warning/30 bg-warning-foreground px-3 py-2.5 text-sm text-warning-tag-foreground">
            <TriangleAlert aria-hidden="true" className="mt-0.5 size-4 shrink-0" />
            <div className="flex flex-col gap-1">{warnings.map((w, i) => <p key={i}>{w}</p>)}</div>
          </div>
        )}
        {cantUndo && <p className="text-13 text-muted-foreground">{cantUndo}</p>}
        {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
        <DialogFooter>
          <Button type="button" variant="outline" className="max-md:h-11" onClick={() => onOpenChange(false)}>{cancelLabel ?? t('cancel')}</Button>
          <Button type="button" variant={destructive ? 'destructive' : 'default'} className="max-md:h-11" pending={pending} onClick={onConfirm}>
            {confirmLabel}
          </Button>
        </DialogFooter>
      </ModalContent>
    </Dialog>
  );
}
