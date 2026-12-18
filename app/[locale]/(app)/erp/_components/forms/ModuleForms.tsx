'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { DropdownMenu } from 'radix-ui';
import { MoreHorizontal, Plus, Search } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { LinkPending } from '@/components/LinkPending';
import { erpAccess, listForms, retireForm, saveForm } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel, formatJalali, formatNumber } from '@/lib/erp/format';
import type { AccessRow, ErpFormDef, ErpFormSummary, ErpTableSummary, FormKind } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';
import { cn } from '@/lib/utils';
import { useViewAs } from '../../../_components/ViewAsContext';
import { useErpBoot } from '../ErpBootContext';
import { NameDialog, type NameValue } from '../NameDialog';
import { ConfirmDialog } from '../ui/ConfirmDialog';
import { Section } from '../ui/Section';
import { Tag } from '../ui/Tag';
import { menuContent, menuItem } from '../ui/menu';
import { roomyTable } from '../ui/Tile';

/**
 * Forms tab of a module (docs/ERP-UI.md §6): one section per table with "+ New form" on its title row.
 * Builders see every form (who can use it, fields, updated, order, retire); staff see the forms they may fill.
 */
export function ModuleForms({ tableId }: { tableId: string }) {
  const t = useTranslations('erp');
  const tf = useTranslations('erp.formsUi');
  const rawLocale = useLocale();
  const locale = rawLocale === 'fa' ? 'fa' : 'en';
  const router = useRouter();
  const params = useSearchParams();
  const boot = useErpBoot();
  const viewAs = useViewAs();
  const build = boot.caps.build && !viewAs;
  const here = boot.tables.find((x) => x.id === tableId);
  const mod = boot.modules.find((m) => m.id === here?.module_id);
  const tables = boot.tables.filter((x) => x.module_id === here?.module_id && !x.retired).sort((a, b) => a.position - b.position);
  const [q, setQ] = useState('');
  const [forms, setForms] = useState<Record<string, ErpFormDef[]> | null>(null);
  const [roles, setRoles] = useState<AccessRow[]>([]);
  const [alert, setAlert] = useState<string | null>(null);
  const [creating, setCreating] = useState<{ table: ErpTableSummary; kind: FormKind } | null>(
    () => (params.get('new') === '1' && here && boot.caps.build ? { table: here, kind: 'create' } : null),
  );
  const [retiring, setRetiring] = useState<ErpFormDef | null>(null);
  const [busy, setBusy] = useState(false);

  const tableIds = tables.map((x) => x.id).join(',');
  const [tick, setTick] = useState(0);
  const load = async () => { setTick((n) => n + 1); };

  useEffect(() => {
    if (!build) return;
    let live = true;
    const ids = tableIds.split(',').filter(Boolean);
    void Promise.all(ids.map((id) => listForms(id))).then((rs) => {
      if (!live) return;
      const out: Record<string, ErpFormDef[]> = {};
      rs.forEach((r, i) => { out[ids[i]] = r.ok ? r.data : []; });
      setForms(out);
      const bad = rs.find((r) => !r.ok);
      setAlert(bad && !bad.ok ? erpErrorText(t, bad) : null);
    });
    return () => { live = false; };
  }, [build, tableIds, t, tick]);

  useEffect(() => {
    if (build) void erpAccess(tableId).then((r) => { if (r.ok) setRoles(r.data); });
  }, [build, tableId]);

  const key = q.trim().toLowerCase();
  const match = (f: { name_en: string; name_fa: string | null }) => !key || `${f.name_en} ${f.name_fa ?? ''}`.toLowerCase().includes(key);
  const nf = (n: number) => formatNumber(n, 0, locale);
  const who = (f: ErpFormDef) => (f.access?.restricted
    ? f.access.roles.map((id) => roles.find((r) => r.role_id === id)?.name ?? '—').join(locale === 'fa' ? '، ' : ', ') || '—'
    : tf('whoAll'));
  const fieldsOf = (f: ErpFormDef) => f.items.filter((it) => it.t === 'field').length;
  const kindTag = (k: FormKind) => <Tag tone={k === 'create' ? 'open' : 'neutral'}>{k === 'create' ? t('forms.kindCreate') : t('forms.kindUpdate')}</Tag>;

  async function move(list: ErpFormDef[], from: number, to: number) {
    if (to < 0 || to >= list.length) return;
    const next = [...list];
    next.splice(to, 0, ...next.splice(from, 1));
    for (const [i, f] of next.entries()) {
      if (f.position === i) continue;
      const r = await saveForm({ id: f.id, position: i });
      if (!r.ok) { setAlert(erpErrorText(t, r)); break; }
    }
    await load();
  }

  const newButton = (table: ErpTableSummary) => build && (
    <DropdownMenu.Root>
      <DropdownMenu.Trigger asChild>
        <Button type="button" variant="outline" size="sm" className="max-md:h-11">
          <Plus aria-hidden="true" />
          {tf('newForm')}
        </Button>
      </DropdownMenu.Trigger>
      <DropdownMenu.Portal>
        <DropdownMenu.Content align="end" sideOffset={4} className={menuContent}>
          <DropdownMenu.Label className="px-3 py-1 text-xs text-muted-foreground">{tf('kindLabel')}</DropdownMenu.Label>
          {(['create', 'update'] as const).map((k) => (
            <DropdownMenu.Item key={k} className={menuItem} onSelect={() => setCreating({ table, kind: k })}>
              {k === 'create' ? t('forms.kindCreate') : t('forms.kindUpdate')}
            </DropdownMenu.Item>
          ))}
        </DropdownMenu.Content>
      </DropdownMenu.Portal>
    </DropdownMenu.Root>
  );

  const builderTable = (table: ErpTableSummary, list: ErpFormDef[]) => {
    const shown = list.filter(match);
    if (list.length === 0) return <p className="max-w-prose py-4 text-sm text-muted-foreground max-md:px-3">{tf('empty', { table: erpLabel(table, locale) })}</p>;
    if (shown.length === 0) return <p className="py-4 text-sm text-muted-foreground max-md:px-3">{tf('noMatch', { q })}</p>;
    return (
      <div className="overflow-x-auto">
        <table className={roomyTable}>
          <thead>
            <tr>
              <th scope="col" className="text-start">{tf('colForm')}</th>
              <th scope="col" className="text-start">{tf('colWhat')}</th>
              <th scope="col" className="text-start max-md:hidden">{tf('colWho')}</th>
              <th scope="col" className="text-end max-md:hidden">{tf('colFields')}</th>
              <th scope="col" className="text-start max-md:hidden">{tf('colUpdated')}</th>
              <th scope="col"><span className="sr-only">{tf('open')}</span></th>
            </tr>
          </thead>
          <tbody>
            {shown.map((f) => {
              const i = list.indexOf(f);
              const name = erpLabel(f, locale);
              return (
                <tr key={f.id} className={f.active ? undefined : 'text-muted-foreground'}>
                  <td className="font-medium">
                    <Link href={`/${rawLocale}/erp/forms/${f.id}/edit`} className="relative hover:underline">
                      {name}<LinkPending />
                    </Link>
                    {!f.active && <Tag className="ms-2">{t('common.retired')}</Tag>}
                  </td>
                  <td>{kindTag(f.kind)}</td>
                  <td className="max-md:hidden">{who(f)}</td>
                  <td className="text-end tabular-nums max-md:hidden">{nf(fieldsOf(f))}</td>
                  <td className="tabular-nums max-md:hidden">{formatJalali(f.updated_at.slice(0, 10), locale)}</td>
                  <td>
                    <div className="flex items-center justify-end gap-1">
                      {f.active && (
                        <Button asChild variant="ghost" size="sm" className="max-md:h-11">
                          <Link href={`/${rawLocale}/erp/f/${f.id}`} className="relative" aria-label={`${tf('open')}: ${name}`}>
                            {tf('open')}<LinkPending />
                          </Link>
                        </Button>
                      )}
                      <DropdownMenu.Root>
                        <DropdownMenu.Trigger aria-label={tf('menu', { name })}
                          className="inline-flex size-8 items-center justify-center rounded-sm text-muted-foreground outline-none hover:bg-band focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-11">
                          <MoreHorizontal className="size-4" aria-hidden="true" />
                        </DropdownMenu.Trigger>
                        <DropdownMenu.Portal>
                          <DropdownMenu.Content align="end" sideOffset={4} className={menuContent}>
                            <DropdownMenu.Item className={menuItem} onSelect={() => router.push(`/${rawLocale}/erp/forms/${f.id}/edit`)}>{t('forms.edit')}</DropdownMenu.Item>
                            <DropdownMenu.Item className={menuItem} disabled={i === 0} onSelect={() => void move(list, i, i - 1)}>{t('build.moveUp')}</DropdownMenu.Item>
                            <DropdownMenu.Item className={menuItem} disabled={i === list.length - 1} onSelect={() => void move(list, i, i + 1)}>{t('build.moveDown')}</DropdownMenu.Item>
                            {f.active
                              ? <DropdownMenu.Item className={cn(menuItem, 'text-destructive')} onSelect={() => setRetiring(f)}>{t('common.retire')}</DropdownMenu.Item>
                              : <DropdownMenu.Item className={menuItem} onSelect={async () => {
                                const r = await retireForm(f.id, true);
                                if (r.ok) await load(); else setAlert(erpErrorText(t, r));
                              }}>{t('common.restore')}</DropdownMenu.Item>}
                          </DropdownMenu.Content>
                        </DropdownMenu.Portal>
                      </DropdownMenu.Root>
                    </div>
                  </td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
    );
  };

  const staffList = (list: ErpFormSummary[]) => (
    <ul className="divide-y divide-border">
      {list.map((f) => (
        <li key={f.id}>
          <Link href={`/${rawLocale}/erp/f/${f.id}`}
            className="relative flex min-h-12 items-center gap-3 px-1 py-2 outline-none hover:bg-band focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:px-3">
            <span className="min-w-0 flex-1 truncate font-medium">{erpLabel(f, locale)}</span>
            {kindTag(f.kind)}
            <span className="text-sm text-primary">{tf('open')}</span>
            <LinkPending />
          </Link>
        </li>
      ))}
    </ul>
  );

  const total = build
    ? Object.values(forms ?? {}).reduce((n, l) => n + l.length, 0)
    : boot.forms.filter((f) => f.active && tables.some((x) => x.id === f.table_id)).length;

  return (
    <div className="flex min-h-0 flex-1 flex-col overflow-y-auto">
      <div className="mx-auto flex w-full max-w-6xl flex-col gap-2 px-4 py-5 md:px-6">
        <div className="flex flex-wrap items-center gap-3">
          <h1 className="text-xl font-semibold">{tf('title', { module: mod ? erpLabel(mod, locale) : '' })}</h1>
          <Tag tone="open">{nf(total)}</Tag>
          <div className="relative ms-auto w-full sm:w-64">
            <Search className="pointer-events-none absolute start-2.5 top-1/2 size-4 -translate-y-1/2 text-muted-foreground" aria-hidden="true" />
            <input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder={tf('find')} aria-label={tf('find')}
              className="h-9 w-full rounded-md border border-input bg-background ps-8 pe-2 text-sm outline-none focus-visible:border-ring focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:h-11" />
          </div>
        </div>
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        {tables.map((table) => {
          const staffForms = boot.forms.filter((f) => f.table_id === table.id && f.active && match(f)).sort((a, b) => a.position - b.position);
          if (!build && staffForms.length === 0) return null;
          const list = forms?.[table.id];
          return (
            <Section
              key={table.id}
              prefKey={`forms-${table.id}`}
              title={erpLabel(table, locale)}
              count={nf(build ? list?.length ?? 0 : staffForms.length)}
              meta={table.counts ? t('grid.records', { n: nf(table.counts.rows) }) : undefined}
              action={newButton(table)}
              defaultOpen={table.id === tableId}
              flush
            >
              {build ? (list ? builderTable(table, list) : <p className="py-4 text-sm text-muted-foreground">…</p>) : staffList(staffForms)}
            </Section>
          );
        })}
        {!build && total === 0 && <p className="text-sm text-muted-foreground">{tf('staffEmpty', { module: mod ? erpLabel(mod, locale) : '' })}</p>}
      </div>

      {creating && (
        <NameDialog
          open
          onOpenChange={(o) => { if (!o) setCreating(null); }}
          title={`${tf('newTitle', { table: erpLabel(creating.table, locale) })} · ${creating.kind === 'create' ? t('forms.kindCreate') : t('forms.kindUpdate')}`}
          submitLabel={t('home.create')}
          example={t('forms.nameExample')}
          onSubmit={async (v: NameValue) => {
            const id = newId();
            const r = await saveForm({ id, table_id: creating.table.id, kind: creating.kind, ...v });
            if (r.ok) router.push(`/${rawLocale}/erp/forms/${id}/edit`);
            return r;
          }}
        />
      )}
      {retiring && (
        <ConfirmDialog
          open
          onOpenChange={(o) => { if (!o) setRetiring(null); }}
          title={t('forms.retireTitle', { name: erpLabel(retiring, locale) })}
          intro={t('forms.retireBody')}
          confirmLabel={t('common.retire')}
          destructive
          pending={busy}
          onConfirm={async () => {
            setBusy(true);
            const r = await retireForm(retiring.id, false);
            setBusy(false);
            setRetiring(null);
            if (r.ok) await load(); else setAlert(erpErrorText(t, r));
          }}
        />
      )}
    </div>
  );
}
