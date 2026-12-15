'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { formRows } from '@/lib/actions/erp';
import { displayCell } from '@/lib/erp/format';
import { formatPersianConsentTimestamp } from '@/lib/i18n/format';
import type { ErpForm, FormRowOption } from '@/lib/erp/types';
import { useErpBoot } from '../ErpBootContext';

/** Update forms without `?row=`: the rows the caller may update, newest first. */
export function FormRowPicker({ form }: { form: ErpForm }) {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'en' ? 'en' : 'fa';
  const boot = useErpBoot();
  const [q, setQ] = useState('');
  const [rows, setRows] = useState<FormRowOption[] | null>(null);
  const [total, setTotal] = useState(0);
  const [failed, setFailed] = useState(false);
  const [paging, setPaging] = useState(false);
  const seq = useRef(0);
  const primary = form.fields.find((f) => f.id === form.table.primary_field_id);

  useEffect(() => {
    const mine = ++seq.current;
    const timer = setTimeout(() => {
      void formRows(form.id, q, 0).then((r) => {
        if (mine !== seq.current) return;
        if (r.ok) { setRows(r.data.rows); setTotal(r.data.total); setFailed(false); } else setFailed(true);
      });
    }, q ? 250 : 0);
    return () => clearTimeout(timer);
  }, [form.id, q]);

  const loadMore = useCallback(async () => {
    setPaging(true);
    const r = await formRows(form.id, q, rows?.length ?? 0);
    setPaging(false);
    if (r.ok) { setRows((cur) => [...(cur ?? []), ...r.data.rows]); setTotal(r.data.total); } else setFailed(true);
  }, [form.id, q, rows]);

  const label = (r: FormRowOption) => {
    const text = primary && r.p != null ? displayCell(primary, r.p, { locale, people: {}, currencies: boot.currencies, places: boot.places }) : '';
    return text || (r.auto_no != null ? `#${r.auto_no}` : t('row.untitled'));
  };

  return (
    <div className="grid max-w-prose gap-3">
      <h2 className="text-base font-semibold">{t('forms.pickRow')}</h2>
      <input
        type="search"
        value={q}
        onChange={(e) => setQ(e.target.value)}
        aria-label={t('forms.search')}
        placeholder={t('forms.search')}
        className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm max-md:h-11"
      />
      {failed && <p role="alert" className="text-sm text-destructive">{t('errors.unknown')}</p>}
      {rows && rows.length === 0 && !failed && <p className="text-sm text-muted-foreground">{t('forms.noRows')}</p>}
      {rows && rows.length > 0 && (
        <ul className="divide-y divide-border border-y border-border">
          {rows.map((r) => (
            <li key={r.id}>
              <Link
                href={`/${rawLocale}/erp/f/${form.id}?row=${r.id}`}
                scroll={false}
                className="relative grid min-h-11 gap-0.5 px-1 py-2 outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50"
              >
                <span className="text-sm font-medium">{label(r)}</span>
                <span className="text-xs text-muted-foreground">{formatPersianConsentTimestamp(r.updated_at, locale)}</span>
                <LinkPending />
              </Link>
            </li>
          ))}
        </ul>
      )}
      {rows && rows.length < total && (
        <Button type="button" variant="outline" pending={paging} onClick={loadMore} className="justify-self-start max-md:h-11">
          {t('row.loadMore')}
        </Button>
      )}
    </div>
  );
}
