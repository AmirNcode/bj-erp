'use client';

import { useTranslations } from 'next-intl';
import { Dialog, DialogDescription, DialogTitle } from '@/components/ui/dialog';
import { ModalContent } from '../ErpModal';

/**
 * Side panel from the end edge (ERP-UI §3): 520px (600px with `wide`), scrim, full screen on phones.
 * Header: context tag + actions + ✕; title 20px; optional tabs. Body scrolls; footer sticks.
 */
export function SidePanel({ open, onOpenChange, title, context, actions, tabs, footer, children, wide = false, description, bodyRef, bodyClassName, closeLabel }: {
  open: boolean;
  onOpenChange: (o: boolean) => void;
  title: React.ReactNode;
  context?: React.ReactNode;
  actions?: React.ReactNode;
  tabs?: React.ReactNode;
  footer?: React.ReactNode;
  children: React.ReactNode;
  wide?: boolean;
  description?: string;
  bodyRef?: React.Ref<HTMLDivElement>;
  /** Replaces the body's padding and scrolling (a body with its own scrolling panes). */
  bodyClassName?: string;
  closeLabel?: string;
}) {
  const t = useTranslations('erp.common');
  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <ModalContent
        closeLabel={closeLabel ?? t('close')}
        className={`inset-y-0 end-0 start-auto top-0 flex h-dvh w-full max-w-none translate-x-0 translate-y-0 flex-col gap-0 rounded-none border-0 border-s border-border p-0 shadow-none rtl:translate-x-0 sm:max-w-none data-[state=closed]:zoom-out-100 data-[state=open]:zoom-in-100 ${
          wide ? 'md:w-[600px]' : 'md:w-[520px]'}`}
      >
        <div className="flex flex-col gap-2 border-b border-border px-5 pt-4 pb-0 max-md:px-4">
          <div className="flex min-h-8 items-center gap-2 pe-10">
            {context && <span className="truncate rounded-sm bg-neutral-tag px-1.5 py-0.5 text-xs font-medium text-neutral-tag-foreground">{context}</span>}
            <div className="ms-auto flex items-center gap-1">{actions}</div>
          </div>
          <DialogTitle className="pb-3 text-xl font-semibold leading-tight">{title}</DialogTitle>
          <DialogDescription className="sr-only">{description ?? (typeof title === 'string' ? title : '')}</DialogDescription>
          {tabs}
        </div>
        <div ref={bodyRef} className={bodyClassName ?? 'min-h-0 flex-1 overflow-y-auto px-5 py-4 max-md:px-4'}>{children}</div>
        {footer && (
          <div className="flex flex-wrap items-center gap-2 border-t border-border bg-background px-5 py-3 max-md:px-4">{footer}</div>
        )}
      </ModalContent>
    </Dialog>
  );
}
