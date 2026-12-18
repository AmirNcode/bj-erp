'use client';

import { useId, useRef, useState } from 'react';
import { useTranslations } from 'next-intl';
import { Search } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { formatNumber } from '@/lib/erp/format';
import { activeFilter, type PrefsChange } from '@/lib/erp/prefs';
import type { ErpCurrency, ErpField, GridPrefs, Person } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';
import { FilterMenu, FilterPanel } from './FilterMenu';
import { ManageFields, hiddenCount } from './FieldsMenu';
import { SortMenu, SortPanel } from './SortMenu';
import type { GridExtensions } from './types';

const inputClass =
  'h-8 w-full rounded-sm border border-input bg-transparent ps-8 pe-2 py-1 text-base outline-none transition-[color,box-shadow] focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-13 max-md:h-11';

/** Debounced (300 ms) search box. Remount it (new `key`) to reset its text. */
function SearchBox({ initial, onSearch, visibleLabel }: { initial: string; onSearch: (s: string) => void; visibleLabel?: boolean }) {
  const t = useTranslations('erp.grid');
  const id = useId();
  const [text, setText] = useState(initial);
  const timer = useRef<ReturnType<typeof setTimeout> | null>(null);
  return (
    <div className={visibleLabel ? 'flex min-w-0 flex-col gap-1.5' : 'flex w-[200px] min-w-32 shrink flex-col'}>
      {visibleLabel && <label htmlFor={id} className="text-sm font-medium">{t('searchLabel')}</label>}
      <div className="relative">
        <Search className="pointer-events-none absolute start-2.5 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
        <input
          id={id}
          type="search"
          aria-label={visibleLabel ? undefined : t('searchLabel')}
          placeholder={visibleLabel ? t('searchExample') : t('searchView')}
          value={text}
          className={inputClass}
          onChange={(e) => {
            const v = e.target.value;
            setText(v);
            if (timer.current) clearTimeout(timer.current);
            timer.current = setTimeout(() => onSearch(v.trim()), 300);
          }}
        />
      </div>
    </div>
  );
}

type Props = {
  fields: ErpField[]; // active fields
  primaryId: string;
  prefs: GridPrefs;
  onChange: (c: PrefsChange) => void;
  /** Manage fields saves into the open view (its owner) rather than the person's own copy. */
  inView?: boolean;
  search: string;
  searchEpoch: number;
  onSearch: (s: string) => void;
  total: number;
  locale: 'fa' | 'en';
  currencies: ErpCurrency[];
  people: Record<string, Person>;
  addPeople: (p: Record<string, Person>) => void;
  ext: GridExtensions;
  /** Desktop: before the tools (views toggle, view name). */
  start?: React.ReactNode;
  /** Desktop: after the search (New record or View only, table menu). */
  end?: React.ReactNode;
};

export function GridToolbar(p: Props) {
  const t = useTranslations('erp.grid');
  const [sheet, setSheet] = useState(false);
  const { fields, prefs, onChange, locale } = p;
  const filterProps = { fields, prefs, locale, currencies: p.currencies, people: p.people, addPeople: p.addPeople, onChange };
  // Manage fields: column order + show / hide, saved like every view choice.
  const fieldsProps = { fields, primaryId: p.primaryId, prefs, locale, onChange, inView: Boolean(p.inView) };
  const sortCount = prefs.sort.length;
  const filterCount = activeFilter(prefs).conds.length;
  const sheetCount = sortCount + filterCount + hiddenCount(fields, prefs, p.primaryId);

  return (
    <>
      <div role="toolbar" aria-label={t('toolbar')} className="hidden h-12 shrink-0 items-center gap-1 overflow-x-auto border-b border-border bg-background px-3 [scrollbar-width:thin] md:flex">
        {p.start}
        <FilterMenu {...filterProps} />
        <SortMenu fields={fields} prefs={prefs} locale={locale} onChange={onChange} />
        <ManageFields {...fieldsProps} />
        {p.ext.toolbarEnd}
        <span className="ms-auto" />
        <SearchBox key={p.searchEpoch} initial={p.search} onSearch={p.onSearch} />
        {p.end}
      </div>

      <div className="flex flex-col gap-2 md:hidden">
        {p.ext.phoneTop}
        <Button
          type="button"
          variant="outline"
          aria-pressed={sheetCount > 0}
          className={sheetCount > 0 ? 'h-11 w-full font-semibold' : 'h-11 w-full'}
          onClick={() => setSheet(true)}
        >
          {sheetCount > 0 ? t('withCount', { label: t('filterAndSort'), n: formatNumber(sheetCount, 0, locale) }) : t('filterAndSort')}
        </Button>
        <Dialog open={sheet} onOpenChange={setSheet}>
          <ModalContent
            aria-describedby={undefined}
            className="inset-x-0 start-0 top-auto bottom-0 max-h-dvh w-full max-w-none translate-x-0 translate-y-0 overflow-y-auto rounded-b-none sm:max-w-none rtl:translate-x-0"
          >
            <DialogHeader>
              <DialogTitle>{t('filterAndSort')}</DialogTitle>
            </DialogHeader>
            <SearchBox key={p.searchEpoch} initial={p.search} onSearch={p.onSearch} visibleLabel />
            <section className="flex flex-col gap-2">
              <h2 className="text-sm font-semibold">{t('sort')}</h2>
              <SortPanel fields={fields} prefs={prefs} locale={locale} onChange={onChange} />
            </section>
            <section className="flex flex-col gap-2">
              <h2 className="text-sm font-semibold">{t('filter')}</h2>
              <FilterPanel {...filterProps} />
            </section>
            <section className="flex flex-col gap-2">
              <h2 className="text-sm font-semibold">{t('manage')}</h2>
              <ManageFields {...fieldsProps} className="w-full justify-center border border-border" />
            </section>
          </ModalContent>
        </Dialog>
      </div>
    </>
  );
}
