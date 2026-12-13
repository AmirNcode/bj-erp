'use client';

import { useLocale, useTranslations } from 'next-intl';
import { cn } from '@/lib/utils';
import { RequestTypeSelect } from './RequestTypeSelect';

const tabs = [
  { value: 'daily', key: 'daily' },
  { value: 'hourly', key: 'hourly' },
  { value: 'daily-errand', key: 'dailyErrand' },
  { value: 'errand', key: 'errand' },
] as const;
export type FormKey = typeof tabs[number]['value'];

export function RequestFormHeading({ name }: { name: typeof tabs[number]['key'] }) {
  const t = useTranslations('request.tabs');
  return <h2 className="mb-4 text-base font-semibold" data-testid="request-form-heading">{t(name)}</h2>;
}

type Props = { active: FormKey; onSelect: (key: FormKey) => void };

export function RequestTypeTabs({ active, onSelect }: Props) {
  const t = useTranslations('request.tabs');
  const rtl = useLocale() === 'fa';
  return (
    <>
      <div className="mb-4 sm:hidden">
        <RequestTypeSelect
          label={t('label')}
          value={active}
          options={tabs.map(({ key, value }) => ({ value, label: t(key) }))}
          onChange={onSelect}
        />
      </div>
      <div
        role="tablist"
        aria-label={t('label')}
        data-testid="request-type-tabs"
        className="relative z-10 -mb-px hidden items-stretch gap-1 sm:flex"
      >
        {tabs.map(({ key, value }, index) => {
          const isActive = value === active;
          return (
            <button
              key={key}
              type="button"
              role="tab"
              id={`request-tab-${value}`}
              aria-controls="request-panel"
              aria-selected={isActive}
              tabIndex={isActive ? 0 : -1}
              onClick={() => onSelect(value)}
              onKeyDown={(event) => {
                if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
                // Leave browser shortcuts such as Alt+Left (Back) to the browser.
                if (event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
                event.preventDefault();
                const step = (event.key === 'ArrowLeft') === rtl ? 1 : -1;
                const next = tabs[(index + step + tabs.length) % tabs.length];
                document.getElementById(`request-tab-${next.value}`)?.focus();
                onSelect(next.value);
              }}
              data-testid={`request-tab-${key}`}
              className={cn(
                'min-w-0 flex-1 rounded-t-lg border px-3 py-2.5 text-center text-sm font-medium transition-colors',
                isActive
                  ? 'border-border border-b-card bg-card text-foreground'
                  : 'border-transparent border-b-border bg-secondary/50 text-muted-foreground hover:bg-secondary hover:text-foreground'
              )}
            >
              {t(key)}
            </button>
          );
        })}
      </div>
    </>
  );
}
