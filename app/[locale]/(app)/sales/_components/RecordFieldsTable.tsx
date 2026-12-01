'use client';

/**
 * FR-100: the Record fields table. View mode lists the built-in and company fields (sortable);
 * Edit mode turns the company rows into inputs and saves every change in one batch
 * (`saveSalesFields`: all or nothing, errors come back per row).
 */

import { Fragment, useEffect, useMemo, useState, type ComponentProps } from 'react';
import { useRouter } from 'next/navigation';
import { useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Textarea } from '@/components/ui/textarea';
import { saveSalesFields } from '@/lib/actions/sales';
import { BUILTIN_RECORD_FIELDS } from '@/lib/sales/builtinFields';
import { changedRows, draftFromDef, emptyDraft, isBlank, type DraftRow } from '@/lib/sales/fieldEdit';
import type { FieldIoLabels } from '@/lib/sales/fieldImport';
import type { Bootstrap, FieldDef, FieldSaveCode, FieldType } from '@/lib/sales/types';
import { cn } from '@/lib/utils';
import { useViewAs } from '../../_components/ViewAsContext';
import { FieldsIo } from './FieldsIo';
import { ConfirmDialog, Select, Tag, useSalesFormat } from './parts';
import { SortTh, TH } from './SortTh';

const FIELD_TYPES: FieldType[] = ['text', 'number', 'date', 'select', 'yes_no'];
type SortKey = 'fa' | 'en' | 'type' | 'values' | 'list' | 'active';
const COLS = 6;
// Fixed widths (table-fixed) keep the table inside the page; long names and values wrap.
const COL_W = ['22%', '20%', '11%', '25%', '12%', '10%'];
const CELL = 'px-3 py-2.5 break-words';
// The global .data-table header rule is nowrap and unlayered, so the override needs !important.
const HEAD = 'text-start align-bottom !whitespace-normal';

type ViewRow = {
  id: string; testId: string; fa: string; en: string; type: FieldType; values: string;
  list: boolean; active: boolean; order: number; builtin: boolean;
};

const Dash = () => <span className="text-muted-foreground">—</span>;

/** A one-line text box that wraps and grows instead of cutting long names / values off. Enter adds no line. */
function WrapField({ value, onValue, ...rest }: Omit<ComponentProps<'textarea'>, 'onChange' | 'rows'> & {
  value: string; onValue: (v: string) => void;
}) {
  return (
    <Textarea rows={1} className="min-h-0 resize-none px-2.5 py-1.5" value={value} {...rest}
      onKeyDown={(e) => { if (e.key === 'Enter') e.preventDefault(); }}
      onChange={(e) => onValue(e.target.value.replace(/\s*\n\s*/g, ' '))} />
  );
}

