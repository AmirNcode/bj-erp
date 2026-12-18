'use client';

import { useState } from 'react';
import { usePathname, useRouter, useSearchParams } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogDescription, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { moveField, moveFields, retireField, retireTable, saveTable, setPrimary } from '@/lib/actions/erp';
import { orderMoves } from '@/lib/erp/columnMove';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { erpLabel } from '@/lib/erp/format';
import type { ErpError, ErpField, ErpResult } from '@/lib/erp/types';
import { ModalContent } from '../ErpModal';
import { NameDialog, type NameValue } from '../NameDialog';
import type { TableCtx } from '../grid/types';
import { AccessDialog } from './AccessDialog';
import { ChangeTypeDialog } from './ChangeTypeDialog';
import { ColumnMenu, type ColumnAction } from './ColumnMenu';
import { FieldDialog } from './FieldDialog';
import { AutomationsList } from './AutomationsList';
import { FormsList } from './FormsList';
import { RetiredFields } from './RetiredFields';
import { TableWorkDialog } from './TableWorkDialog';
import { TableMenu, type TableAction } from './TableMenu';
import { sectionPath } from '@/lib/erp/sections';

type Dlg =
  | { kind: 'add-field' }
  | { kind: 'edit-field'; f: ErpField }
  | { kind: 'change-type'; f: ErpField }
  | { kind: 'retire-field'; f: ErpField }
  | { kind: 'rename-table' | 'access' | 'forms' | 'automations' | 'work' | 'retired-fields' | 'retire-table' };

export type BuilderUi = {
  tableMenu: React.ReactNode;
  addFieldButton: React.ReactNode;
  addField?: () => void;
  headerMenu?: (f: ErpField) => React.ReactNode;
  editColumn?: (f: ErpField) => void;
  moveColumn?: (fieldId: string, to: number) => Promise<void>;
  orderColumns?: (ids: string[]) => Promise<string | null>;
  dialogs: React.ReactNode;
};

/** Builder-only controls of a table (fields, type change, access, table admin). All empty unless `ctx.canBuild`. */
export function useBuilderUi(ctx: TableCtx, openRow?: (rowId: string) => void): BuilderUi {
  const t = useTranslations('erp');
  const rawLocale = useLocale();
  const router = useRouter();
  const params = useSearchParams();
  const pathname = usePathname();
  // ERP home tile menus open a tool here with ?tool=work | retired-fields.
  const tool = params.get('tool');
  const [dlg, setDlg] = useState<Dlg | null>(() =>
    tool === 'work' ? { kind: 'work' } : tool === 'retired-fields' ? { kind: 'retired-fields' } : null);
  const [menuError, setMenuError] = useState<string | null>(null);
  const close = () => {
    setDlg(null);
    if (tool) {
      const next = new URLSearchParams(params.toString());
      next.delete('tool');
      const qs = next.toString();
      router.replace(qs ? `${pathname}?${qs}` : pathname, { scroll: false });
    }
  };
  const table = ctx.table;

  if (!ctx.canBuild) return { tableMenu: null, addFieldButton: null, dialogs: null };
  const addField = () => setDlg({ kind: 'add-field' });

  const afterWrite = async (r: ErpResult<unknown>) => {
    if (r.ok) { setMenuError(null); await ctx.reloadTable(); }
    else setMenuError(erpErrorText(t, r));
  };

  const onColumn = (f: ErpField, a: ColumnAction) => {
    if (a === 'edit') setDlg({ kind: 'edit-field', f });
    else if (a === 'change-type') setDlg({ kind: 'change-type', f });
    else if (a === 'retire') setDlg({ kind: 'retire-field', f });
    else if (a === 'hide') ctx.hideField(f.id);
    else if (a === 'primary') void setPrimary(table.id, f.id).then(afterWrite);
  };

  const onTable = (a: TableAction) => {
    if (a === 'restore') void retireTable(table.id, false).then(async (r) => { await afterWrite(r); router.refresh(); });
    // Access, Forms and Automations are sections of the table page now.
    else if (a === 'access' || a === 'forms' || a === 'automations') router.push(`/${rawLocale}${sectionPath(table.id, a)}`);
    else setDlg({ kind: a === 'rename' ? 'rename-table' : a === 'retire' ? 'retire-table' : a });
  };

  const tableMenu = (
    <>
      <TableMenu retired={table.retired} onAction={onTable} />
      {menuError && <span role="alert" className="text-sm text-destructive">{menuError}</span>}
    </>
  );
  const addFieldButton = (
    <Button type="button" variant="outline" onClick={() => setDlg({ kind: 'add-field' })} className="max-md:h-11">
      <Plus aria-hidden="true" />
      {t('build.addField')}
    </Button>
  );
  const headerMenu = (f: ErpField) => <ColumnMenu ctx={ctx} field={f} onAction={(a) => onColumn(f, a)} />;
  const editColumn = (f: ErpField) => setDlg({ kind: 'edit-field', f });
  const moveColumn = async (fieldId: string, to: number) => { await afterWrite(await moveField(fieldId, to)); };
  const orderColumns = async (ids: string[]) => {
    const r = await moveFields(orderMoves(table.fields, ids));
    await ctx.reloadTable(); // also after an error: some of the moves may be saved
    return r.ok ? null : erpErrorText(t, r);
  };

  const dialogs = (
    <>
      <FieldDialog
        key={dlg?.kind === 'edit-field' ? dlg.f.id : 'add'}
        open={dlg?.kind === 'add-field' || dlg?.kind === 'edit-field'}
        onOpenChange={(o) => { if (!o) close(); }}
        ctx={ctx}
        field={dlg?.kind === 'edit-field' ? dlg.f : undefined}
      />
      {dlg?.kind === 'change-type' && (
        <ChangeTypeDialog key={dlg.f.id} open onOpenChange={(o) => { if (!o) close(); }} ctx={ctx} field={dlg.f} onOpenRow={openRow} />
      )}
      {dlg?.kind === 'access' && <AccessDialog open onOpenChange={(o) => { if (!o) close(); }} ctx={ctx} />}
      {dlg?.kind === 'forms' && <FormsList open onOpenChange={(o) => { if (!o) close(); }} ctx={ctx} />}
      {dlg?.kind === 'automations' && <AutomationsList open onOpenChange={(o) => { if (!o) close(); }} ctx={ctx} />}
      {dlg?.kind === 'work' && <TableWorkDialog open onOpenChange={(o) => { if (!o) close(); }} ctx={ctx} />}
      <RetiredFields open={dlg?.kind === 'retired-fields'} onOpenChange={(o) => { if (!o) close(); }} ctx={ctx} />
      <NameDialog
        key={`rename-${table.schema_version}`}
        open={dlg?.kind === 'rename-table'}
        onOpenChange={(o) => { if (!o) close(); }}
        title={t('build.renameTable')}
        submitLabel={t('common.save')}
        initial={{ name_fa: table.name_fa, name_en: table.name_en }}
        example={t('home.tableExample')}
        onSubmit={async (v: NameValue) => {
          const r = await saveTable({ id: table.id, module_id: table.module_id, ...v });
          if (r.ok) { await ctx.reloadTable(); router.refresh(); }
          return r;
        }}
      />
      <ConfirmDialog
        open={dlg?.kind === 'retire-field'}
        onClose={close}
        title={dlg?.kind === 'retire-field' ? t('build.retireFieldTitle', { name: erpLabel(dlg.f, ctx.locale) }) : ''}
        body={t('build.retireFieldBody')}
        confirmLabel={t('build.retireField')}
        blocker={dlg?.kind === 'retire-field' ? retireBlocker(ctx, dlg.f, t) : null}
        onConfirm={async () => {
          if (dlg?.kind !== 'retire-field') return null;
          const r = await retireField(dlg.f.id, false);
          if (r.ok) await ctx.reloadTable();
          return r;
        }}
      />
      <ConfirmDialog
        open={dlg?.kind === 'retire-table'}
        onClose={close}
        title={t('build.retireTableTitle', { name: erpLabel(table, ctx.locale) })}
        body={t('build.retireTableBody')}
        confirmLabel={t('build.retireTable')}
        blocker={null}
        onConfirm={async () => {
          const r = await retireTable(table.id, true);
          if (r.ok) router.push(`/${rawLocale}/erp`);
          return r;
        }}
      />
    </>
  );

  return { tableMenu, addFieldButton, addField, headerMenu, editColumn, moveColumn, orderColumns, dialogs };
}

