'use client';

import { useEffect, useMemo, useState } from 'react';
import { useTranslations } from 'next-intl';
import { ChevronLeft, ChevronRight } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { erpRows } from '@/lib/actions/erp';
import { displayCell, erpLabel } from '@/lib/erp/format';
import { nativeSelectClass } from '@/lib/native-select';
import { activeFilter, type PrefsChange } from '@/lib/erp/prefs';
import { canDateBy, dayHeading, jalaliMonth, monthTitle, otherMonthDay, todayIso } from '@/lib/erp/views';
import type { ErpCurrency, ErpField, ErpRow, FilterCond, GridPrefs, LinkedTable, Person, RowQuery } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { PhoneList } from '../grid/PhoneList';
import { Tag, optionTone, tagClass } from '../ui/Tag';
import { useErpBoot } from '../ErpBootContext';

const MAX = 100;
const PER_DAY = 3;

type Props = {
  tableId: string;
  fields: ErpField[];
  primaryId: string;
  prefs: GridPrefs;
  search: string;
  locale: 'fa' | 'en';
  currencies: ErpCurrency[];
  linked?: Record<string, LinkedTable>;
  onChange: (c: PrefsChange) => void;
  onOpenRow?: (id: string) => void;
  /** Reload after an edit elsewhere on the page. */
  epoch: number;
};

/**
 * Month calendar (docs/ERP-UI.md §5.4): Jalali months, weeks from Saturday, rows placed by one date
 * field and coloured by the first list field. Phone: the month as a list grouped by date.
 */
