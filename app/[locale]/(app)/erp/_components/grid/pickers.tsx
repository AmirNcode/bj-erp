'use client';

import { useEffect, useId, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { Popover } from 'radix-ui';
import { Check, ChevronDown } from 'lucide-react';
import { erpPeople } from '@/lib/actions/erp';
import { fieldName, formatNumber, optionDotClass } from '@/lib/erp/format';
import { erpNameKey } from '@/lib/erp/fieldForm';
import { placeOptions } from '@/lib/erp/places';
import type { ErpCurrency, ErpField, ListOption, Person, Places } from '@/lib/erp/types';
import { cn } from '@/lib/utils';

type Locale = 'fa' | 'en';

const inCalendar = (target: EventTarget | null) => target instanceof Element && target.closest('.rmdp-portal') !== null;

/** Toolbar button + popover (Sort / Filter / Fields). An active menu is bold and `aria-pressed`, not colour alone. */
/** A toolbar button (32px, ghost; primary text on a tinted fill while it holds something) that opens a panel. */
export function MenuPopover({ label, count, active = count > 0, icon, className, children }: {
  label: string; count: number; active?: boolean; icon?: React.ReactNode; className?: string; children: React.ReactNode;
}) {
  const locale: Locale = useLocale() === 'fa' ? 'fa' : 'en';
  return (
    <Popover.Root>
      <Popover.Trigger asChild>
        <button
          type="button"
          aria-pressed={active}
          className={cn(
            'inline-flex h-8 shrink-0 items-center gap-1.5 whitespace-nowrap rounded-sm px-2.5 text-13 outline-none transition-colors focus-visible:ring-[3px] focus-visible:ring-ring/50 [&_svg]:size-4 max-md:h-11',
            active ? 'bg-secondary font-medium text-primary' : 'text-foreground/80 hover:bg-band',
          )}
        >
          {icon}
          {label}
          {count > 0 && (
            <span className="rounded-sm bg-background px-1.5 text-11 font-semibold tabular-nums text-primary">
              {formatNumber(count, 0, locale)}
            </span>
          )}
        </button>
      </Popover.Trigger>
      <Popover.Portal>
        <Popover.Content
          align="start"
          sideOffset={4}
          collisionPadding={8}
          // A calendar drawn on the page body is "outside" this popover for Radix; it is not for the user.
          onInteractOutside={(e) => { if (inCalendar(e.target)) e.preventDefault(); }}
          className={cn(
            'z-50 max-h-[min(34rem,var(--radix-popover-content-available-height))] overflow-auto rounded-md border border-border bg-popover p-3 text-popover-foreground outline-none',
            className,
          )}
        >
          {children}
        </Popover.Content>
      </Popover.Portal>
    </Popover.Root>
  );
}

type PickItem = { id: string; label: string; selected: boolean; muted?: boolean; dot?: string };

const triggerClass =
  'flex h-9 w-full items-center justify-between gap-2 rounded-md border border-input bg-transparent px-3 text-start text-base outline-none transition-[color,box-shadow] focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11';

/** One combobox for lists, people and currencies: trigger + listbox, Up / Down / Enter / Escape. */
function Picker({ label, display, items, multiple, onPick, search, onOpenChange, invalid, describedBy }: {
  label: string;
  invalid?: boolean;
  describedBy?: string;
  display: string;
  items: PickItem[];
  multiple: boolean;
  onPick: (id: string) => void;
  search?: { value: string; onChange: (v: string) => void; label: string };
  onOpenChange?: (open: boolean) => void;
}) {
  const t = useTranslations('erp.grid');
  const [open, setOpen] = useState(false);
  const [active, setActive] = useState(0);
  const uid = useId();
  const listId = `${uid}-list`;
  const optId = (i: number) => `${uid}-opt-${i}`;
  const at = Math.max(0, Math.min(active, items.length - 1));

  const changeOpen = (o: boolean) => {
    setOpen(o);
    onOpenChange?.(o);
    if (o) setActive(Math.max(0, items.findIndex((i) => i.selected)));
  };
  const pick = (id: string) => {
    onPick(id);
    if (!multiple) changeOpen(false);
  };
  const onKey = (e: React.KeyboardEvent) => {
    if (e.key === 'Escape') {
      if (open) { e.stopPropagation(); changeOpen(false); }
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      if (!open) { changeOpen(true); return; }
      const n = items.length;
      if (n) setActive((e.key === 'ArrowDown' ? at + 1 : at - 1 + n) % n);
    } else if (e.key === 'Enter' && open && items[at]) {
      e.preventDefault();
      pick(items[at].id);
    }
  };

  return (
    <Popover.Root open={open} onOpenChange={changeOpen}>
      <Popover.Trigger asChild>
        <button
          type="button"
          role="combobox"
          aria-expanded={open}
          aria-haspopup="listbox"
          aria-controls={open ? listId : undefined}
          aria-activedescendant={open && !search && items[at] ? optId(at) : undefined}
          aria-label={display ? `${label}: ${display}` : label}
          aria-invalid={invalid || undefined}
          aria-describedby={describedBy}
          className={triggerClass}
          onKeyDown={onKey}
        >
          <span className={cn('truncate', !display && 'text-muted-foreground')}>{display || label}</span>
          <ChevronDown className="size-4 shrink-0" aria-hidden="true" />
        </button>
      </Popover.Trigger>
      <Popover.Portal>
        <Popover.Content
          align="start"
          sideOffset={4}
          collisionPadding={8}
          onOpenAutoFocus={(e) => { if (!search) e.preventDefault(); }}
          onInteractOutside={(e) => { if (inCalendar(e.target)) e.preventDefault(); }}
          className="z-[60] w-(--radix-popover-trigger-width) min-w-56 rounded-md border border-border bg-popover p-1 text-popover-foreground outline-none"
        >
          {search && (
            <input
              role="combobox"
              aria-expanded
              aria-haspopup="listbox"
              aria-controls={listId}
              aria-activedescendant={items[at] ? optId(at) : undefined}
              aria-label={search.label}
              value={search.value}
              onChange={(e) => search.onChange(e.target.value)}
              onKeyDown={onKey}
              className="mb-1 h-9 w-full rounded-md border border-input bg-transparent px-3 text-base outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 md:text-sm max-md:h-11"
            />
          )}
          <div id={listId} role="listbox" aria-label={label} aria-multiselectable={multiple} className="max-h-60 overflow-auto">
            {items.length === 0 && <p className="px-3 py-2 text-sm text-muted-foreground">{t('noMatches')}</p>}
            {items.map((it, i) => (
              <div
                key={it.id}
                id={optId(i)}
                role="option"
                aria-selected={it.selected}
                onMouseDown={(e) => e.preventDefault()}
                onMouseEnter={() => setActive(i)}
                onClick={() => pick(it.id)}
                className={cn(
                  'flex min-h-9 cursor-pointer items-center gap-2 rounded-sm px-2 text-sm max-md:min-h-11',
                  i === at && 'bg-accent text-accent-foreground',
                  it.selected && 'font-semibold',
                  it.muted && 'text-muted-foreground',
                )}
              >
                <Check className={cn('size-4 shrink-0', !it.selected && 'invisible')} aria-hidden="true" />
                {it.dot && <span className={cn('size-2 shrink-0 rounded-full', it.dot)} aria-hidden="true" />}
                <span className="truncate">{it.label}</span>
              </div>
            ))}
          </div>
        </Popover.Content>
      </Popover.Portal>
    </Popover.Root>
  );
}

const joiner = (locale: Locale) => (locale === 'fa' ? '، ' : ', ');
const toggle = (value: string[], id: string, multiple: boolean): string[] =>
  value.includes(id) ? value.filter((v) => v !== id) : multiple ? [...value, id] : [id];

/** Active options, plus the current value's retired ones shown greyed. */
export function OptionPicker({ options, value, onChange, multiple, label, locale, invalid, describedBy, searchable, dots = true, retiredKey = 'retiredOption' }: {
  options: ListOption[]; value: string[]; onChange: (v: string[]) => void; multiple: boolean; label: string; locale: Locale;
  invalid?: boolean; describedBy?: string;
  /** A search box that matches both names; the query is cleared on close. */
  searchable?: boolean;
  /** `false` leaves out the colour dot (Province / City options carry no colour). */
  dots?: boolean;
  retiredKey?: 'retiredOption' | 'hiddenOption';
}) {
  const t = useTranslations('erp.grid');
  const tc = useTranslations('erp.common');
  const [query, setQuery] = useState('');
  const name = (o: ListOption) => fieldName(o, locale);
  const q = searchable ? erpNameKey(query) : '';
  const matches = (o: ListOption) => !q || erpNameKey(o.name_fa ?? '').includes(q) || erpNameKey(o.name_en ?? '').includes(q);
  const items: PickItem[] = options
    .filter((o) => o.active || value.includes(o.id))
    .filter(matches)
    .map((o) => ({
      id: o.id,
      label: o.active ? name(o) : t(retiredKey, { name: name(o) }),
      selected: value.includes(o.id),
      muted: !o.active,
      dot: dots ? optionDotClass(o.color) : undefined,
    }));
  const display = options.filter((o) => value.includes(o.id)).map(name).join(joiner(locale));
  return (
    <Picker label={label} display={display} items={items} multiple={multiple} invalid={invalid} describedBy={describedBy}
      onPick={(id) => onChange(toggle(value, id, multiple))}
      search={searchable ? { value: query, onChange: setQuery, label: tc('search') } : undefined}
      onOpenChange={searchable ? (o) => { if (!o) setQuery(''); } : undefined} />
  );
}

/** Province / City picker (FR-104): searchable, no colour dot; a hidden current city stays, shown "(hidden)". */
export function PlacePicker({ field, places, province, value, onChange, label, locale, invalid, describedBy }: {
  field: ErpField; places: Places | null; province: string | null; value: string | null;
  onChange: (v: string | null) => void; label: string; locale: Locale; invalid?: boolean; describedBy?: string;
}) {
  const te = useTranslations('erp.errors');
  if (field.type === 'city' && !province) {
    return (
      <button type="button" aria-disabled="true"
        aria-label={label} aria-describedby={describedBy}
        onClick={(e) => e.preventDefault()}
        className={cn(triggerClass, 'cursor-not-allowed text-muted-foreground')}>
        <span className="truncate">{te('city_needs_province')}</span>
        <ChevronDown className="size-4 shrink-0" aria-hidden="true" />
      </button>
    );
  }
  return (
    <OptionPicker searchable dots={false} retiredKey="hiddenOption" multiple={false} label={label} locale={locale}
      options={placeOptions(field, places, field.type === 'city' ? province : undefined)}
      value={value ? [value] : []} onChange={(v) => onChange(v[0] ?? null)}
      invalid={invalid} describedBy={describedBy} />
  );
}

/** Searches `erpPeople` (debounced 250 ms, 20 results); `onPeople` should be a stable callback. */
export function PersonPicker({ value, onChange, multiple, label, people, onPeople, invalid, describedBy, table }: {
  invalid?: boolean; describedBy?: string;
  /** Offer only people who can open this table. */
  table?: string;
  value: string[]; onChange: (v: string[]) => void; multiple: boolean; label: string;
  people: Record<string, Person>; onPeople?: (p: Record<string, Person>) => void;
}) {
  const t = useTranslations('erp.grid');
  const locale: Locale = useLocale() === 'fa' ? 'fa' : 'en';
  const [query, setQuery] = useState('');
  const [results, setResults] = useState<Person[]>([]);
  const [open, setOpen] = useState(false);
  const onPeopleRef = useRef(onPeople);
  useEffect(() => { onPeopleRef.current = onPeople; });

  useEffect(() => {
    if (!open) return;
    let live = true;
    const h = setTimeout(async () => {
      const r = await erpPeople(query, table);
      if (!live || !r.ok) return;
      setResults(r.data.slice(0, 20));
      onPeopleRef.current?.(Object.fromEntries(r.data.map((p) => [p.id, p])));
    }, query ? 250 : 0);
    return () => { live = false; clearTimeout(h); };
  }, [open, query, table]);

  const label_ = (p: Person) => (p.active ? p.full_name : t('inactivePerson', { name: p.full_name }));
  const chosen = value.map((id) => people[id]).filter((p): p is Person => !!p);
  const extra = chosen.filter((p) => !results.some((r) => r.id === p.id));
  const items: PickItem[] = [...extra, ...results].map((p) => ({
    id: p.id, label: label_(p), selected: value.includes(p.id), muted: !p.active,
  }));
  return (
    <Picker
      label={label}
      display={chosen.map((p) => p.full_name).join(joiner(locale))}
      items={items}
      multiple={multiple}
      invalid={invalid}
      describedBy={describedBy}
      onPick={(id) => onChange(toggle(value, id, multiple))}
      search={{ value: query, onChange: setQuery, label: t('searchPeople') }}
      onOpenChange={setOpen}
    />
  );
}

/** Active entries, plus a current retired one greyed. */
export function CurrencyPicker({ currencies, value, onChange, multiple, label, locale }: {
  currencies: ErpCurrency[]; value: string[]; onChange: (v: string[]) => void; multiple: boolean; label: string; locale: Locale;
}) {
  const t = useTranslations('erp.grid');
  const name = (c: ErpCurrency) => fieldName(c, locale);
  const items: PickItem[] = currencies
    .filter((c) => c.active || value.includes(c.id))
    .map((c) => ({
      id: c.id,
      label: c.active ? name(c) : t('retiredOption', { name: name(c) }),
      selected: value.includes(c.id),
      muted: !c.active,
    }));
  const display = currencies.filter((c) => value.includes(c.id)).map(name).join(joiner(locale));
  return (
    <Picker label={label} display={display} items={items} multiple={multiple}
      onPick={(id) => onChange(toggle(value, id, multiple))} />
  );
}
