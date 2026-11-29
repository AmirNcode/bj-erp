'use client';

/**
 * FR-94 (CEO feedback §5): one product, new (`product` null, /sales/products/new) or existing —
 * its names, code and the ordered item columns it uses, each with its type and an optional
 * default. "Add column" opens an empty row: a name that matches an existing column reuses it,
 * any other name becomes a new item column on Save (lib/sales/productColumns.ts). Defaults are
 * COPIED onto an item row when the product is picked there (only into empty cells); editing a
 * product never touches rows already saved.
 */

import { useMemo, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { ArrowDown, ArrowUp, ChevronLeft, Plus, X } from 'lucide-react';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { deleteSalesProduct, saveSalesProductWithColumns } from '@/lib/actions/sales';
import { isBuiltinColumn } from '@/lib/sales/tree';
import {
  PRODUCT_BUILTINS, buildProductSave, knownColumns, matchColumn, rowProblems,
  type KnownColumn, type ProductDefault, type ProductRow,
} from '@/lib/sales/productColumns';
import type { Bootstrap, CustomValues, FieldType, Product } from '@/lib/sales/types';
import { ConfirmDialog, CustomFieldInput, DateInput, Field, NumberInput, Select, useRun, useSalesFormat } from './parts';
import { TD, TH } from './SortTh';
import { cn } from '@/lib/utils';

const FIELD_TYPES: FieldType[] = ['text', 'number', 'date', 'select', 'yes_no'];
let uidSeq = 0;
const uid = () => `r${++uidSeq}`;

const startRows = (product: Product | null): ProductRow[] =>
  product
    ? product.fields.map((r) => ({ uid: uid(), kind: 'old', field: r.field, default: r.default }))
    : PRODUCT_BUILTINS.map((k) => ({ uid: uid(), kind: 'old', field: k, default: null }));

export function ProductEditor({ product, boot }: { product: Product | null; boot: Bootstrap }) {
  const t = useTranslations('sales');
  const f = useSalesFormat();
  const router = useRouter();
  const { run, pending } = useRun();
  const can = boot.caps.settings;
  const library = boot.fields.filter((d) => d.entity === 'item');
  const [nameFa, setNameFa] = useState(product?.name_fa ?? '');
  const [nameEn, setNameEn] = useState(product?.name_en ?? '');
  const [code, setCode] = useState(product?.code ?? '');
  const [active, setActive] = useState(product?.active ?? true);
  const [initial] = useState(() => startRows(product));
  const [rows, setRows] = useState<ProductRow[]>(initial);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [saving, setSaving] = useState(false);

  const known = useMemo(() => knownColumns(library, (k) => [t(`items.col.${k}`), k]), [library, t]);
  const problems = rowProblems(rows, known);
  const def = (key: string) => library.find((d) => d.key === key);
  const label = (key: string) => (isBuiltinColumn(key) ? t(`items.col.${key}`) : def(key) ? f.fieldLabel(def(key)!) : key);
  const typeOf = (key: string): FieldType | null =>
    isBuiltinColumn(key) ? (key === 'qty' ? 'number' : 'text') : def(key)?.type ?? null;

  const patch = (u: string, change: Partial<Extract<ProductRow, { kind: 'new' }>> & { default?: ProductDefault }) =>
    setRows((prev) => prev.map((r) => (r.uid !== u ? r : { ...r, ...change } as ProductRow)));
  const move = (i: number, by: number) => setRows((prev) => {
    const next = [...prev];
    [next[i], next[i + by]] = [next[i + by], next[i]];
    return next;
  });
  const addRow = () => setRows((prev) => [...prev, { uid: uid(), kind: 'new', name: '', type: 'text', value: null, list: '' }]);

  const strip = (rs: ProductRow[]) => JSON.stringify(rs.map((r) => ({ ...r, uid: '' })));
  const dirty = !product || nameFa !== product.name_fa || nameEn !== product.name_en || code !== (product.code ?? '')
    || active !== product.active || strip(rows) !== strip(initial);
  const valid = !!(nameFa.trim() || nameEn.trim()) && problems.size === 0;

  async function save() {
    const { fields, columns } = buildProductSave(rows, known);
    setSaving(true);
    try {
      const body = { code: code.trim() || null, name_fa: nameFa, name_en: nameEn, active, fields };
      if (!product) {
        const out = await saveSalesProductWithColumns(null, body, columns);
        if (!out.ok) { toast.error(out.error); return; }
        router.push(`/${f.locale}/sales/products/${out.id}`);
        return;
      }
      await run(() => saveSalesProductWithColumns(product.id, body, columns));
    } finally {
      setSaving(false);
    }
  }

  /** Default editor of a column that already exists (built-in or library). */
  const keyEditor = (key: string, value: ProductDefault, onChange: (v: ProductDefault) => void) => {
    if (key === 'qty') {
      return <NumberInput value={typeof value === 'number' ? value : null} ariaLabel={label(key)} className="w-28" disabled={!can} onChange={onChange} />;
    }
    if (isBuiltinColumn(key)) {
      return <Input value={typeof value === 'string' ? value : ''} maxLength={key === 'unit' ? 40 : 200} aria-label={label(key)}
        disabled={!can} className="min-w-40" onChange={(e) => onChange(e.target.value || null)} />;
    }
    const d = def(key);
    if (!d || !can) return <span className="text-muted-foreground">{value === null || value === '' ? '—' : d ? f.custom(d, value as CustomValues[string]) : String(value)}</span>;
    return <div className="min-w-40"><CustomFieldInput def={d} value={(value ?? undefined) as CustomValues[string] | undefined} onChange={onChange} /></div>;
  };

  /** Default editor of a column typed on this page and not yet created. */
  const newEditor = (r: Extract<ProductRow, { kind: 'new' }>) => {
    const set = (v: ProductDefault) => patch(r.uid, { value: v });
    switch (r.type) {
      case 'number': return <NumberInput value={typeof r.value === 'number' ? r.value : null} className="w-28" onChange={set} ariaLabel={t('products.default')} />;
      case 'date': return <div className="w-44"><DateInput value={typeof r.value === 'string' && r.value ? r.value : null} onChange={set} /></div>;
      case 'yes_no': return (
        <Select value={r.value === true ? 'yes' : r.value === false ? 'no' : ''} onChange={(v) => set(v === '' ? null : v === 'yes')} ariaLabel={t('products.default')} className="w-32">
          <option value="">—</option><option value="yes">{t('yes')}</option><option value="no">{t('no')}</option>
        </Select>
      );
      case 'select': return <Input value={r.list} className="min-w-40" placeholder={t('products.listPlaceholder')} aria-label={t('products.default')}
        onChange={(e) => patch(r.uid, { list: e.target.value })} data-testid="sales-product-col-list" />;
      default: return <Input value={typeof r.value === 'string' ? r.value : ''} maxLength={200} className="min-w-40" aria-label={t('products.default')}
        onChange={(e) => set(e.target.value || null)} />;
    }
  };

  const nameCell = (r: Extract<ProductRow, { kind: 'new' }>, m: KnownColumn | null) => {
    const problem = problems.get(r.uid);
    return (
      <div className="flex min-w-44 flex-col gap-1">
        <Input value={r.name} maxLength={80} autoFocus placeholder={t('products.columnName')} aria-label={t('products.columnName')} aria-invalid={problem && problem !== 'name' ? true : undefined}
          onChange={(e) => patch(r.uid, { name: e.target.value })} data-testid="sales-product-col-name" />
        {problem && (problem !== 'name' || r.name !== '') ? <span className="text-xs text-destructive">{t(`products.problem.${problem}`)}</span>
          : m ? <span className="text-xs text-muted-foreground">{t('products.existingColumn')}</span> : null}
      </div>
    );
  };

  const title = product ? (f.locale === 'fa' ? product.name_fa : product.name_en) || product.name_fa || product.name_en : t('products.newTitle');

  return (
    <div className="flex flex-col gap-6" data-testid="sales-product">
      <div className="flex flex-col gap-3">
        <Link href={`/${f.locale}/sales/products`} className="inline-flex w-fit items-center gap-1 text-sm text-primary">
          <ChevronLeft className="size-4 rtl:rotate-180" aria-hidden="true" /> {t('products.back')}
        </Link>
        <h2 className="text-lg font-bold"><bdi>{title}</bdi></h2>
        {!can ? <p className="text-sm text-muted-foreground">{t('products.readOnly')}</p> : null}
      </div>

      <div className="grid max-w-3xl gap-3 sm:grid-cols-2">
        <Field label={t('products.nameFa')}><Input maxLength={80} value={nameFa} disabled={!can} onChange={(e) => setNameFa(e.target.value)} data-testid="sales-product-name-fa" /></Field>
        <Field label={t('products.nameEn')}><Input dir="ltr" maxLength={80} value={nameEn} disabled={!can} onChange={(e) => setNameEn(e.target.value)} data-testid="sales-product-name-en" /></Field>
        <Field label={t('products.code')} hint={t('products.codeHint')}><Input dir="ltr" maxLength={40} value={code} disabled={!can} onChange={(e) => setCode(e.target.value)} data-testid="sales-product-code" /></Field>
        <label className="flex items-center gap-2 self-end pb-2 text-sm">
          <input type="checkbox" className="size-4" checked={active} disabled={!can} onChange={(e) => setActive(e.target.checked)} />
          {t('products.activeHint')}
        </label>
      </div>

      <section className="flex flex-col gap-3">
        <div>
          <h3 className="text-sm font-semibold">{t('products.columnsTitle')}</h3>
          <p className="max-w-3xl text-sm text-muted-foreground">{t('products.columnsHint')}</p>
          {can ? <p className="max-w-3xl text-sm text-muted-foreground">{t('products.newColumnsHint')}</p> : null}
        </div>
        {rows.length === 0 ? (
          <p className="text-sm text-muted-foreground">{t('products.noColumns')}</p>
        ) : (
          <div className="overflow-x-auto border-b border-border">
            <table className="data-table w-full text-sm" data-testid="sales-product-columns">
              <thead>
                <tr>
                  {can ? <th className={cn(TH, 'w-0')}><span className="sr-only">{t('settings.moveUp')}</span></th> : null}
                  <th className={cn(TH, 'text-start')}>{t('products.column')}</th>
                  <th className={cn(TH, 'text-start')}>{t('products.type')}</th>
                  <th className={cn(TH, 'text-start')}>{t('products.default')}</th>
                  {can ? <th className={cn(TH, 'w-0')}><span className="sr-only">{t('products.removeColumn', { name: '' })}</span></th> : null}
                </tr>
              </thead>
              <tbody className="divide-y divide-border">
                {rows.map((r, i) => {
                  const m = r.kind === 'new' ? matchColumn(r.name, known) : null;
                  const key = r.kind === 'old' ? r.field : m?.key ?? null;
                  const type = key ? typeOf(key) : r.kind === 'new' ? r.type : null;
                  const name = r.kind === 'old' ? label(r.field) : r.name.trim() || t('products.column');
                  return (
                    <tr key={r.uid} data-testid={r.kind === 'old' ? `sales-product-col-${r.field}` : 'sales-product-col-new'}>
                      {can ? (
                        <td className={cn(TD, 'w-0')}>
                          <Button size="icon-sm" variant="ghost" disabled={i === 0} aria-label={t('settings.moveUp')} onClick={() => move(i, -1)}><ArrowUp /></Button>
                          <Button size="icon-sm" variant="ghost" disabled={i === rows.length - 1} aria-label={t('settings.moveDown')} onClick={() => move(i, 1)}><ArrowDown /></Button>
                        </td>
                      ) : null}
                      <td className={cn(TD, 'font-medium')}>{r.kind === 'old' ? label(r.field) : nameCell(r, m)}</td>
                      <td className={TD}>
                        {r.kind === 'new' && !m ? (
                          <Select value={r.type} onChange={(v) => patch(r.uid, { type: v as FieldType, value: null, list: '' })} ariaLabel={t('products.type')} className="w-36" testId="sales-product-col-type">
                            {FIELD_TYPES.map((k) => <option key={k} value={k}>{t(`fieldType.${k}`)}</option>)}
                          </Select>
                        ) : type ? t(`fieldType.${type}`) : <span className="text-muted-foreground">—</span>}
                      </td>
                      <td className={TD}>
                        {r.kind === 'old' ? keyEditor(r.field, r.default, (v) => patch(r.uid, { default: v }))
                          : m ? keyEditor(m.key, r.value, (v) => patch(r.uid, { value: v }))
                          : newEditor(r)}
                      </td>
                      {can ? (
                        <td className={cn(TD, 'w-0 text-end')}>
                          <Button size="icon-sm" variant="ghost" className="text-destructive" aria-label={t('products.removeColumn', { name })}
                            onClick={() => setRows((prev) => prev.filter((x) => x.uid !== r.uid))}><X /></Button>
                        </td>
                      ) : null}
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
        {can ? (
          <div>
            <Button variant="outline" size="sm" onClick={addRow} data-testid="sales-product-add-column">
              <Plus aria-hidden="true" /> {t('products.addColumn')}
            </Button>
          </div>
        ) : null}
      </section>

      {can ? (
        <div className="flex flex-wrap gap-2 border-t border-border pt-4">
          <Button pending={saving || pending} disabled={saving || pending || !dirty || !valid} onClick={() => void save()} data-testid="sales-product-save">
            {product ? t('save') : t('products.create')}
          </Button>
          {product ? (
            <Button variant="outline" className="text-destructive sm:ms-auto" disabled={saving || pending} onClick={() => setConfirmDelete(true)} data-testid="sales-product-delete">
              {t('products.delete')}
            </Button>
          ) : (
            <Button asChild variant="outline"><Link href={`/${f.locale}/sales/products`}>{t('cancel')}</Link></Button>
          )}
        </div>
      ) : null}
      {product && product.used_count > 0 ? <p className="text-xs text-muted-foreground">{t('products.usedHint', { count: product.used_count })}</p> : null}

      {product && confirmDelete ? (
        <ConfirmDialog title={t('products.deleteTitle')} body={t('products.deleteBody')} confirmLabel={t('products.delete')} cancelLabel={t('cancel')} pending={pending}
          onClose={() => setConfirmDelete(false)}
          onConfirm={() => void deleteSalesProduct(product.id).then((out) => {
            if (!out.ok) { toast.error(out.error); setConfirmDelete(false); return; }
            router.push(`/${f.locale}/sales/products`);
          })} />
      ) : null}
    </div>
  );
}
