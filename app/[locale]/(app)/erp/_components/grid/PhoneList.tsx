'use client';

import { useTranslations } from 'next-intl';
import { cellOf, displayCell } from '@/lib/erp/format';
import { formulaDisplay, isComputed, linkRefLabel, lookupDisplay, rollupDisplay, type LinkCtx } from '@/lib/erp/links';
import type { ErpCurrency, ErpField, ErpRow, LinkValue, LinkedTable, LookupItem, Person } from '@/lib/erp/types';
import { cardFields } from '@/lib/erp/tableView';
import { Tag, optionTone } from '../ui/Tag';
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

/**
 * Phones: one card per row (docs/ERP-UI.md §5): number · kind and the due date; the primary value
 * and the status; a second text line and the person. Fields the table lacks are left out.
 */
export function PhoneList({ rows, fields, primaryId, locale, people, currencies, linked, onOpenRow }: {
  rows: ErpRow[]; fields: ErpField[]; primaryId: string; locale: 'fa' | 'en';
  people: Record<string, Person>; currencies: ErpCurrency[]; linked?: Record<string, LinkedTable>;
  onOpenRow?: (id: string) => void;
}) {
  const t = useTranslations('erp.row');
  const tg = useTranslations('erp.grid');
  const tn = useTranslations('erp.names');
  const tl = useTranslations('erp.links');
  const { places } = useErpBoot();
  const primary = fields.find((f) => f.id === primaryId);
  const card = cardFields(fields, primaryId);
  const nf = new Intl.NumberFormat(locale === 'fa' ? 'fa-IR' : 'en-US', { useGrouping: false });
  return (
    <ul className="-mx-4 border-y border-border">
      {rows.map((row) => {
        const ctx = { locale, people, currencies, places, cells: row.cells };
        const text = (f: ErpField | null) => {
          if (!f) return '';
          const v = cellOf(f, row);
          if (f.type === 'names' && Array.isArray(v)) return namesLine(v as NameItem[], row.computed?.[f.id] as NameStatus | undefined, tn('deleted'), locale);
          return isComputed(f.type) ? computedText(row, f, fields, linked, { ...ctx, unknownCurrency: tl('unknownCurrency') }) : displayCell(f, v, ctx);
        };
        const title = text(primary ?? null) || t('untitled');
        const head = [row.auto_no != null ? nf.format(row.auto_no) : '', text(card.kind)].filter(Boolean).join(' · ');
        const due = card.due ? text(card.due) : null;
        const statusId = card.status ? row.cells[card.status.id] : null;
        const statusOpt = card.status && typeof statusId === 'string'
          ? (card.status.config?.options ?? []).find((o) => o.id === statusId) : undefined;
        const sub = text(card.sub);
        const who = card.person ? text(card.person) : null;
        const body = (
          <>
            {(head || card.due) && (
              <span className="flex items-center justify-between gap-2 text-xs text-muted-foreground">
                <span className="truncate tabular-nums">{head}</span>
                {card.due && <span className="shrink-0 tabular-nums">{due ? tg('dueOn', { date: due }) : tg('noDue')}</span>}
              </span>
            )}
            <span className="mt-1 flex items-start justify-between gap-2">
              <span className="min-w-0 truncate font-semibold">{title}</span>
              {statusOpt && <Tag tone={optionTone(statusOpt.color)} className="shrink-0">{text(card.status)}</Tag>}
            </span>
            {(sub || card.person) && (
              <span className="mt-1 flex items-center justify-between gap-2 text-sm text-muted-foreground">
                <span className="min-w-0 truncate">{sub}</span>
                {card.person && <span className="shrink-0">{who || tg('unassigned')}</span>}
              </span>
            )}
          </>
        );
        return (
          <li key={row.id} className="border-b border-border last:border-b-0">
            {onOpenRow ? (
              <button
                type="button"
                onClick={() => onOpenRow(row.id)}
                className="block min-h-11 w-full bg-background px-4 py-3 text-start outline-none active:bg-row-hover focus-visible:ring-[3px] focus-visible:ring-inset focus-visible:ring-ring/50"
              >
                {body}
              </button>
            ) : (
              <div className="min-h-11 px-4 py-3">{body}</div>
            )}
          </li>
        );
      })}
    </ul>
  );
}
