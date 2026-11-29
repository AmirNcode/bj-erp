'use client';

/**
 * FR-94 (CEO feedback §5): the Products tab — the company's product families, styled like the
 * Customers list (sortable table on desktop, one card per product on phones). A product pre-fills
 * the empty cells of an item row when it is picked there. Everyone with Sales reads the list;
 * people who manage Sales settings add (on its own page) and edit.
 */

import { useMemo, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { EmptyState } from '@/components/EmptyState';
import { LinkPending } from '@/components/LinkPending';
import { productLabel } from '@/lib/sales/products';
import { nameKey } from '@/lib/sales/inquiry';
import type { Product } from '@/lib/sales/types';
import { Tag, useSalesFormat } from './parts';
import { SortTh, TD } from './SortTh';
import { cn } from '@/lib/utils';
import { useViewAs } from '../../_components/ViewAsContext';

type SortKey = 'name' | 'code' | 'columns' | 'used' | 'status';

export function ProductsList({ products, canEdit }: { products: Product[]; canEdit: boolean }) {
  const t = useTranslations('sales');
  const f = useSalesFormat();
  const router = useRouter();
  const viewAs = useViewAs();
  const [query, setQuery] = useState('');
  const [sort, setSort] = useState<{ key: SortKey; dir: 'asc' | 'desc' }>({ key: 'name', dir: 'asc' });
  const href = (id: string) => `/${f.locale}/sales/products/${id}`;
  const label = (p: Product) => productLabel(p, f.locale);

  const shown = useMemo(() => {
    const q = nameKey(query);
    const hit = q ? products.filter((p) => [p.name_fa, p.name_en, p.code ?? ''].some((s) => nameKey(s).includes(q))) : products;
    const value = (p: Product): string | number => {
      switch (sort.key) {
        case 'code': return p.code ?? '';
        case 'columns': return p.fields.length;
        case 'used': return p.used_count;
        case 'status': return p.active ? 0 : 1;
        default: return productLabel(p, f.locale);
      }
    };
    const sign = sort.dir === 'asc' ? 1 : -1;
    return [...hit].sort((a, b) => {
      const x = value(a); const y = value(b);
      const c = typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), f.locale);
      return c * sign || productLabel(a, f.locale).localeCompare(productLabel(b, f.locale), f.locale);
    });
  }, [products, query, sort, f.locale]);

  const click = (key: SortKey) =>
    setSort({ key, dir: sort.key === key ? (sort.dir === 'asc' ? 'desc' : 'asc') : key === 'columns' || key === 'used' ? 'desc' : 'asc' });
  const head = (key: SortKey, text: string, end = false) => (
    <SortTh label={text} active={sort.key === key} dir={sort.dir} align={end ? 'end' : 'start'} onClick={() => click(key)} testId={`sales-psort-${key}`} />
  );
  const num = (n: number) => (n === 0 ? <span className="text-muted-foreground">0</span> : f.number(n));
  const status = (p: Product) => (p.active ? <Tag tone="good">{t('products.active')}</Tag> : <Tag>{t('products.inactive')}</Tag>);

  return (
    <div className="flex flex-col gap-4" data-testid="sales-products">
      {canEdit && viewAs === null ? (
        <div className="flex flex-wrap items-center justify-end gap-2">
          <Button asChild className="relative max-sm:h-11">
            <Link href={`/${f.locale}/sales/products/new`} data-testid="sales-product-add">
              {t('products.add')}<LinkPending />
            </Link>
          </Button>
        </div>
      ) : null}
      <div className="grid gap-2 sm:max-w-xl sm:grid-cols-2">
        <Input value={query} onChange={(e) => setQuery(e.target.value)} placeholder={t('products.search')} aria-label={t('products.search')} data-testid="sales-products-search" />
      </div>
      {products.length === 0 ? <EmptyState message={t('products.empty')} /> : shown.length === 0 ? <EmptyState message={t('list.noMatch')} /> : (
        <>
          <ul className="flex flex-col divide-y divide-border border-y border-border md:hidden">
            {shown.map((p) => (
              <li key={p.id}>
                <Link href={href(p.id)} className="flex flex-col gap-1 py-3">
                  <span className="flex items-center justify-between gap-2">
                    <span className="font-semibold"><bdi>{label(p)}</bdi>{p.code ? <bdi dir="ltr" className="ms-2 text-xs font-normal text-muted-foreground">{p.code}</bdi> : null}</span>
                    {status(p)}
                  </span>
                  <span className="text-xs text-muted-foreground">
                    {t('products.columns')} {f.number(p.fields.length)} · {t('products.usedOn')} {f.number(p.used_count)}
                  </span>
                </Link>
              </li>
            ))}
          </ul>
          <div className="hidden border-b border-border md:block">
            <table className="data-table w-full text-sm" data-testid="sales-products-table">
              <thead>
                <tr>
                  {head('name', t('products.name'))}
                  {head('code', t('products.code'))}
                  {head('columns', t('products.columns'), true)}
                  {head('used', t('products.usedOn'), true)}
                  {head('status', t('products.status'))}
                </tr>
              </thead>
              <tbody className="divide-y divide-border">
                {shown.map((p) => (
                  <tr key={p.id} className={cn('cursor-pointer', !p.active && 'text-muted-foreground')} onClick={() => router.push(href(p.id))} data-testid={`sales-product-${p.code ?? p.id}`}>
                    <td className={TD} title={label(p)}>
                      <Link href={href(p.id)} className="inline-block max-w-[32ch] truncate align-bottom font-semibold text-primary" onClick={(e) => e.stopPropagation()}><bdi>{label(p)}</bdi></Link>
                    </td>
                    <td className={TD}>{p.code ? <bdi dir="ltr">{p.code}</bdi> : <span className="text-muted-foreground">—</span>}</td>
                    <td className={cn(TD, 'text-end tabular-nums')}>{num(p.fields.length)}</td>
                    <td className={cn(TD, 'text-end tabular-nums')}>{num(p.used_count)}</td>
                    <td className={TD}>{status(p)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      )}
    </div>
  );
}
