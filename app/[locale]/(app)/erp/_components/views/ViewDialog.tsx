'use client';

import { useId, useState } from 'react';
import { useTranslations } from 'next-intl';
import { CalendarDays, Rows3, Table2 } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Input } from '@/components/ui/input';
import { erpLabel } from '@/lib/erp/format';
import { nativeSelectClass } from '@/lib/native-select';
import { canDateBy, canGroupBy } from '@/lib/erp/views';
import type { ErpError, ErpField, ErpResult, ErpView, ViewKind } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';
import { Seg } from '../ui/Seg';
import type { NewView } from './useTableViews';

type Props = {
  open: boolean;
  onOpenChange: (o: boolean) => void;
  locale: 'fa' | 'en';
  fields: ErpField[];
  /** Create: shared or personal. Rename: the view. */
  mode: { kind: 'create'; shared: boolean; start: { kind: ViewKind; group: string | null; date: string | null } } | { kind: 'rename'; view: ErpView; label: string };
  onCreate: (v: NewView) => Promise<ErpResult<unknown>>;
  onRename: (id: string, en: string, fa: string | null) => Promise<ErpResult<unknown>>;
};

/** Create a view (names, Show as, group / date field) or rename one. */
export function ViewDialog(p: Props) {
  return (
    <Dialog open={p.open} onOpenChange={p.onOpenChange}>
      <ModalContent className="sm:max-w-[480px]">
        <ViewForm {...p} onClose={() => p.onOpenChange(false)} />
      </ModalContent>
    </Dialog>
  );
}

function ViewForm({ locale, fields, mode, onCreate, onRename, onClose }: Props & { onClose: () => void }) {
  const t = useTranslations('erp');
  const tv = useTranslations('erp.views');
  const id = useId();
  const initial = mode.kind === 'rename' ? mode.view : null;
  const [en, setEn] = useState(initial?.name_en ?? '');
  const [fa, setFa] = useState(initial?.name_fa ?? '');
  const groupFields = fields.filter(canGroupBy);
  const dateFields = fields.filter(canDateBy);
  const start = mode.kind === 'create' ? mode.start : null;
  const [kind, setKind] = useState<ViewKind>(start?.kind ?? 'grid');
  const [group, setGroup] = useState(start?.group ?? groupFields[0]?.id ?? '');
  const [date, setDate] = useState(start?.date ?? dateFields[0]?.id ?? '');
  const [pending, setPending] = useState(false);
  const [err, setErr] = useState<string | null>(null);

  const message = (e: ErpError) =>
    e.reason && e.reason !== 'cell' && e.reason !== 'schema' ? t(`errors.${e.reason}`, { names: (e.names ?? []).join('، '), count: e.count ?? 0 })
      : e.code === 'forbidden' || e.code === 'not_found' || e.code === 'read_only' ? t(`errors.${e.code}`) : t('errors.unknown');

  async function submit(ev: React.FormEvent) {
    ev.preventDefault();
    const name_en = en.trim();
    const name_fa = fa.trim() || null;
    if (name_en.length > 80 || (name_fa?.length ?? 0) > 80) { setErr(t('errors.too_long')); return; }
    if (kind === 'group' && !group) return;
    if (kind === 'calendar' && !date) return;
    setErr(null);
    setPending(true);
    const r = mode.kind === 'rename'
      ? await onRename(mode.view.id, name_en, name_fa)
      : await onCreate({ shared: mode.shared, name_en, name_fa, kind,
        group: kind === 'group' ? group : null, date: kind === 'calendar' ? date : null });
    setPending(false);
    if (r.ok) onClose();
    else setErr(message(r));
  }

  const title = mode.kind === 'rename' ? tv('renameTitle') : mode.shared ? tv('newTitle') : tv('newMineTitle');
  return (
    <form onSubmit={submit} noValidate className="grid gap-4">
      <DialogHeader>
        <DialogTitle>{title}</DialogTitle>
        <DialogDescription className="text-sm text-muted-foreground">
          {mode.kind === 'create' ? tv('startsFrom') : <bdi>{mode.label}</bdi>}
        </DialogDescription>
      </DialogHeader>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-en`} className="text-sm font-medium">{t('common.nameEn')}</label>
        <Input id={`${id}-en`} dir="ltr" value={en} onChange={(e) => setEn(e.target.value)} autoFocus aria-describedby={`${id}-en-hint`} />
        <p id={`${id}-en-hint`} className="text-sm text-muted-foreground">{tv('nameEnHint')}</p>
      </div>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-fa`} className="text-sm font-medium">{t('common.nameFa')}</label>
        <Input id={`${id}-fa`} value={fa} onChange={(e) => setFa(e.target.value)} aria-describedby={`${id}-names-hint`} />
      </div>
      <p id={`${id}-names-hint`} className="text-sm text-muted-foreground">{tv('namesHint')}</p>
      {mode.kind === 'create' && (
        <>
          <div className="grid gap-1.5">
            <span className="text-sm font-medium">{tv('kind')}</span>
            <Seg
              label={tv('kind')}
              value={kind}
              onChange={setKind}
              full
              options={[
                { value: 'grid', label: tv('kindGrid'), icon: <Table2 className="size-4" aria-hidden="true" /> },
                { value: 'group', label: tv('kindGroup'), icon: <Rows3 className="size-4" aria-hidden="true" /> },
                { value: 'calendar', label: tv('kindCalendar'), icon: <CalendarDays className="size-4" aria-hidden="true" /> },
              ]}
            />
          </div>
          {kind === 'group' && (
            groupFields.length === 0 ? <p className="text-sm text-muted-foreground">{tv('noGroupFields')}</p> : (
              <div className="grid gap-1.5">
                <label htmlFor={`${id}-g`} className="text-sm font-medium">{tv('groupBy')}</label>
                <select id={`${id}-g`} value={group} onChange={(e) => setGroup(e.target.value)} className={nativeSelectClass}>
                  {groupFields.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
                </select>
              </div>
            )
          )}
          {kind === 'calendar' && (
            dateFields.length === 0 ? <p className="text-sm text-muted-foreground">{tv('noDateFields')}</p> : (
              <div className="grid gap-1.5">
                <label htmlFor={`${id}-d`} className="text-sm font-medium">{tv('dateBy')}</label>
                <select id={`${id}-d`} value={date} onChange={(e) => setDate(e.target.value)} className={nativeSelectClass}>
                  {dateFields.map((f) => <option key={f.id} value={f.id}>{erpLabel(f, locale)}</option>)}
                </select>
              </div>
            )
          )}
        </>
      )}
      {err && <p role="alert" className="text-sm text-destructive">{err}</p>}
      <DialogFooter>
        <Button type="button" variant="outline" onClick={onClose}>{t('common.cancel')}</Button>
        <Button type="submit" pending={pending}
          disabled={(kind === 'group' && groupFields.length === 0) || (kind === 'calendar' && dateFields.length === 0)}>
          {mode.kind === 'rename' ? tv('save') : tv('create')}
        </Button>
      </DialogFooter>
    </form>
  );
}
