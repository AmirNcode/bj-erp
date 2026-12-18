'use client';

import { ChevronDown } from 'lucide-react';
import { useUiPrefs } from '../ErpBootContext';
import { Count } from './Tag';

/**
 * Page section (ERP-UI §3). Desktop: 60px title row, count tag, optional meta, action at the end,
 * 1px line under it. Phone: a bordered box with a band title row that opens and closes; the action
 * shows only while open; the open state is remembered per person under `prefKey`.
 */
export function Section({ prefKey, title, count, meta, action, defaultOpen = false, children, flush = false, headingLevel = 2 }: {
  prefKey: string;
  title: string;
  count?: number | string;
  meta?: React.ReactNode;
  action?: React.ReactNode;
  defaultOpen?: boolean;
  children: React.ReactNode;
  /** Phone body without inner padding (lists). */
  flush?: boolean;
  headingLevel?: 2 | 3;
}) {
  const { prefs, set } = useUiPrefs();
  const open = prefs.sections?.[prefKey] ?? defaultOpen;
  const id = `sec-${prefKey.replace(/[^a-z0-9_-]/gi, '')}`;
  const H = headingLevel === 2 ? 'h2' : 'h3';
  return (
    <section aria-labelledby={id} className="max-md:overflow-hidden max-md:rounded-md max-md:border max-md:border-border">
      <div className={`flex min-h-15 items-center justify-between gap-3 border-b border-border max-md:rounded-t-md max-md:bg-band max-md:ps-1 max-md:pe-3 ${
        open ? '' : 'max-md:border-b-0'}`}>
        <H id={id} className="flex min-w-0 flex-1 items-center gap-2 text-lg font-semibold max-md:text-base">
          <button type="button" aria-expanded={open} onClick={() => set({ sections: { [prefKey]: !open } })}
            className="flex min-h-11 min-w-0 flex-1 items-center gap-2 rounded-md px-2 text-start outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 md:hidden">
            <ChevronDown aria-hidden="true" className={`size-4 shrink-0 text-muted-foreground transition-transform motion-reduce:transition-none ${
              open ? '' : '-rotate-90 rtl:rotate-90'}`} />
            <span className="truncate">{title}</span>
            {count !== undefined && <Count n={count} />}
          </button>
          <span className="flex min-w-0 items-center gap-2 max-md:hidden">
            <span className="truncate">{title}</span>
            {count !== undefined && <Count n={count} />}
            {meta && <span className="text-13 font-normal text-muted-foreground">{meta}</span>}
          </span>
        </H>
        {action && <div className={`shrink-0 ${open ? '' : 'max-md:hidden'}`}>{action}</div>}
      </div>
      <div className={`${open ? '' : 'max-md:hidden'} ${flush ? 'pt-4 max-md:pt-0' : 'pt-4 max-md:p-3'}`}>{children}</div>
    </section>
  );
}

/** Outline "+ New …" button for a section title row: 36px desktop, 44px phone. */
export const newBtnClass = 'max-md:h-11';
