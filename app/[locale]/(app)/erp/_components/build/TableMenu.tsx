'use client';

import { useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { MoreHorizontal } from 'lucide-react';
import { Button } from '@/components/ui/button';

export type TableAction = 'rename' | 'access' | 'forms' | 'automations' | 'work' | 'retired-fields' | 'retire' | 'restore';

const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';

export function TableMenu({ retired, onAction }: { retired: boolean; onAction: (a: TableAction) => void }) {
  const t = useTranslations('erp.build');
  const tErp = useTranslations('erp');
  return (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger asChild>
        <Button variant="ghost" size="icon-sm" aria-label={t('tableMenu')} title={t('tableMenu')} className="max-md:size-11">
          <MoreHorizontal aria-hidden="true" />
        </Button>
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="end" sideOffset={4} className="z-50 min-w-52 rounded-lg border bg-popover p-1 text-popover-foreground">
          <DropdownMenu.Item className={menuItem} onSelect={() => onAction('rename')}>{t('renameTable')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => onAction('access')}>{t('access')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => onAction('forms')}>{t('forms')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => onAction('automations')}>{tErp('auto.menu')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => onAction('work')}>{tErp('work.menu')}</DropdownMenu.Item>
          <DropdownMenu.Item className={menuItem} onSelect={() => onAction('retired-fields')}>{t('retiredFields')}</DropdownMenu.Item>
          <DropdownMenu.Separator className="my-1 h-px bg-border" />
          {retired ? (
            <DropdownMenu.Item className={menuItem} onSelect={() => onAction('restore')}>{t('restoreTable')}</DropdownMenu.Item>
          ) : (
            <DropdownMenu.Item className={`${menuItem} text-destructive`} onSelect={() => onAction('retire')}>{t('retireTable')}</DropdownMenu.Item>
          )}
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );
}
