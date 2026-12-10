'use client';

import { useTranslations } from 'next-intl';
import { DialogContent } from '@/components/ui/dialog';

const inCalendar = (target: EventTarget | null) => target instanceof Element && target.closest('.rmdp-portal') !== null;

/**
 * DialogContent for the ERP dialogs. Date fields draw their calendar on the page body (so a
 * scrolling dialog cannot cut it off); a press or focus there must not count as "outside the
 * dialog" and close it. Escape closes an open combobox list first, the dialog second.
 */
export function ModalContent({
  onPointerDownOutside, onInteractOutside, onEscapeKeyDown, closeLabel, ...props
}: React.ComponentProps<typeof DialogContent>) {
  const t = useTranslations('erp.common');
  return (
    <DialogContent
      {...props}
      closeLabel={closeLabel ?? t('close')}
      onEscapeKeyDown={(e) => {
        if (document.activeElement?.matches('[role="combobox"][aria-expanded="true"]')) e.preventDefault();
        else onEscapeKeyDown?.(e);
      }}
      onPointerDownOutside={(e) => {
        if (inCalendar(e.target)) e.preventDefault();
        else onPointerDownOutside?.(e);
      }}
      onInteractOutside={(e) => {
        if (inCalendar(e.target)) e.preventDefault();
        else onInteractOutside?.(e);
      }}
    />
  );
}
