'use client';

import { useTranslations } from 'next-intl';
import Link from 'next/link';
import { Check, Lock, Star } from 'lucide-react';
import { cellOf, displayCell, fieldName, formatRial, optionDotClass } from '@/lib/erp/format';
import { tidyText } from '@/lib/erp/cellInput';
import { formatNumber } from '@/lib/i18n/format';
import { formatNumber as formatCount } from '@/lib/erp/format';
import { formatPhone, phoneHref } from '@/lib/erp/phone';
import { nameLock } from '@/lib/erp/names';
import { useErpBoot } from '../ErpBootContext';
import { asValueField } from '@/lib/erp/formula';
import { formulaDisplay, isComputed, linkRefLabel, lookupDisplay, rollupDisplay } from '@/lib/erp/links';
import type {
  CurrencyCell, ErpCurrency, ErpField, ErpRow, LinkValue, LinkedTable, LookupItem, NameItem, NameStatus, Person,
} from '@/lib/erp/types';
import { cn } from '@/lib/utils';

type Locale = 'fa' | 'en';

export const isNumeric = (f: ErpField): boolean =>
  f.type === 'number' || f.type === 'money' || f.type === 'auto_number'
  || f.type === 'percent' || f.type === 'duration' || f.type === 'rating'
  || (f.type === 'formula' && (f.config.kind === 'number' || f.config.kind === 'money'));

const Empty = () => <span className="text-muted-foreground">—</span>;

/** Email / url / phone as a tappable link (always left-to-right); text that does not tidy to itself stays plain. */
export function TextLink({ type, value }: { type: 'email' | 'url' | 'phone'; value: string }) {
  const link = 'block truncate text-primary underline-offset-4 hover:underline';
  // Older numbers are stored as typed; show them dashed and keep them tappable.
  if (type === 'phone') value = formatPhone(value);
  if (tidyText(type, value) !== value) return <span className="block truncate" dir="ltr" title={value}>{value}</span>;
  if (type === 'email') return <a href={`mailto:${encodeURIComponent(value).replace('%40', '@')}`} dir="ltr" title={value} onClick={(e) => e.stopPropagation()} className={link}>{value}</a>;
  if (type === 'phone') return <a href={phoneHref(value)} dir="ltr" title={value} onClick={(e) => e.stopPropagation()} className={link}>{value}</a>;
  let shown = value;
  try {
    const u = new URL(value);
    shown = `${u.host}${u.pathname === '/' ? '' : u.pathname}${u.search}`;
  } catch { /* shown stays the whole text */ }
  return <a href={value} target="_blank" rel="noopener noreferrer" dir="ltr" title={value} onClick={(e) => e.stopPropagation()} className={link}>{shown}</a>;
}

/** Filled and empty stars; the label says "n of max" for screen readers. */
export function RatingStars({ value, max, locale }: { value: number; max: number; locale: Locale }) {
  const t = useTranslations('erp.grid');
  return (
    <span className="inline-flex items-center gap-0.5" role="img" aria-label={t('ratingOf', { n: formatCount(value, 0, locale), max: formatCount(max, 0, locale) })}>
      {Array.from({ length: max }, (_, i) => (
        <Star key={i} className={cn('size-4', i < value ? 'fill-current text-amber-500' : 'text-muted-foreground')} aria-hidden="true" />
      ))}
    </span>
  );
}

/** The linked table, its primary field and (lookup / rollup) the field read from it, for a computed field. */
export function resolveComputed(field: ErpField, fields: ErpField[] | undefined, linked: Record<string, LinkedTable> | undefined): {
  target: LinkedTable | undefined; primary: ErpField | undefined; targetField: ErpField | undefined;
} {
  const via = field.type === 'link' ? field : fields?.find((f) => f.id === field.config.link_field_id);
  const target = via?.config.target_table_id ? linked?.[via.config.target_table_id] : undefined;
  return {
    target,
    primary: target?.fields.find((f) => f.id === target.primary_field_id),
    targetField: field.type === 'link' ? undefined : target?.fields.find((f) => f.id === field.config.target_field_id),
  };
}