type T = ReturnType<typeof useTranslations>;

/** A field that cannot be retired: the primary field, or a currency field an active money field uses. */
function retireBlocker(ctx: TableCtx, f: ErpField, t: T): string | null {
  if (f.id === ctx.table.primary_field_id) return t('errors.primary_retire');
  const users = ctx.table.fields.filter((x) => x.active && x.type === 'money' && x.config.currency_field_id === f.id);
  if (f.type === 'currency' && users.length > 0) {
    return t('errors.currency_in_use', { names: users.map((u) => erpLabel(u, ctx.locale)).join('، ') });
  }
  return null;
}

function ConfirmDialog({ open, onClose, title, body, confirmLabel, blocker, onConfirm }: {
  open: boolean; onClose: () => void; title: string; body: string; confirmLabel: string; blocker: string | null;
  onConfirm: () => Promise<ErpResult<unknown> | null>;
}) {
  const t = useTranslations('erp');
  const [pending, setPending] = useState(false);
  const [alert, setAlert] = useState<string | null>(null);
  const finish = (o: boolean) => { if (!o) { setAlert(null); onClose(); } };
  return (
    <Dialog open={open} onOpenChange={finish}>
      <ModalContent>
        <DialogHeader>
          <DialogTitle>{title}</DialogTitle>
          <DialogDescription>{blocker ?? body}</DialogDescription>
        </DialogHeader>
        {alert && <p role="alert" className="text-sm text-destructive">{alert}</p>}
        <DialogFooter>
          <Button variant="outline" onClick={() => finish(false)}>{blocker ? t('common.close') : t('common.cancel')}</Button>
          {!blocker && (
            <Button
              variant="destructive"
              pending={pending}
              onClick={async () => {
                setPending(true);
                const r = await onConfirm();
                setPending(false);
                if (!r) return;
                if (r.ok) finish(false);
                else setAlert(erpErrorText(t, r as { ok: false } & ErpError));
              }}
            >
              {confirmLabel}
            </Button>
          )}
        </DialogFooter>
      </ModalContent>
    </Dialog>
  );
}
