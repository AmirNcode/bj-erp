'use client';

import { useTranslations } from 'next-intl';
import { displayCell } from '@/lib/erp/format';
import type { ErpCurrency, ErpField, ErpRow, Person } from '@/lib/erp/types';
import { fieldName } from '@/lib/erp/format';

/** Phones: no table, one tappable line per row (primary value + the first two other visible fields). */
export function PhoneList({ rows, fields, primaryId, locale, people, currencies, onOpenRow }: {
  rows: ErpRow[]; fields: ErpField[]; primaryId: string; locale: 'fa' | 'en';
  people: Record<string, Person>; currencies: ErpCurrency[]; onOpenRow?: (id: string) => void;
}) {
  const t = useTranslations('erp.row');
  const primary = fields.find((f) => f.id === primaryId);
  const others = fields.filter((f) => f.id !== primaryId);
  return (
    <ul className="divide-y divide-border border-y border-border">
      {rows.map((row) => {
        const ctx = { locale, people, currencies, cells: row.cells };
        const title = (primary && displayCell(primary, row.cells[primary.id], ctx)) || t('untitled');
        const lines: string[] = [];
        for (const f of others) {
          if (lines.length === 2) break;
          const v = f.type === 'auto_number' ? (row.auto_no ?? undefined) : row.cells[f.id];
          const text = displayCell(f, v, ctx);
          if (text) lines.push(`${fieldName(f, locale)}: ${text}`);
        }
        const body = (
          <>
            <span className="block truncate font-semibold">{title}</span>
            {lines.map((l) => <span key={l} className="block truncate text-sm text-muted-foreground">{l}</span>)}
          </>
        );
        return (
          <li key={row.id}>
            {onOpenRow ? (
              <button
                type="button"
                onClick={() => onOpenRow(row.id)}
                className="block min-h-11 w-full px-1 py-2 text-start outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50"
              >
                {body}
              </button>
            ) : (
              <div className="min-h-11 px-1 py-2">{body}</div>
            )}
          </li>
        );
      })}
    </ul>
  );
}
