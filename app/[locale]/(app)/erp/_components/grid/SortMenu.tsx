'use client';

import { useTranslations } from 'next-intl';
import { ArrowUpDown, Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { nativeSelectClass } from '@/lib/native-select';
import { erpLabel } from '@/lib/erp/format';
import { MAX_SORTS, type PrefsChange } from '@/lib/erp/prefs';
import { sortable } from '@/lib/erp/query';
import type { ErpField, GridPrefs } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { MenuPopover } from './pickers';

type PanelProps = {
  fields: ErpField[]; // active fields
  prefs: GridPrefs;
  locale: 'fa' | 'en';
  onChange: (c: PrefsChange) => void;
};

/** Up to three sort keys. Used inside the Sort popover and the phone sheet. */
export function SortPanel({ fields, prefs, locale, onChange }: PanelProps) {
  const t = useTranslations('erp.grid');
  const usable = fields.filter((f) => f.active && sortable(f.type));
  const next = usable.find((f) => !prefs.sort.some((s) => s.field === f.id));
  const full = prefs.sort.length >= MAX_SORTS;
  return (
    <div className="flex flex-col gap-2">
      {prefs.sort.map((s, i) => (
        <div key={i} className="flex items-center gap-2">
          <select
            aria-label={t('sortField')}
            value={s.field}
            onChange={(e) => onChange({ kind: 'sort_set', index: i, key: { ...s, field: e.target.value } })}
            className={cn(nativeSelectClass, 'min-w-0 flex-1 max-md:h-11')}
          >
            {usable.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
          </select>
          <select
            aria-label={t('sortDir')}
            value={s.dir}
            onChange={(e) => onChange({ kind: 'sort_set', index: i, key: { ...s, dir: e.target.value === 'desc' ? 'desc' : 'asc' } })}
            className={cn(nativeSelectClass, 'w-36 shrink-0 max-md:h-11')}
          >
            <option value="asc">{t('sortAsc')}</option>
            <option value="desc">{t('sortDesc')}</option>
          </select>
          <Button type="button" variant="ghost" size="icon" className="max-md:size-11" aria-label={t('remove')}
            onClick={() => onChange({ kind: 'sort_remove', index: i })}>
            <X aria-hidden="true" />
          </Button>
        </div>
      ))}
      <div className="flex items-center gap-3">
        {!full && next && (
          <Button type="button" variant="outline" className="max-md:h-11"
            onClick={() => onChange({ kind: 'sort_add', key: { field: next.id, dir: 'asc' } })}>
            <Plus aria-hidden="true" />
            {t('sortAdd')}
          </Button>
        )}
        {full && <p className="text-sm text-muted-foreground">{t('sortMax')}</p>}
      </div>
    </div>
  );
}

export function SortMenu(props: PanelProps) {
  const t = useTranslations('erp.grid');
  return (
    <MenuPopover icon={<ArrowUpDown aria-hidden="true" />} label={t('sort')} count={props.prefs.sort.length} className="w-[min(92vw,30rem)]">
      <SortPanel {...props} />
    </MenuPopover>
  );
}
