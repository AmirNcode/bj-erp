'use client';

import { useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { MoreHorizontal } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { fieldName } from '@/lib/erp/format';
import type { ErpField } from '@/lib/erp/types';
import type { TableCtx } from '../grid/types';

export type ColumnAction = 'edit' | 'change-type' | 'earlier' | 'later' | 'primary' | 'hide' | 'retire';

const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';
const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs font-normal';

export function ColumnMenu({ ctx, field, onAction }: { ctx: TableCtx; field: ErpField; onAction: (a: ColumnAction) => void }) {
  const t = useTranslations('erp.build');
  const name = fieldName(field, ctx.locale);
  const isPrimary = field.id === ctx.table.primary_field_id;
  const active = ctx.table.fields.filter((f) => f.active).sort((a, b) => a.position - b.position);
  const first = active[0]?.id === field.id;
  const last = active[active.length - 1]?.id === field.id;
  const canPrimary = !isPrimary && ['text', 'number', 'date', 'auto_number'].includes(field.type);

  return (
    <>
      {isPrimary && <span className={tag}>{t('primaryTag')}</span>}
      <DropdownMenu.Root>
        <DropdownMenu.Trigger asChild>
          <Button variant="ghost" size="icon-sm" aria-label={t('columnMenu', { name })} className="ms-auto shrink-0 max-md:size-11">
            <MoreHorizontal aria-hidden="true" />
          </Button>
        </DropdownMenu.Trigger>
        <DropdownMenu.Portal>
          <DropdownMenu.Content align="start" sideOffset={4} className="z-50 min-w-52 rounded-lg border bg-popover p-1 font-normal text-popover-foreground">
            <DropdownMenu.Item className={menuItem} onSelect={() => onAction('edit')}>{t('editSettings')}</DropdownMenu.Item>
            <DropdownMenu.Item className={menuItem} onSelect={() => onAction('change-type')}>{t('changeType')}</DropdownMenu.Item>
            {!first && <DropdownMenu.Item className={menuItem} onSelect={() => onAction('earlier')}>{t('moveEarlier')}</DropdownMenu.Item>}
            {!last && <DropdownMenu.Item className={menuItem} onSelect={() => onAction('later')}>{t('moveLater')}</DropdownMenu.Item>}
            {canPrimary && <DropdownMenu.Item className={menuItem} onSelect={() => onAction('primary')}>{t('setPrimary')}</DropdownMenu.Item>}
            {!isPrimary && <DropdownMenu.Item className={menuItem} onSelect={() => onAction('hide')}>{t('hideField')}</DropdownMenu.Item>}
            <DropdownMenu.Separator className="my-1 h-px bg-border" />
            <DropdownMenu.Item className={`${menuItem} text-destructive`} onSelect={() => onAction('retire')}>{t('retireField')}</DropdownMenu.Item>
          </DropdownMenu.Content>
        </DropdownMenu.Portal>
      </DropdownMenu.Root>
    </>
  );
}