export function RecordFieldsTable({ boot, labels, onDirtyChange }: {
  boot: Bootstrap; labels: FieldIoLabels; onDirtyChange?: (dirty: boolean) => void;
}) {
  const t = useTranslations('sales');
  const f = useSalesFormat();
  const router = useRouter();
  const viewAs = useViewAs();
  const rfpDefs = useMemo(
    () => boot.fields.filter((d) => d.entity === 'rfp').sort((a, b) => a.position - b.position),
    [boot.fields]
  );
  const [editing, setEditing] = useState(false);
  const [drafts, setDrafts] = useState<DraftRow[]>([]);
  const [errors, setErrors] = useState<Record<number, FieldSaveCode>>({});
  const [confirmDiscard, setConfirmDiscard] = useState(false);
  const [pending, setPending] = useState(false);
  const [sort, setSort] = useState<{ key: SortKey; dir: 'asc' | 'desc' } | null>(null);

  const dirty = editing && changedRows(drafts, rfpDefs).rows.length > 0;
  useEffect(() => { onDirtyChange?.(dirty); }, [dirty, onDirtyChange]);
  useEffect(() => {
    if (!dirty) return;
    const guard = (e: BeforeUnloadEvent) => { e.preventDefault(); };
    window.addEventListener('beforeunload', guard);
    return () => window.removeEventListener('beforeunload', guard);
  }, [dirty]);

  const startEdit = () => {
    setDrafts([...rfpDefs.map(draftFromDef), emptyDraft()]);
    setErrors({});
    setEditing(true);
  };
  const leave = () => { setEditing(false); setErrors({}); setConfirmDiscard(false); };
  const discard = () => { if (dirty) setConfirmDiscard(true); else leave(); };

  const patch = (n: number, change: Partial<DraftRow>) => {
    setDrafts((cur) => {
      const next = cur.map((d, i) => (i === n ? { ...d, ...change } : d));
      return isBlank(next[next.length - 1]) ? next : [...next, emptyDraft()];
    });
    setErrors((cur) => { if (!(n in cur)) return cur; const rest = { ...cur }; delete rest[n]; return rest; });
  };
  const remove = (n: number) => {
    setDrafts((cur) => cur.filter((_, i) => i !== n));
    setErrors({});
  };

  const save = async () => {
    const { rows, index } = changedRows(drafts, rfpDefs);
    if (rows.length === 0) { leave(); return; }
    setPending(true);
    try {
      const res = await saveSalesFields(rows);
      if (!res.ok) { toast.error(res.error); return; }
      if (!res.data.ok) {
        const next: Record<number, FieldSaveCode> = {};
        for (const e of res.data.errors) next[index[e.index]] = e.code;
        setErrors(next);
        return;
      }
      toast.success(t('settings.saved'));
      leave();
      router.refresh();
    } finally {
      setPending(false);
    }
  };

  // ── view rows
  const rows: ViewRow[] = [
    ...BUILTIN_RECORD_FIELDS.map((b, i) => ({
      id: `builtin-${b.key}`, testId: `sales-field-builtin-${b.key}`, fa: labels.builtin[b.key]?.fa ?? b.key,
      en: labels.builtin[b.key]?.en ?? b.key, type: b.type, values: '', list: b.list, active: true, order: i, builtin: true,
    })),
    ...rfpDefs.map((d: FieldDef, i) => ({
      id: d.key, testId: `sales-field-${d.key}`, fa: d.label_fa, en: d.label_en, type: d.type,
      values: d.type === 'select' ? d.options.join(', ') : '', list: d.show_in_list, active: d.active,
      order: BUILTIN_RECORD_FIELDS.length + i, builtin: false,
    })),
  ];
  const sorted = (() => {
    if (!sort) return rows;
    const value = (r: ViewRow): string | number => {
      switch (sort.key) {
        case 'fa': return r.fa;
        case 'en': return r.en;
        case 'type': return t(`fieldType.${r.type}`);
        case 'values': return r.values;
        case 'list': return r.list ? 0 : 1;
        default: return r.active ? 0 : 1;
      }
    };
    const sign = sort.dir === 'asc' ? 1 : -1;
    return [...rows].sort((a, b) => {
      const x = value(a); const y = value(b);
      const c = typeof x === 'number' && typeof y === 'number' ? x - y : String(x).localeCompare(String(y), f.locale);
      return c * sign || a.order - b.order;
    });
  })();
  const head = (key: SortKey, text: string) => (
    <SortTh label={text} active={sort?.key === key} dir={sort?.dir}
      onClick={() => setSort({ key, dir: sort?.key === key && sort.dir === 'asc' ? 'desc' : 'asc' })}
      className={HEAD} testId={`sales-fsort-${key}`} />
  );

  const bar = (which: 'top' | 'bottom') => (
    <div className="flex flex-wrap items-center gap-2">
      <Button size="sm" pending={pending} disabled={pending || !!viewAs} onClick={() => void save()} data-testid={`sales-fields-save-${which}`}>
        {t('save')}
      </Button>
      <Button size="sm" variant="outline" disabled={pending} onClick={discard} data-testid={`sales-fields-discard-${which}`}>
        {t('settings.discard')}
      </Button>
      {dirty && which === 'top' ? <span className="text-xs text-muted-foreground">{t('settings.unsaved')}</span> : null}
    </div>
  );

  return (
    <div className="flex flex-col gap-4">
      <p className="max-w-3xl text-sm text-muted-foreground">{t('settings.fieldsIntro')}</p>
      {/* Item columns are made on each product's page (Products tab), not here. */}
      <section className="flex flex-col gap-3">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <h3 className="text-sm font-semibold">{t('settings.fieldsOf.rfp')}</h3>
          {editing ? null : (
            <div className="flex flex-wrap items-center gap-2">
              <FieldsIo boot={boot} labels={labels} />
              {boot.caps.fields ? (
                <Button size="sm" variant="outline" disabled={!!viewAs} onClick={startEdit} data-testid="sales-fields-edit">
                  {t('settings.edit')}
                </Button>
              ) : null}
            </div>
          )}
        </div>
        {editing ? (
          <>
            <p className="text-xs text-muted-foreground">{t('settings.fieldPriceWarning')}</p>
            {bar('top')}
          </>
        ) : null}
        <div className="overflow-x-auto border-b border-border">
          {/* Edit mode keeps its inputs usable on a phone: the table gets a floor width and scrolls sideways (spec §7). */}
          <table className={cn('data-table w-full table-fixed text-sm', editing && 'min-w-[48rem]')} data-testid="sales-fields-rfp">
            <colgroup>{COL_W.map((w, i) => <col key={i} style={{ width: w }} />)}</colgroup>
            <thead>
              <tr>
                {editing ? (
                  <>
                    <th className={cn(TH, HEAD)}>{t('settings.labelFa')}</th>
                    <th className={cn(TH, HEAD)}>{t('settings.labelEn')}</th>
                    <th className={cn(TH, HEAD)}>{t('settings.fieldType')}</th>
                    <th className={cn(TH, HEAD)}>{t('settings.options')}</th>
                    <th className={cn(TH, HEAD)}>{t('settings.showInList')}</th>
                    <th className={cn(TH, HEAD)}>{t('settings.active')}</th>
                  </>
                ) : (
                  <>
                    {head('fa', t('settings.labelFa'))}
                    {head('en', t('settings.labelEn'))}
                    {head('type', t('settings.fieldType'))}
                    {head('values', t('settings.options'))}
                    {head('list', t('settings.showInList'))}
                    {head('active', t('settings.active'))}
                  </>
                )}
              </tr>
            </thead>
            <tbody className="divide-y divide-border">
              {editing ? (
                <>
                  {rows.filter((r) => r.builtin).map((r) => (
                    <tr key={r.id} className="text-muted-foreground" data-testid={r.testId}>
                      <td className={CELL}><bdi>{r.fa}</bdi> <Tag>{t('settings.builtIn')}</Tag></td>
                      <td className={CELL} dir="ltr">{r.en}</td>
                      <td className={CELL}>{t(`fieldType.${r.type}`)}</td>
                      <td className={CELL}><Dash /></td>
                      <td className={CELL}>{r.list ? t('yes') : t('no')}</td>
                      <td className={CELL}><input type="checkbox" className="size-4" checked disabled readOnly aria-label={t('settings.active')} /></td>
                    </tr>
                  ))}
                  {drafts.map((d, n) => {
                    const isNew = d.id === null;
                    const err = errors[n];
                    const isLast = n === drafts.length - 1;
                    return (
                      <Fragment key={d.tempId}>
                        <tr className={cn(err && 'outline outline-1 outline-destructive')}
                          data-testid={isNew ? `sales-field-new-${n}` : `sales-field-${d.key}`}>
                          <td className={CELL}>
                            <WrapField maxLength={80} value={d.label_fa} onValue={(v) => patch(n, { label_fa: v })}
                              aria-label={t('settings.labelFa')} data-testid={`sales-field-input-label_fa-${n}`} />
                          </td>
                          <td className={CELL}>
                            <WrapField dir="ltr" maxLength={80} value={d.label_en} onValue={(v) => patch(n, { label_en: v })}
                              aria-label={t('settings.labelEn')} data-testid={`sales-field-input-label_en-${n}`} />
                          </td>
                          <td className={CELL}>
                            <Select className="w-full" value={d.type} onChange={(v) => patch(n, { type: v as FieldType })} disabled={d.used}
                              ariaLabel={t('settings.fieldType')} testId={`sales-field-input-type-${n}`}>
                              {FIELD_TYPES.map((k) => <option key={k} value={k}>{t(`fieldType.${k}`)}</option>)}
                            </Select>
                            {d.used ? <span className="mt-1 block text-xs text-muted-foreground">{t('settings.usedHint')}</span> : null}
                          </td>
                          <td className={CELL}>
                            {d.type === 'select' ? (
                              <WrapField value={d.values} placeholder={t('settings.valuesHint')} onValue={(v) => patch(n, { values: v })}
                                aria-label={t('settings.options')} data-testid={`sales-field-input-values-${n}`} />
                            ) : <Dash />}
                          </td>
                          <td className={CELL}>
                            <input type="checkbox" className="size-4" checked={d.show_in_list} aria-label={t('settings.showInList')}
                              onChange={(e) => patch(n, { show_in_list: e.target.checked })} data-testid={`sales-field-input-list-${n}`} />
                          </td>
                          <td className={CELL}>
                            <span className="inline-flex items-center gap-3">
                              <input type="checkbox" className="size-4" checked={d.active} aria-label={t('settings.active')}
                                onChange={(e) => patch(n, { active: e.target.checked })} data-testid={`sales-field-input-active-${n}`} />
                              {isNew && !isLast ? (
                                <Button type="button" size="icon" variant="ghost" aria-label={t('settings.removeRow')}
                                  onClick={() => remove(n)} data-testid={`sales-field-remove-${n}`}>
                                  <X aria-hidden="true" />
                                </Button>
                              ) : null}
                            </span>
                          </td>
                        </tr>
                        {err ? (
                          <tr>
                            <td colSpan={COLS} className="px-3 py-1.5 text-xs text-destructive" data-testid={`sales-field-error-${n}`}>
                              {t(`settings.err.${err}`)}
                            </td>
                          </tr>
                        ) : null}
                      </Fragment>
                    );
                  })}
                </>
              ) : sorted.map((r) => (
                <tr key={r.id} className={cn(!r.active && 'text-muted-foreground')} data-testid={r.testId}>
                  <td className={CELL}>
                    <span className="font-semibold"><bdi>{r.fa}</bdi></span>
                    {r.builtin ? <> <Tag>{t('settings.builtIn')}</Tag></> : null}
                  </td>
                  <td className={CELL} dir="ltr">{r.en || <Dash />}</td>
                  <td className={CELL}>{t(`fieldType.${r.type}`)}</td>
                  <td className={CELL}>{r.values ? <bdi>{r.values}</bdi> : <Dash />}</td>
                  <td className={CELL}>{r.list ? t('yes') : t('no')}</td>
                  <td className={CELL}><input type="checkbox" className="size-4" checked={r.active} disabled readOnly aria-label={t('settings.active')} /></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        {editing ? bar('bottom') : null}
      </section>
      {confirmDiscard ? (
        <ConfirmDialog title={t('settings.discardTitle')} body={t('settings.discardBody')} confirmLabel={t('settings.discard')}
          cancelLabel={t('cancel')} onConfirm={leave} onClose={() => setConfirmDiscard(false)} />
      ) : null}
    </div>
  );
}

