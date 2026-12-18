'use client';

import { useEffect, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { erpAccess, setAccess } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel } from '@/lib/erp/format';
import type { Access, AccessRow, ErpTable } from '@/lib/erp/types';
import { useViewAs } from '../../../_components/ViewAsContext';
import { Tag } from '../ui/Tag';
import { roomyTable } from '../ui/Tile';

type Level = Access | 'none';

/** Access section of one table (docs/ERP-UI.md §8): one row per role with a square None / View / Forms / Edit control. Builders only. */
export function TableAccess({ table }: { table: ErpTable }) {
  const t = useTranslations('erp');
  const ta = useTranslations('erp.accessUi');
  const locale = useLocale() === 'fa' ? 'fa' : 'en';
  const viewAs = useViewAs();
  const [rows, setRows] = useState<AccessRow[] | null>(null);
  const [levels, setLevels] = useState<Record<string, Level>>({});
  const [base, setBase] = useState<Record<string, Level>>({});
  const [alert, setAlert] = useState<string | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [pending, setPending] = useState(false);
  const tableId = table.id;

  useEffect(() => {
    let live = true;
    void erpAccess(tableId).then((r) => {
      if (!live) return;
      if (!r.ok) return setAlert(erpErrorText(t, r));
      const l = Object.fromEntries(r.data.map((x) => [x.role_id, x.level ?? 'none'])) as Record<string, Level>;
      setRows(r.data);
      setLevels(l);
      setBase(l);
    });
    return () => { live = false; };
  }, [tableId, t]);

  async function save() {
    if (!rows) return;
    setAlert(null);
    setNote(null);
    setPending(true);
    const r = await setAccess(tableId, rows.flatMap((x) => (levels[x.role_id] && levels[x.role_id] !== 'none'
      ? [{ role_id: x.role_id, level: levels[x.role_id] as Access }] : [])));
    setPending(false);
    if (r.ok) { setBase(levels); setNote(ta('saved')); return; }
    setAlert(erpErrorText(t, r));
  }

  const dirty = rows !== null && rows.some((x) => (levels[x.role_id] ?? 'none') !== (base[x.role_id] ?? 'none'));
  const opts: { v: Level; k: string }[] = [{ v: 'none', k: 'levelNone' }, { v: 'view', k: 'levelView' }, { v: 'form', k: 'levelForm' }, { v: 'edit', k: 'levelEdit' }];
  const help = [['levelView', 'viewHelp'], ['levelForm', 'formHelp'], ['levelEdit', 'editHelp']] as const;

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <div className="mx-auto flex w-full max-w-4xl flex-col gap-5 px-4 py-5 md:px-6">
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="text-xl font-semibold">{ta('title', { name: erpLabel(table, locale) })}</h1>
          {dirty && <Tag tone="warn">{ta('unsaved')}</Tag>}
        </div>

        <section aria-labelledby="acc-give" className="grid gap-2">
          <h2 id="acc-give" className="text-sm font-semibold text-primary">{ta('give')}</h2>
          <ul className="grid gap-2 sm:grid-cols-3">
            {help.map(([k, h]) => (
              <li key={k} className="rounded-md border border-border bg-band px-3 py-2.5">
                <span className="text-sm font-semibold">{t(`build.${k}`)}</span>
                <p className="text-xs text-muted-foreground">{ta(h)}</p>
              </li>
            ))}
          </ul>
          <p className="max-w-prose text-xs text-muted-foreground">{t('build.accessNote')}</p>
        </section>

        {rows && rows.length === 0 && <p className="max-w-prose text-sm text-muted-foreground">{t('build.noRoles')}</p>}
        {rows && rows.length > 0 && (
          <div className="overflow-x-auto">
            <table className={roomyTable}>
              <thead>
                <tr>
                  <th scope="col" className="whitespace-nowrap text-start">{t('build.colRole')}</th>
                  <th scope="col" className="whitespace-nowrap text-end md:text-start">{t('build.colLevel')}</th>
                </tr>
              </thead>
              <tbody>
                {rows.map((x) => (
                  <tr key={x.role_id}>
                    <td>
                      <span className="font-medium">{x.name}</span>
                      {!x.erp && <p className="mt-0.5 max-w-prose text-xs text-destructive">{t('build.erpOff')}</p>}
                    </td>
                    <td className="text-end md:text-start">
                      <div role="radiogroup" aria-label={t('build.levelFor', { role: x.name })} className="inline-flex max-md:hidden">
                        {opts.map((o) => {
                          const on = (levels[x.role_id] ?? 'none') === o.v;
                          return (
                            <label key={o.v} className={`relative flex h-8 cursor-pointer items-center whitespace-nowrap border px-3 text-13 first:rounded-s-md last:rounded-e-md [&:not(:first-child)]:-ms-px has-[:focus-visible]:z-10 has-[:focus-visible]:ring-[3px] has-[:focus-visible]:ring-ring/50 has-[:disabled]:cursor-default ${on ? 'z-[1] border-primary bg-secondary font-semibold text-primary' : 'border-input text-muted-foreground hover:text-foreground'}`}>
                              <input type="radio" name={`lvl-${x.role_id}`} className="sr-only" checked={on} disabled={!!viewAs}
                                onChange={() => setLevels((l) => ({ ...l, [x.role_id]: o.v }))} />
                              {t(`build.${o.k}`)}
                            </label>
                          );
                        })}
                      </div>
                      <select aria-label={t('build.levelFor', { role: x.name })} disabled={!!viewAs} value={levels[x.role_id] ?? 'none'}
                        onChange={(e) => setLevels((l) => ({ ...l, [x.role_id]: e.target.value as Level }))}
                        className="h-11 rounded-md border border-input bg-background px-2 text-sm md:hidden">
                        {opts.map((o) => <option key={o.v} value={o.v}>{t(`build.${o.k}`)}</option>)}
                      </select>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {!rows && !alert && <p className="text-sm text-muted-foreground">{t('common.loading')}</p>}
        <p className="max-w-prose text-xs text-muted-foreground">{ta('adminNote')}</p>
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        {note && !dirty && <p role="status" className="text-sm text-success">{note}</p>}
        {!viewAs && rows && rows.length > 0 && (
          <div className="sticky bottom-0 -mx-4 flex justify-end border-t border-border bg-background px-4 py-3 max-md:bottom-[calc(4rem+env(safe-area-inset-bottom))]">
            <Button type="button" pending={pending} disabled={!dirty} onClick={save} className="max-md:h-11 max-md:flex-1">{t('common.save')}</Button>
          </div>
        )}
      </div>
    </div>
  );
}
