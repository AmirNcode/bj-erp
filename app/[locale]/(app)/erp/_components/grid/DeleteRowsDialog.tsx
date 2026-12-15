'use client';

import { useEffect, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { ListSkeleton } from '@/components/Skeletons';
import { erpRowLinks } from '@/lib/actions/erp';
import { deleteWarningLines } from '@/lib/erp/links';
import type { ErpError, ErpResult, RowLinks } from '@/lib/erp/types';
import { useErpBoot } from '../ErpBootContext';
import { ModalContent } from '../ErpModal';

type Loaded = { key: string; links: RowLinks | null }; // links null = the load failed

/**
 * Confirms deleting rows. Asks the server who links to them first (spec L7) and lists it.
 * `onConfirm` returns the action result; the dialog closes itself on success.
 */
export function DeleteRowsDialog({ open, onOpenChange, ids, rowName, onConfirm }: {
  open: boolean; onOpenChange: (open: boolean) => void; ids: string[]; rowName: (id: string) => string;
  onConfirm: () => Promise<ErpResult<unknown>>;
}) {
  const t = useTranslations('erp');
  const tl = useTranslations('erp.links');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const { currencies, places } = useErpBoot();
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);
  const [loaded, setLoaded] = useState<Loaded | null>(null);
  const key = ids.join(',');

  useEffect(() => {
    if (!open || ids.length === 0) return;
    let live = true;
    void erpRowLinks(ids).then((r) => { if (live) setLoaded({ key, links: r.ok ? r.data : null }); });
    return () => { live = false; };
    // `ids` is a fresh array each render; `key` stands for it.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [open, key]);

  const loading = open && (!loaded || loaded.key !== key);
  const loadFailed = !loading && loaded?.links === null;
  const links = !loading && loaded?.key === key ? loaded.links : null;
  const name = (en: string, fa: string | null) => (locale === 'en' ? en : fa || en);
  const sep = locale === 'fa' ? '، ' : ', ';
  const warn = links ? deleteWarningLines(links, ids, { locale, people: {}, currencies, places, unknownCurrency: tl('unknownCurrency') }) : null;
  const linked = !!warn && (warn.lines.length > 0 || warn.cut > 0);

  const message = (e: ErpError) =>
    e.reason && e.reason !== 'cell' && e.reason !== 'schema' ? t(`errors.${e.reason}`)
      : e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only' ? t(`errors.${e.code}`)
        : t('errors.unknown');

  const change = (o: boolean) => {
    if (pending) return;
    setAlert(null);
    if (!o) setLoaded(null);
    onOpenChange(o);
  };

  async function confirm() {
    setPending(true);
    setAlert(null);
    const r = await onConfirm();
    setPending(false);
    if (r.ok) change(false);
    else setAlert(message(r));
  }

  return (
    <Dialog open={open} onOpenChange={change}>
      <ModalContent>
        <DialogHeader>
          <DialogTitle>{linked ? tl('deleteTitle', { n: ids.length }) : t('edit.deleteRowsTitle', { n: ids.length })}</DialogTitle>
          {!linked && <DialogDescription>{t('edit.deleteRowsBody')}</DialogDescription>}
        </DialogHeader>
        {loading && <ListSkeleton count={2} />}
        {loadFailed && <p role="alert" className="text-sm text-destructive">{t('row.loadError')}</p>}
        {warn && linked && (
          <div className="grid max-h-[60dvh] gap-3 overflow-y-auto text-sm">
            <ul className="grid gap-2">
              {warn.lines.map((l) => {
                const g = l.group;
                const via = g.via.map((v) =>
                  `${name(g.table_name_en, g.table_name_fa)} › ${name(v.name_en, v.name_fa)} (${tl(v.type === 'lookup' ? 'lookupTag' : 'rollupTag')})`);
                return (
                  <li key={`${l.rowId}:${g.field_id}`} className="grid gap-0.5">
                    <span>
                      {tl('deleteLinkedFrom', {
                        row: rowName(l.rowId),
                        table: name(g.table_name_en, g.table_name_fa),
                        field: name(g.field_name_en, g.field_name_fa),
                        names: l.names.join(sep),
                      })}
                      {l.more > 0 && ` ${tl('deleteAndMore', { n: l.more })}`}
                    </span>
                    {via.length > 0 && (
                      <span className="text-muted-foreground">{tl('deleteShownIn', { fields: via.join(sep) })}</span>
                    )}
                  </li>
                );
              })}
            </ul>
            {warn.cut > 0 && <p className="text-muted-foreground">{tl('deleteMoreLinks', { n: warn.cut })}</p>}
            <p className="text-muted-foreground">{tl('deleteNote')}</p>
          </div>
        )}
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => change(false)} disabled={pending}>
            {t('common.cancel')}
          </Button>
          <Button type="button" variant="destructive" pending={pending} disabled={loading} onClick={confirm}>
            {linked ? tl('deleteAnyway') : t('edit.deleteRows')}
          </Button>
        </DialogFooter>
      </ModalContent>
    </Dialog>
  );
}
