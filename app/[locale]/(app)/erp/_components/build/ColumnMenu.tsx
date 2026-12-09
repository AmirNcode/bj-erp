'use client';

import { useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { MoreHorizontal } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { fieldName } from '@/lib/erp/format';
import { isComputed } from '@/lib/erp/links';
import { isAutomatic, type ErpField } from '@/lib/erp/types';
import type { TableCtx } from '../grid/types';

export type ColumnAction = 'edit' | 'change-type' | 'primary' | 'hide' | 'retire';

const menuItem =
  'flex min-h-10 cursor-pointer items-center rounded-md px-3 text-sm outline-none data-[highlighted]:bg-accent data-[highlighted]:text-accent-foreground';
const tag = 'rounded-sm bg-secondary px-1.5 py-0.5 text-xs font-normal';

/** A column's `…` menu (builders). Moving is drag / Alt+arrows and widths follow the content (owner, 2026-12-07). */
export function ColumnMenu({ ctx, field, onAction }: { ctx: TableCtx; field: ErpField; onAction: (a: ColumnAction) => void }) {
  const t = useTranslations('erp.build');
  const tf = useTranslations('erp.formulas');
  const name = fieldName(field, ctx.locale);
  const usedBy = ctx.table.fields
    .filter((f) => f.active && f.type === 'formula' && f.config.reads?.includes(field.id))
    .map((f) => fieldName(f, ctx.locale));
  const isPrimary = field.id === ctx.table.primary_field_id;
  const auto = isAutomatic(field.type);
  const canPrimary = !isPrimary && ['text', 'number', 'date', 'auto_number'].includes(field.type);

  return (
    <>
      {isPrimary && <span className={tag}>{t('primaryTag')}</span>}
      <DropdownMenu.Root>
        <DropdownMenu.Trigger asChild>
          <Button
            variant="ghost"
            size="icon-sm"
            aria-label={t('columnMenu', { name })}
            aria-keyshortcuts={isPrimary ? undefined : 'Alt+ArrowLeft Alt+ArrowRight'}
            className="shrink-0 max-md:size-11"
          >
            <MoreHorizontal aria-hidden="true" />
          </Button>
        </DropdownMenu.Trigger>
        <DropdownMenu.Portal>
          <DropdownMenu.Content align="start" sideOffset={4} className="z-50 min-w-52 rounded-lg border bg-popover p-1 font-normal text-popover-foreground">
            <DropdownMenu.Item className={menuItem} onSelect={() => onAction('edit')}>{t('editSettings')}</DropdownMenu.Item>
            {!auto && !isComputed(field.type) && (usedBy.length > 0 ? (
              <DropdownMenu.Item className={`${menuItem} flex-col items-start justify-center py-1.5 opacity-70`} disabled>
                <span>{t('changeType')}</span>
                <span className="text-xs text-muted-foreground">{tf('usedBy', { names: usedBy.join(ctx.locale === 'fa' ? '، ' : ', ') })}</span>
              </DropdownMenu.Item>
            ) : (
              <DropdownMenu.Item className={menuItem} onSelect={() => onAction('change-type')}>{t('changeType')}</DropdownMenu.Item>
            ))}
            {canPrimary && <DropdownMenu.Item className={menuItem} onSelect={() => onAction('primary')}>{t('setPrimary')}</DropdownMenu.Item>}
            {!isPrimary && <DropdownMenu.Item className={menuItem} onSelect={() => onAction('hide')}>{t('hideField')}</DropdownMenu.Item>}
            {!auto && (
              <>
                <DropdownMenu.Separator className="my-1 h-px bg-border" />
                <DropdownMenu.Item className={`${menuItem} text-destructive`} onSelect={() => onAction('retire')}>{t('retireField')}</DropdownMenu.Item>
              </>
            )}
          </DropdownMenu.Content>
        </DropdownMenu.Portal>
      </DropdownMenu.Root>
    </>
  );
}