/** Name list cell: a chip per name. A name that made a row shows a lock and, when its table is open to the person, links to the row; a name whose row was deleted is struck through. */
function NameChips({ items, status, locale }: { items: NameItem[]; status?: NameStatus; locale: Locale }) {
  const t = useTranslations('erp.names');
  const boot = useErpBoot();
  const chip = 'inline-flex max-w-48 shrink-0 items-center gap-1 rounded-sm bg-secondary px-1.5 py-0.5 text-xs';
  return (
    <div className="flex flex-nowrap items-center gap-1">
      {items.map((n) => {
        const lock = nameLock(status, n.id);
        if (lock === 'deleted') {
          return (
            <span key={n.id} className={cn(chip, 'text-muted-foreground')}>
              <span className="truncate line-through">{n.text}</span>
              <span className="sr-only">{t('deleted')}</span>
            </span>
          );
        }
        if (lock === 'created') {
          const entry = status?.[n.id]?.find((e) => !e.deleted && boot.tables.some((x) => x.id === e.table_id));
          const body = (
            <>
              <Lock className="size-3 shrink-0" aria-hidden="true" />
              <span className="truncate">{n.text}</span>
              <span className="sr-only">{t('created')}</span>
            </>
          );
          return entry ? (
            <Link
              key={n.id}
              href={`/${locale}/erp/t/${entry.table_id}?row=${entry.row}`}
              aria-label={t('open', { name: n.text })}
              onClick={(e) => e.stopPropagation()}
              onDoubleClick={(e) => e.stopPropagation()}
              className={cn(chip, 'underline-offset-4 outline-none hover:underline focus-visible:ring-[3px] focus-visible:ring-ring/50')}
            >
              {body}
            </Link>
          ) : <span key={n.id} className={chip}>{body}</span>;
        }
        return <span key={n.id} className={chip}><span className="truncate">{n.text}</span></span>;
      })}
    </div>
  );
}

/** The cell's names as plain text for a phone line: deleted ones are marked, as the chips strike them. */
export function namesLine(items: NameItem[], status: NameStatus | undefined, deletedLabel: string, locale: Locale): string {
  return items.map((n) => (nameLock(status, n.id) === 'deleted' ? `${n.text} (${deletedLabel})` : n.text))
    .join(locale === 'fa' ? '، ' : ', ');
}

