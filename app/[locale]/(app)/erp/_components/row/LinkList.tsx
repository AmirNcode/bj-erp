'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { Loader2, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { erpLinkOptions } from '@/lib/actions/erp';
import { erpLabel } from '@/lib/erp/format';
import { linkRefLabel, linkSaveValue } from '@/lib/erp/links';
import type { ErpField, ErpRow, LinkDelta, LinkRef, LinkValue } from '@/lib/erp/types';
import { cn } from '@/lib/utils';
import { LinkPicker } from '../grid/editors/LinkPicker';
import type { TableCtx } from '../grid/types';


/** What the list shows on top of the server value: rows appended by "Show all", or a local order. */
type Local = { base: LinkValue | undefined; extra: LinkRef[]; order: string[] | null };

/**
 * One link field in the row panel (spec §7): chips that open the linked row, remove buttons, Add,
 * owner-side reorder (drag, Alt+Up / Alt+Down) and, on the reverse side, "Show all" past the 50 rows held.
 * `save` runs one `{ link: true }` save; the server row's `computed` then replaces the list.
 */
export function LinkList({ row, field, ctx, readOnly, saving, save, onOpenLinked }: {
  row: ErpRow; field: ErpField; ctx: TableCtx; readOnly: boolean; saving: boolean;
  save: (value: string[] | LinkDelta) => Promise<unknown>;
  onOpenLinked: (rowId: string, tableId: string) => void;
}) {
  const t = useTranslations('erp');
  const owner = field.config.owner === true;
  const target = field.config.target_table_id ? ctx.table.linked[field.config.target_table_id] : undefined;
  const primary = target?.fields.find((f) => f.id === target.primary_field_id);
  const raw = row.computed?.[field.id];
  const value = raw && typeof raw === 'object' && !Array.isArray(raw) && 'rows' in raw ? (raw as LinkValue) : undefined;
  const lctx = { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places: ctx.places };

  const [local, setLocal] = useState<Local>({ base: value, extra: [], order: null });
  const [adding, setAdding] = useState(false);
  const [paging, setPaging] = useState(false);
  const [pageFailed, setPageFailed] = useState(false);
  const [dragId, setDragId] = useState<string | null>(null);
  // A new server value drops the appended rows and the local order (back to the first 50).
  const cur = local.base === value ? local : { base: value, extra: [], order: null };

  const held = [...(value?.rows ?? []), ...cur.extra];
  const byId = new Map(held.map((r) => [r.id, r]));
  const shown: LinkRef[] = cur.order ? cur.order.flatMap((id) => byId.get(id) ?? []) : held;
  const total = value?.total ?? 0;
  const canEdit = !readOnly && !target?.retired;
  const name = (r: LinkRef) => linkRefLabel(r, primary, lctx);

  const showAll = async () => {
    setPaging(true);
    setPageFailed(false);
    const r = await erpLinkOptions(field.id, '', held.length, row.id, true);
    setPaging(false);
    if (!r.ok) { setPageFailed(true); return; }
    const seen = new Set(held.map((x) => x.id));
    const add = r.data.rows.filter((o) => !seen.has(o.id)).map(({ id, p, auto_no }) => ({ id, p, auto_no }));
    setLocal({ ...cur, base: value, extra: [...cur.extra, ...add] });
  };

  const remove = (id: string) => {
    if (owner) void save(shown.filter((r) => r.id !== id).map((r) => r.id));
    else void save({ added: [], removed: [id] });
  };

  const move = (id: string, to: number) => {
    const ids = shown.map((r) => r.id);
    const from = ids.indexOf(id);
    if (from < 0 || to < 0 || to >= ids.length || from === to) return;
    ids.splice(to, 0, ids.splice(from, 1)[0]);
    setLocal({ ...cur, base: value, order: ids });
    void save(ids);
  };

  const onChipKey = (e: React.KeyboardEvent, id: string) => {
    if (!owner || !canEdit || !e.altKey) return;
    const i = shown.findIndex((r) => r.id === id);
    if (e.key === 'ArrowUp') { e.preventDefault(); move(id, i - 1); }
    else if (e.key === 'ArrowDown') { e.preventDefault(); move(id, i + 1); }
  };

  return (
    <div className="grid gap-1.5">
      <div className="flex items-center gap-2">
        <span className="text-sm font-medium">{erpLabel(field, ctx.locale)}</span>
        {saving && (
          <span role="status" className="inline-flex items-center text-muted-foreground">
            <Loader2 className="size-3.5 motion-safe:animate-spin" aria-hidden="true" />
            <span className="sr-only">{t('edit.saving')}</span>
          </span>
        )}
      </div>
      {shown.length === 0 && <p className="text-sm text-muted-foreground">—</p>}
      {shown.length > 0 && (
        <ul className="flex flex-wrap gap-1.5">
          {shown.map((r) => (
            <li
              key={r.id}
              draggable={owner && canEdit}
              onDragStart={() => setDragId(r.id)}
              onDragEnd={() => setDragId(null)}
              onDragOver={(e) => { if (dragId) e.preventDefault(); }}
              onDrop={(e) => {
                e.preventDefault();
                if (dragId && dragId !== r.id) move(dragId, shown.findIndex((x) => x.id === r.id));
                setDragId(null);
              }}
              className={cn(
                'inline-flex items-center rounded-sm bg-secondary text-sm',
                owner && canEdit && 'cursor-grab',
                dragId === r.id && 'opacity-50',
                target?.retired && 'text-muted-foreground',
              )}
            >
              <button
                type="button"
                aria-label={t('links.open', { name: name(r) })}
                aria-keyshortcuts={owner && canEdit ? 'Alt+ArrowUp Alt+ArrowDown' : undefined}
                onClick={() => target && onOpenLinked(r.id, target.id)}
                onKeyDown={(e) => onChipKey(e, r.id)}
                className="min-h-8 max-w-[16rem] truncate rounded-sm px-2 text-start outline-none focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:min-h-11"
              >
                {name(r)}
              </button>
              {canEdit && (
                <button
                  type="button"
                  aria-label={t('links.remove', { name: name(r) })}
                  onClick={() => remove(r.id)}
                  disabled={saving}
                  className="inline-flex size-8 items-center justify-center rounded-sm outline-none hover:bg-accent focus-visible:ring-[3px] focus-visible:ring-ring/50 max-md:size-11"
                >
                  <X className="size-3.5" aria-hidden="true" />
                </button>
              )}
            </li>
          ))}
        </ul>
      )}
      {owner && canEdit && shown.length > 1 && <p className="text-xs text-muted-foreground">{t('links.reorderHint')}</p>}
      {!owner && total > held.length && (
        <Button type="button" variant="outline" size="sm" pending={paging} onClick={showAll} className="justify-self-start max-md:h-11">
          {t('links.showAll', { n: total })}
        </Button>
      )}
      {pageFailed && <p role="alert" className="text-sm text-destructive">{t('grid.loadError')}</p>}
      {canEdit && !adding && (
        <Button type="button" variant="outline" size="sm" onClick={() => setAdding(true)} disabled={saving} className="justify-self-start max-md:h-11">
          {t('links.add')}
        </Button>
      )}
      {canEdit && adding && (
        <LinkPicker
          field={field}
          target={target}
          rowId={row.id}
          selected={held}
          multiple={field.config.multiple === true}
          locale={ctx.locale}
          people={ctx.people}
          currencies={ctx.currencies}
          canClear={owner || total <= held.length}
          onCancel={() => setAdding(false)}
          onDone={(r) => {
            setAdding(false);
            if (r.added.length === 0 && r.removed.length === 0) return;
            void save(owner ? linkSaveValue(field, held.map((x) => x.id), r.ids) : { added: r.added, removed: r.removed });
          }}
        />
      )}
    </div>
  );
}
