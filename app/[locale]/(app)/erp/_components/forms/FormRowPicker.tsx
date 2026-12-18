'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import Link from 'next/link';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { formRows } from '@/lib/actions/erp';
import { displayCell, formatNumber } from '@/lib/erp/format';
import { formatPersianConsentTimestamp } from '@/lib/i18n/format';
import type { ErpForm, FormRowOption } from '@/lib/erp/types';
import { useErpBoot } from '../ErpBootContext';
import { Tag } from '../ui/Tag';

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

  const tu = useTranslations('erp.formsUi');
  const label = (r: FormRowOption) => {
    const text = primary && r.p != null ? displayCell(primary, r.p, { locale, people: {}, currencies: boot.currencies, places: boot.places }) : '';
    return text || t('row.untitled');
  };

  return (
    <div className="grid gap-3">
      <h2 className="sr-only">{t('forms.pickRow')}</h2>
      <input
        type="search"
        value={q}
        onChange={(e) => setQ(e.target.value)}
        aria-label={t('forms.search')}
        placeholder={t('forms.search')}
        className="h-9 w-full rounded-md border border-input bg-background px-3 text-sm outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-11"
      />
      {failed && <p role="alert" className="text-sm text-destructive">{t('errors.unknown')}</p>}
      {rows && rows.length === 0 && !failed && <p className="text-sm text-muted-foreground">{t('forms.noRows')}</p>}
      {rows && rows.length > 0 && (
        <ul className="grid gap-1.5">
          {rows.map((r) => (
            <li key={r.id}>
              <Link
                href={`/${rawLocale}/erp/f/${form.id}?row=${r.id}`}
                scroll={false}
                className="relative flex min-h-14 items-center gap-3 rounded-md border border-border bg-background px-3 py-2 outline-none hover:border-primary hover:bg-band focus-visible:ring-[3px] focus-visible:ring-ring/50"
              >
                <span className="grid min-w-0 flex-1 gap-0.5">
                  <span className="text-xs tabular-nums text-muted-foreground">
                    {r.auto_no != null ? `${formatNumber(r.auto_no, 0, locale)} · ` : ''}{formatPersianConsentTimestamp(r.updated_at, locale)}
                  </span>
                  <span className="truncate text-sm font-medium">{label(r)}</span>
                </span>
                {r.assigned && <Tag tone="open">{tu('tagAssigned')}</Tag>}
                {r.created && !r.assigned && <Tag>{tu('tagAdded')}</Tag>}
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
      <p className="text-xs text-muted-foreground">{tu('pickNote')}</p>
    </div>
  );
}