function OptionChips({ field, ids, locale }: { field: ErpField; ids: string[]; locale: Locale }) {
  const t = useTranslations('erp.grid');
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

/** Link chips, lookup and rollup values: read from `row.computed`, never from `cells` (spec §7). */
function ComputedView({ row, field, locale, people, currencies, fields, linked, onOpenLinked }: {
  row: ErpRow; field: ErpField; locale: Locale; people: Record<string, Person>; currencies: ErpCurrency[];
  fields?: ErpField[]; linked?: Record<string, LinkedTable>; onOpenLinked?: (rowId: string, tableId: string) => void;
}) {
  const t = useTranslations('erp.grid');
  const tl = useTranslations('erp.links');
  const { places } = useErpBoot();
  const v = row.computed?.[field.id];
  const { target, primary, targetField } = resolveComputed(field, fields, linked);
  const lctx = { locale, people, currencies, places, unknownCurrency: tl('unknownCurrency') };

  if (field.type === 'link') {
    const val = v && typeof v === 'object' && !Array.isArray(v) && 'rows' in v ? (v as LinkValue) : undefined;
    if (!val || val.rows.length === 0) return <Empty />;
    const shown = val.rows.slice(0, 3);
    return (
      <div className="flex flex-nowrap items-center gap-1">
        {shown.map((ref) => {
          const name = linkRefLabel(ref, primary, lctx);
          return (
            <button
              key={ref.id}
              type="button"
              aria-label={tl('open', { name })}
              onClick={(e) => { e.stopPropagation(); if (target) onOpenLinked?.(ref.id, target.id); }}
              onDoubleClick={(e) => e.stopPropagation()}
              className={cn(
                'max-w-40 shrink-0 truncate rounded-sm bg-secondary px-1.5 py-0.5 text-xs outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50',
                target?.retired && 'text-muted-foreground',
              )}
            >
              {name}
            </button>
          );
        })}
        {val.total > shown.length && (
          <span className="shrink-0 rounded-sm bg-secondary px-1.5 py-0.5 text-xs text-muted-foreground">
            {tl('more', { n: formatCount(val.total - shown.length, 0, locale) })}
          </span>
        )}
      </div>
    );
  }

  if (field.type === 'formula') {
    const out = formulaDisplay(field, v, lctx);
    if (!out.main) return <Empty />;
    const numeric = isNumeric(field);
    return (
      <div className={cn('text-muted-foreground', numeric && 'text-end tabular-nums')}>
        <div>{out.main}</div>
        {out.rial && <div className="text-xs">{t('inRials', { value: out.rial })}</div>}
      </div>
    );
  }

  if (field.type === 'lookup') {
    const items = Array.isArray(v) ? (v as LookupItem[]) : [];
    if (!targetField || items.length === 0) return <Empty />;
    if (targetField.type === 'single_select' || targetField.type === 'multi_select') {
      const ids = items.flatMap((it) => (Array.isArray(it.v) ? it.v.filter((x): x is string => typeof x === 'string') : [String(it.v)]));
      return <div className="text-muted-foreground"><OptionChips field={targetField} ids={ids} locale={locale} /></div>;
    }
    const text = lookupDisplay(items, targetField, lctx);
    if (!text) return <Empty />;
    return (
      <span
        className={cn('block truncate text-muted-foreground', asValueField(targetField).type === 'money' && 'text-end tabular-nums')}
        title={text}
      >
        {text}
      </span>
    );
  }

  // rollup
  const out = rollupDisplay(field, v, targetField, lctx);
  if (!out.main) return <Empty />;
  const numeric = typeof v === 'number' || (typeof v === 'object' && v !== null && !Array.isArray(v));
  return (
    <div className={cn('text-muted-foreground', numeric && 'text-end tabular-nums')}>
      <div>{out.main}</div>
      {out.rial && <div className="text-xs">{t('inRials', { value: out.rial })}</div>}
      {out.missing && <div className="text-xs">{tl('rateMissing')}</div>}
    </div>
  );
}

/** One cell's value as the grid shows it (spec §8). Editing is another component. */
export function CellView({ row, field, locale, people, currencies, fields, linked, onOpenLinked }: {
  row: ErpRow; field: ErpField; locale: Locale; people: Record<string, Person>; currencies: ErpCurrency[];
  fields?: ErpField[]; linked?: Record<string, LinkedTable>; onOpenLinked?: (rowId: string, tableId: string) => void;
}) {
  const t = useTranslations('erp.grid');
  const tl = useTranslations('erp.links');
  const { places } = useErpBoot();
  if (isComputed(field.type)) {
    return <ComputedView {...{ row, field, locale, people, currencies, fields, linked, onOpenLinked }} />;
  }
  const v = cellOf(field, row);
  if (v === undefined || v === null || v === false || (Array.isArray(v) && v.length === 0)) return <Empty />;
  const ctx = { locale, people, currencies, places, cells: row.cells };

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

    case 'percent':
    case 'duration': {
      const text = displayCell(field, v, ctx);
      return text ? <span className="block text-end tabular-nums">{text}</span> : <Empty />;
    }

    case 'rating':
      return typeof v === 'number' ? <RatingStars value={v} max={field.config?.max ?? 5} locale={locale} /> : <Empty />;

    case 'email':
    case 'url':
    case 'phone':
      return typeof v === 'string' && v ? <TextLink type={field.type} value={v} /> : <Empty />;

    case 'created_at':
    case 'updated_at': {
      const text = displayCell(field, v, ctx);
      return text ? <span className="block truncate tabular-nums">{text}</span> : <Empty />;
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

    case 'names': {
      const items = Array.isArray(v) ? (v as unknown[]).flatMap((n) => (n && typeof n === 'object' && 'text' in n ? [n as NameItem] : [])) : [];
      return items.length > 0 ? <NameChips items={items} status={row.computed?.[field.id] as NameStatus | undefined} locale={locale} /> : <Empty />;
    }

    case 'single_select':
    case 'multi_select': {
      const ids = (Array.isArray(v) ? v : [String(v)]).filter((x): x is string => typeof x === 'string');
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
      if (Array.isArray(v)) {
        const list = (v as string[]).flatMap((id) => (people[id] ? [people[id]] : []));
        if (list.length === 0) return <Empty />;
        const shown = list.slice(0, 3);
        return (
          <div className="flex flex-nowrap items-center gap-1">
            {shown.map((p) => (
              <span
                key={p.id}
                className={cn('max-w-40 shrink-0 truncate rounded-sm bg-secondary px-1.5 py-0.5 text-xs', !p.active && 'text-muted-foreground')}
              >
                {p.active ? p.full_name : t('inactivePerson', { name: p.full_name })}
              </span>
            ))}
            {list.length > shown.length && (
              <span className="shrink-0 rounded-sm bg-secondary px-1.5 py-0.5 text-xs text-muted-foreground">
                {tl('more', { n: formatCount(list.length - shown.length, 0, locale) })}
              </span>
            )}
          </div>
        );
      }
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
