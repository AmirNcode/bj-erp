'use client';

import { useTranslations } from 'next-intl';
import { Check } from 'lucide-react';
import { displayCell, fieldName, formatRial, optionDotClass } from '@/lib/erp/format';
import { formatNumber } from '@/lib/i18n/format';
import type { CurrencyCell, ErpCurrency, ErpField, ErpRow, Person } from '@/lib/erp/types';
import { cn } from '@/lib/utils';

type Locale = 'fa' | 'en';

export const isNumeric = (f: ErpField): boolean => f.type === 'number' || f.type === 'money' || f.type === 'auto_number';

const Empty = () => <span className="text-muted-foreground">—</span>;

/** One cell's value as the grid shows it (spec §8). Editing is another component. */
export function CellView({ row, field, locale, people, currencies }: {
  row: ErpRow; field: ErpField; locale: Locale; people: Record<string, Person>; currencies: ErpCurrency[];
}) {
  const t = useTranslations('erp.grid');
  const v = field.type === 'auto_number' ? row.auto_no ?? undefined : row.cells[field.id];
  if (v === undefined || v === null || v === false || (Array.isArray(v) && v.length === 0)) return <Empty />;
  const ctx = { locale, people, currencies, cells: row.cells };

  switch (field.type) {
    case 'checkbox':
      return <Check className="size-4" role="img" aria-label={t('checked')} />;

    case 'money': {
      const text = displayCell(field, v, ctx);
      if (!text) return <Empty />;
      const rial = row.rial?.[field.id];
      return (
        <div className="text-end tabular-nums">
          <div>{text}</div>
          {rial !== undefined && (
            <div className="text-xs text-muted-foreground">{t('inRials', { value: formatRial(rial, locale) })}</div>
          )}
        </div>
      );
    }

    case 'number':
    case 'auto_number': {
      const text = displayCell(field, v, ctx);
      return text ? <span className="block text-end tabular-nums">{text}</span> : <Empty />;
    }

    case 'currency': {
      const cell = v as CurrencyCell;
      const entry = currencies.find((c) => c.id === cell.c);
      if (!entry) return <Empty />;
      const rate = cell.r !== null && cell.r !== undefined
        ? t('rateTyped', { rate: formatNumber(cell.r, locale, { maximumFractionDigits: 4 }) })
        : t('rateGeneral');
      return (
        <div className={cn(!entry.active && 'text-muted-foreground')}>
          <div className="truncate">{fieldName(entry, locale)}</div>
          <div className="truncate text-xs text-muted-foreground">{rate}</div>
        </div>
      );
    }

    case 'single_select':
    case 'multi_select': {
      const ids = Array.isArray(v) ? v : [String(v)];
      const options = ids.flatMap((id) => {
        const o = field.config?.options?.find((x) => x.id === id);
        return o ? [o] : [];
      });
      if (options.length === 0) return <Empty />;
      return (
        <div className="flex flex-nowrap items-center gap-1">
          {options.map((o) => (
            <span
              key={o.id}
              className={cn(
                'inline-flex shrink-0 items-center gap-1.5 rounded-sm bg-secondary px-1.5 py-0.5 text-xs',
                !o.active && 'text-muted-foreground',
              )}
            >
              <span className={cn('size-2 rounded-full', optionDotClass(o.color))} aria-hidden="true" />
              {o.active ? fieldName(o, locale) : t('retiredOption', { name: fieldName(o, locale) })}
            </span>
          ))}
        </div>
      );
    }

    case 'person': {
      const p = typeof v === 'string' ? people[v] : undefined;
      if (!p) return <Empty />;
      return p.active
        ? <span className="block truncate">{p.full_name}</span>
        : <span className="block truncate text-muted-foreground">{t('inactivePerson', { name: p.full_name })}</span>;
    }

    default: {
      const text = displayCell(field, v, ctx);
      return text ? <span className="block truncate" title={text}>{text}</span> : <Empty />;
    }
  }
}
