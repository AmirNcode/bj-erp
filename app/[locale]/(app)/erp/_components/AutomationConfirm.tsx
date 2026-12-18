'use client';

import Link from 'next/link';
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { Button } from '@/components/ui/button';
import { Dialog, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { confirmCopy, skippedLines } from '@/lib/erp/confirm';
import { erpLabel } from '@/lib/erp/format';
import type { AutoResult, ConfirmPlan, CreatedRow } from '@/lib/erp/types';
import { useErpBoot } from './ErpBootContext';
import { ModalContent } from './ErpModal';

type Ask = (plan: ConfirmPlan) => Promise<boolean>;

const AskContext = createContext<Ask | null>(null);

/**
 * Hosts the "create / change these entries?" dialog of the automations (FR-105 §5.4). `useAutomationConfirm()` returns an `ask`
 * for `runWithConfirm`: it resolves `true` on the Create button; Cancel, Escape, a press outside or the close button resolve `false`.
 * A plan that comes while another is open waits for its turn, so no save loses its question. Focus starts on Cancel, so Enter never confirms.
 */
export function AutomationConfirmProvider({ children }: { children: React.ReactNode }) {
  const t = useTranslations('erp');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const [plan, setPlan] = useState<ConfirmPlan | null>(null);
  const queue = useRef<{ plan: ConfirmPlan; answer: (ok: boolean) => void }[]>([]);
  const cancelRef = useRef<HTMLButtonElement>(null);

  const settle = useCallback((ok: boolean) => {
    const done = queue.current.shift();
    setPlan(queue.current[0]?.plan ?? null);
    done?.answer(ok);
  }, []);

  const ask = useCallback<Ask>((p) => new Promise<boolean>((resolve) => {
    queue.current.push({ plan: p, answer: resolve });
    setPlan(queue.current[0].plan);
  }), []);

  // A provider that goes away with a dialog open must not leave a save waiting forever.
  useEffect(() => () => { for (const q of queue.current.splice(0)) q.answer(false); }, []);

  // The next question must start on Cancel too: the dialog stays open, so it does not focus by itself.
  useEffect(() => { if (plan) cancelRef.current?.focus(); }, [plan]);

  const copy = useMemo(() => (plan ? confirmCopy(t, plan, locale) : null), [plan, t, locale]);

  return (
    <AskContext.Provider value={ask}>
      {children}
      <Dialog open={plan !== null} onOpenChange={(open) => { if (!open) settle(false); }}>
        <ModalContent
          className="max-h-[85vh] overflow-y-auto sm:max-w-lg"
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
                  <section key={i} className="grid gap-2">
                    <p>{g.line}</p>
                    <ul className="grid gap-1">
                      {g.names.map((n, j) => (
                        <li key={j} className="rounded-sm border border-border bg-band px-3 py-1.5 font-medium">{n}</li>
                      ))}
                    </ul>
                    {g.notes.length > 0 && (
                      <ul className="grid gap-0.5 text-muted-foreground">
                        {g.notes.map((n, j) => <li key={j}>{n}</li>)}
                      </ul>
                    )}
                    {g.finished.length > 0 && (
                      <ul className="grid gap-1">
                        {g.finished.map((n, j) => (
                          <li key={j} className="rounded-sm border border-warning/40 bg-warning-foreground px-3 py-1.5 text-warning-tag-foreground">{n}</li>
                        ))}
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

/** After a save: a toast naming what the rules created and changed, with links for tables the person can open, and one for finished rows left alone. */
export function useCreatedToast(): (saved: AutoResult) => void {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const boot = useErpBoot();
  return useCallback(({ created = [], updated = [], skipped = [] }) => {
    // Finished rows left alone: amber, so they read as a caution, not as done.
    for (const line of skippedLines(t, skipped, locale)) {
      toast.warning(line, { style: { background: 'var(--warning-foreground)', color: 'var(--warning-tag-foreground)', borderColor: 'var(--warning)' } });
    }
    if (created.length + updated.length === 0) return;
    const groups = new Map<string, { key: 'auto.created' | 'auto.updated'; tableId: string; rows: CreatedRow[] }>();
    for (const [key, list] of [['auto.updated', updated], ['auto.created', created]] as const) {
      for (const c of list) {
        const g = groups.get(key + c.table_id) ?? { key, tableId: c.table_id, rows: [] };
        g.rows.push(c);
        groups.set(key + c.table_id, g);
      }
    }
    toast.success(
      <div className="grid gap-1">
        {[...groups.values()].map(({ key, tableId, rows }) => {
          const table = boot.tables.find((x) => x.id === tableId);
          return (
            <div key={key + tableId}>
              {table && <p>{t(key, { table: erpLabel(table, locale) })}</p>}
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