export function CalendarView({ tableId, fields, primaryId, prefs, search, locale, currencies, linked, onChange, onOpenRow, epoch }: Props) {
  const t = useTranslations('erp.views');
  const grid = useTranslations('erp.grid');
  const { places } = useErpBoot();
  const dateFields = fields.filter(canDateBy);
  const dateField = dateFields.find((f) => f.id === prefs.date) ?? dateFields[0];
  const colour = fields.find((f) => f.type === 'single_select');
  const primary = fields.find((f) => f.id === primaryId);
  const [shift, setShift] = useState(0);
  const today = todayIso();
  const month = useMemo(() => jalaliMonth(today, shift), [today, shift]);
  const [result, setResult] = useState<{ key: string; rows: ErpRow[]; noDate: number; people: Record<string, Person> } | null>(null);
  const [failedKey, setFailedKey] = useState<string | null>(null);

  const filter = activeFilter(prefs);
  const key = JSON.stringify([tableId, dateField?.id, filter, search, month.first, prefs.sort, epoch]);
  const error = failedKey === key;
  const data = result?.key === key && !error ? result : null;

  useEffect(() => {
    if (!dateField) return;
    let live = true;
    const range: FilterCond[] = [
      { field: dateField.id, op: 'on_or_after', value: month.first },
      { field: dateField.id, op: 'on_or_before', value: month.last },
    ];
    const q: RowQuery = {
      sort: [{ field: dateField.id, dir: 'asc' as const }, ...prefs.sort.filter((s) => s.field !== dateField.id)].slice(0, 3),
      filter, calendar: { mode: 'and', conds: range },
      search, offset: 0, limit: MAX,
    };
    const empty: RowQuery = { sort: [], filter, search, offset: 0, limit: 1,
      calendar: { mode: 'and', conds: [{ field: dateField.id, op: 'empty' }] } };
    const load = async () => {
      const [first, undated] = await Promise.all([erpRows(tableId, q), erpRows(tableId, empty)]);
      if (!live) return;
      if (!first.ok || !undated.ok) return setFailedKey(key);
      const rows = new Map(first.data.rows.map((row) => [row.id, row]));
      const people = { ...first.data.people };
      for (let offset = MAX; offset < first.data.total; offset += MAX) {
        const page = await erpRows(tableId, { ...q, offset });
        if (!live) return;
        if (!page.ok) return setFailedKey(key);
        for (const row of page.data.rows) rows.set(row.id, row);
        Object.assign(people, page.data.people);
        if (page.data.rows.length < MAX) break;
      }
      setFailedKey(null);
      setResult({ key, rows: [...rows.values()], noDate: undated.data.total, people });
    };
    void load().catch(() => { if (live) setFailedKey(key); });
    return () => { live = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key]);

  const byDay = (() => {
    const m = new Map<string, ErpRow[]>();
    for (const row of data?.rows ?? []) {
      const d = dateField ? row.cells[dateField.id] : undefined;
      if (typeof d !== 'string' || d < month.first || d > month.last) continue;
      const list = m.get(d) ?? [];
      list.push(row);
      m.set(d, list);
    }
    return m;
  })();

  if (!dateField) return <p className="p-5 text-sm text-muted-foreground">{t('noDateFields')}</p>;

  const nf = new Intl.NumberFormat(locale === 'fa' ? 'fa-IR' : 'en-US', { useGrouping: false });
  const label = (row: ErpRow) => {
    const name = primary ? displayCell(primary, row.cells[primary.id], { locale, people: data?.people ?? {}, currencies, places, cells: row.cells }) : '';
    return row.auto_no != null && primary?.type !== 'auto_number' ? `${nf.format(row.auto_no)} · ${name}` : name;
  };
  const tone = (row: ErpRow) => {
    const v = colour ? row.cells[colour.id] : undefined;
    return optionTone(colour?.config.options?.find((o) => o.id === v)?.color);
  };
  const days = [t('sat'), t('sun'), t('mon'), t('tue'), t('wed'), t('thu'), t('fri')];
  const Prev = locale === 'fa' ? ChevronRight : ChevronLeft;
  const Next = locale === 'fa' ? ChevronLeft : ChevronRight;
  const loading = data?.key !== key && !error;

  const header = (
    <div className="flex min-h-11 shrink-0 flex-wrap items-center gap-2 border-b border-border bg-background px-3 py-1.5">
      <Button type="button" variant="outline" size="sm" className="max-md:h-11" onClick={() => setShift(0)} disabled={shift === 0}>{t('today')}</Button>
      <Button type="button" variant="ghost" size="icon-sm" className="max-md:size-11" aria-label={t('prevMonth')} onClick={() => setShift((s) => s - 1)}>
        <Prev aria-hidden="true" />
      </Button>
      <Button type="button" variant="ghost" size="icon-sm" className="max-md:size-11" aria-label={t('nextMonth')} onClick={() => setShift((s) => s + 1)}>
        <Next aria-hidden="true" />
      </Button>
      <h2 className="text-base font-semibold" aria-live="polite">{monthTitle(month.first, locale)}</h2>
      <label className="ms-auto flex items-center gap-2 text-13 text-muted-foreground">
        {t('dateBy')}
        <select
          value={dateField.id}
          onChange={(e) => onChange({ kind: 'date_set', date: e.target.value })}
          className={cn(nativeSelectClass, 'h-8 w-auto max-md:h-11')}
        >
          {dateFields.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
        </select>
      </label>
    </div>
  );

  const notes = (
    <p className="px-3 py-2 text-xs text-muted-foreground">
      {colour && <>{t('colourNote', { field: erpLabel(colour, locale) })} </>}
      {data?.noDate ? t('noDate', { field: erpLabel(dateField, locale), n: nf.format(data.noDate) }) : null}
    </p>
  );

  return (
    <div className="flex min-h-0 flex-1 flex-col" aria-busy={loading}>
      {header}
      {error && <p role="alert" className="px-3 py-2 text-sm text-destructive">{grid('loadError')}</p>}

      {/* Desktop month grid */}
      <div className="hidden min-h-0 flex-1 flex-col overflow-auto bg-background md:flex">
        <table className="w-full table-fixed border-collapse text-13">
          <thead>
            <tr>
              {days.map((d) => <th key={d} scope="col" className="h-8 border-b border-border bg-band px-2 text-start text-xs font-medium text-muted-foreground">{d}</th>)}
            </tr>
          </thead>
          <tbody>
            {month.weeks.map((w) => (
              <tr key={w[0].iso}>
                {w.map((d) => {
                  const list = byDay.get(d.iso) ?? [];
                  const isToday = d.iso === today;
                  return (
                    <td key={d.iso} className={cn('h-28 border-b border-e border-border p-1.5 align-top', !d.inMonth && 'bg-[#FAFBFC]')}>
                      <div className={cn('mb-1 text-xs tabular-nums', d.inMonth ? 'text-foreground' : 'text-muted-foreground')}>
                        {isToday ? <span className="inline-flex size-5 items-center justify-center rounded-full bg-primary font-semibold text-primary-foreground">{nf.format(d.day)}</span>
                          : d.inMonth ? nf.format(d.day) : otherMonthDay(d.iso, locale)}
                      </div>
                      <ul className="flex flex-col gap-0.5">
                        {list.slice(0, PER_DAY).map((row) => (
                          <li key={row.id}>
                            <button type="button" onClick={() => onOpenRow?.(row.id)} title={label(row)}
                              className={cn(tagClass(tone(row)), 'w-full justify-start truncate text-start outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50')}>
                              <span className="truncate">{label(row)}</span>
                            </button>
                          </li>
                        ))}
                        {list.length > PER_DAY && (
                          <li>
                            <details>
                              <summary className="cursor-pointer px-1 text-xs text-muted-foreground">{t('more', { n: nf.format(list.length - PER_DAY) })}</summary>
                              {list.slice(PER_DAY).map((row) => (
                                <button key={row.id} type="button" onClick={() => onOpenRow?.(row.id)} title={label(row)}
                                  className={cn(tagClass(tone(row)), 'mt-0.5 w-full justify-start truncate text-start')}>
                                  <span className="truncate">{label(row)}</span>
                                </button>
                              ))}
                            </details>
                          </li>
                        )}
                      </ul>
                    </td>
                  );
                })}
              </tr>
            ))}
          </tbody>
        </table>
        {notes}
      </div>

      {/* Phone: the month as a list by date */}
      <div className="md:hidden">
        {byDay.size === 0 && data && <p className="py-6 text-center text-sm text-muted-foreground">{t('noRecordsMonth')}</p>}
        {[...byDay.entries()].map(([iso, list]) => (
          <section key={iso} className="mt-3">
            <h3 className="flex items-center gap-2 px-1 pb-1 text-sm font-semibold">
              {dayHeading(iso, locale)}{iso === today && <> · <Tag tone="open">{t('todayTag')}</Tag></>}
              <span className="text-xs font-normal text-muted-foreground tabular-nums">{nf.format(list.length)}</span>
            </h3>
            <PhoneList rows={list} fields={fields} primaryId={primaryId} locale={locale} people={data?.people ?? {}}
              currencies={currencies} linked={linked} onOpenRow={onOpenRow} />
          </section>
        ))}
        {notes}
      </div>
    </div>
  );
}
