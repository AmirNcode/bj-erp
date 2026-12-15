'use client';

import { useTranslations } from 'next-intl';
import { cellOf, displayCell } from '@/lib/erp/format';
import { formulaDisplay, isComputed, linkRefLabel, lookupDisplay, rollupDisplay, type LinkCtx } from '@/lib/erp/links';
import type { ErpCurrency, ErpField, ErpRow, LinkValue, LinkedTable, LookupItem, Person } from '@/lib/erp/types';
import { erpLabel } from '@/lib/erp/format';
import { useErpBoot } from '../ErpBootContext';
import { namesLine, resolveComputed } from './CellView';
import type { NameItem, NameStatus } from '@/lib/erp/types';

/** Plain text of a link / lookup / rollup value (phone list line). */
function computedText(row: ErpRow, f: ErpField, fields: ErpField[], linked: Record<string, LinkedTable> | undefined, ctx: LinkCtx): string {
  const v = row.computed?.[f.id];
  const { primary, targetField } = resolveComputed(f, fields, linked);
  const sep = ctx.locale === 'fa' ? '، ' : ', ';
  if (f.type === 'link') {
    const val = v && typeof v === 'object' && !Array.isArray(v) && 'rows' in v ? (v as LinkValue) : undefined;
    return (val?.rows ?? []).map((r) => linkRefLabel(r, primary, ctx)).join(sep);
  }
  if (f.type === 'formula') return formulaDisplay(f, v, ctx).main;
  if (f.type === 'lookup') return targetField && Array.isArray(v) ? lookupDisplay(v as LookupItem[], targetField, ctx) : '';
  return rollupDisplay(f, v, targetField, ctx).main;
}

/** Phones: no table, one tappable line per row (primary value + the first two other visible fields). */
export function PhoneList({ rows, fields, primaryId, locale, people, currencies, linked, onOpenRow }: {
  rows: ErpRow[]; fields: ErpField[]; primaryId: string; locale: 'fa' | 'en';
  people: Record<string, Person>; currencies: ErpCurrency[]; linked?: Record<string, LinkedTable>;
  onOpenRow?: (id: string) => void;
}) {
  const t = useTranslations('erp.row');
  const tn = useTranslations('erp.names');
  const tl = useTranslations('erp.links');
  const { places } = useErpBoot();
  const primary = fields.find((f) => f.id === primaryId);
  const others = fields.filter((f) => f.id !== primaryId);
  return (
    <ul className="divide-y divide-border border-y border-border">
      {rows.map((row) => {
        const ctx = { locale, people, currencies, places, cells: row.cells };
        const title = (primary && displayCell(primary, cellOf(primary, row), ctx)) || t('untitled');
        const lines: string[] = [];
        for (const f of others) {
          if (lines.length === 2) break;
          const v = cellOf(f, row);
          const text = f.type === 'names' && Array.isArray(v)
            ? namesLine(v as NameItem[], row.computed?.[f.id] as NameStatus | undefined, tn('deleted'), locale)
            : isComputed(f.type) ? computedText(row, f, fields, linked, { ...ctx, unknownCurrency: tl('unknownCurrency') }) : displayCell(f, v, ctx);
          if (text) lines.push(`${erpLabel(f, locale)}: ${text}`);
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
