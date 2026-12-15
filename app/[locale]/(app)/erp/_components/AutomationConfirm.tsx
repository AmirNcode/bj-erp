'use client';

import Link from 'next/link';
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { confirmCopy } from '@/lib/erp/confirm';
import { erpLabel } from '@/lib/erp/format';
import type { ConfirmPlan, CreatedRow } from '@/lib/erp/types';
import { useErpBoot } from './ErpBootContext';
import { ModalContent } from './ErpModal';

type Ask = (plan: ConfirmPlan) => Promise<boolean>;

const AskContext = createContext<Ask | null>(null);

/**
 * Hosts the "create these entries?" dialog of the automations (FR-105 §5.4). `useAutomationConfirm()` returns an `ask`
 * for `runWithConfirm`: it resolves `true` on the Create button; Cancel, Escape, a press outside or the close button resolve `false`.
 * A second plan while one is open replaces it (the first answers `false`). Focus starts on Cancel, so Enter never confirms.
 */
export function AutomationConfirmProvider({ children }: { children: React.ReactNode }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const [plan, setPlan] = useState<ConfirmPlan | null>(null);
  const answer = useRef<((ok: boolean) => void) | null>(null);
  const cancelRef = useRef<HTMLButtonElement>(null);

  const settle = useCallback((ok: boolean) => {
    const done = answer.current;
    answer.current = null;
    setPlan(null);
    done?.(ok);
  }, []);

  const ask = useCallback<Ask>((p) => new Promise<boolean>((resolve) => {
    answer.current?.(false);
    answer.current = resolve;
    setPlan(p);
  }), []);

  // A provider that goes away with a dialog open must not leave a save waiting forever.
  useEffect(() => () => { answer.current?.(false); answer.current = null; }, []);

  const copy = useMemo(() => (plan ? confirmCopy(t, plan, locale) : null), [plan, t, locale]);

  return (
    <AskContext.Provider value={ask}>
      {children}
      <Dialog open={plan !== null} onOpenChange={(open) => { if (!open) settle(false); }}>
        <ModalContent
          className="max-h-[85vh] overflow-y-auto"
          aria-describedby={undefined}
          onOpenAutoFocus={(e) => { e.preventDefault(); cancelRef.current?.focus(); }}
        >
          {copy && (
            <>
              <DialogHeader>
                <DialogTitle>{copy.title}</DialogTitle>
              </DialogHeader>
              <div className="grid gap-4 text-sm">
                {copy.groups.map((g, i) => (
                  <section key={i} className="grid gap-1.5">
                    <p>{g.line}</p>
                    <ul className="ms-5 list-disc space-y-0.5 font-medium">
                      {g.names.map((n, j) => <li key={j}>{n}</li>)}
                    </ul>
                    {g.notes.length > 0 && (
                      <ul className="grid gap-0.5 text-muted-foreground">
                        {g.notes.map((n, j) => <li key={j}>{n}</li>)}
                      </ul>
                    )}
                  </section>
                ))}
                <p className="text-muted-foreground">{copy.footer}</p>
              </div>
              <DialogFooter>
                <Button ref={cancelRef} type="button" variant="outline" className="max-md:h-11" onClick={() => settle(false)}>
                  {t('common.cancel')}
                </Button>
                <Button type="button" className="max-md:h-11" onClick={() => settle(true)}>{copy.button}</Button>
              </DialogFooter>
            </>
          )}
        </ModalContent>
      </Dialog>
    </AskContext.Provider>
  );
}

/** `ask` for `runWithConfirm`. Without a provider it answers `false`: nothing is created behind a missing dialog. */
export function useAutomationConfirm(): Ask {
  return useContext(AskContext) ?? (async () => false);
}

/** After a save: a toast naming what the rules created, with links for tables the person can open. */
export function useCreatedToast(): (created: CreatedRow[] | undefined) => void {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  return useCallback((created) => {
    if (!created || created.length === 0) return;
    const byTable = new Map<string, CreatedRow[]>();
    for (const c of created) byTable.set(c.table_id, [...(byTable.get(c.table_id) ?? []), c]);
    toast.success(
      <div className="grid gap-1">
        {[...byTable.entries()].map(([tableId, rows]) => {
          const table = boot.tables.find((x) => x.id === tableId);
          return (
            <div key={tableId}>
              {table && <p>{t('auto.created', { table: erpLabel(table, locale) })}</p>}
              <ul className="ms-4 list-disc">
                {rows.map((r) => {
                  const title = typeof r.title === 'string' && r.title.trim() ? r.title : r.auto_no !== null ? `#${r.auto_no}` : '—';
                  return (
                    <li key={r.id}>
                      {table
                        ? <Link href={`/${rawLocale}/erp/t/${tableId}?row=${r.id}`} className="underline underline-offset-4">{title}</Link>
                        : title}
                    </li>
                  );
                })}
              </ul>
            </div>
          );
        })}
      </div>,
    );
  }, [t, boot.tables, rawLocale, locale]);
}
