'use client';

/**
 * FR-100: Excel export / import of the Record fields table. The file is read in the browser (no
 * upload); parseFieldSheet previews it, then only the new / changed rows go to the server, which
 * checks everything again and saves all or nothing.
 */

import { useRef, useState } from 'react';
import { useRouter } from 'next/navigation';
import { useLocale, useTranslations } from 'next-intl';
import { toast } from 'sonner';
import { Download, Upload } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Dialog, DialogHeader, DialogTitle, DialogDescription } from '@/components/ui/dialog';
import { saveSalesFields } from '@/lib/actions/sales';
import {
  exportRows, inactiveWrites, parseFieldSheet, withoutInactive, type FieldImportItem, type FieldIoLabels,
} from '@/lib/sales/fieldImport';
import type { Bootstrap, FieldSaveCode } from '@/lib/sales/types';
import { readXlsx, writeXlsx } from '@/lib/sales/xlsx';
import { useViewAs } from '../../_components/ViewAsContext';
import { ModalContent } from './parts';

const MAX_BYTES = 5 * 1024 * 1024;
const KINDS = ['new', 'update', 'unchanged', 'builtin', 'error'] as const;

type Preview = { items: FieldImportItem[]; counts: Record<FieldImportItem['kind'], number> };
type RowProblem = { row: number; message: string };

export function FieldsIo({ boot, labels }: { boot: Bootstrap; labels: FieldIoLabels }) {
  const t = useTranslations('sales.settings');
  const tSales = useTranslations('sales');
  const locale = useLocale();
  const router = useRouter();
  const viewAs = useViewAs();
  const input = useRef<HTMLInputElement>(null);
  const [open, setOpen] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [preview, setPreview] = useState<Preview | null>(null);
  const [saveErrors, setSaveErrors] = useState<RowProblem[]>([]);
  const [pending, setPending] = useState(false);
  // Rows marked inactive in the file wait for the user's yes / no before anything is saved.
  const [askInactive, setAskInactive] = useState(false);

  if (!boot.caps.fields_io) return null;
  const rfpDefs = boot.fields.filter((d) => d.entity === 'rfp');
  const lang = locale === 'fa' ? 'fa' : 'en';
  const viewing = viewAs !== null;

  function download() {
    const bytes = writeXlsx('Record fields', exportRows(rfpDefs, labels, lang));
    const url = URL.createObjectURL(new Blob([bytes.buffer as ArrayBuffer], { type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' }));
    const a = document.createElement('a');
    a.href = url;
    a.download = `record-fields-${new Date().toISOString().slice(0, 10)}.xlsx`;
    a.click();
    URL.revokeObjectURL(url);
  }

  function reset() {
    setError(null);
    setPreview(null);
    setSaveErrors([]);
    setAskInactive(false);
    if (input.current) input.current.value = '';
  }

  function close() {
    setOpen(false);
    reset();
  }

  async function choose(file: File | undefined) {
    reset();
    if (!file) return;
    if (!file.name.toLowerCase().endsWith('.xlsx')) return setError(t('fieldsIo.err.notXlsx'));
    if (file.size > MAX_BYTES) return setError(t('fieldsIo.err.tooLarge'));
    let rows;
    try {
      rows = readXlsx(new Uint8Array(await file.arrayBuffer()))[0]?.rows;
    } catch {
      rows = undefined;
    }
    if (!rows) return setError(t('fieldsIo.err.notXlsx'));
    const out = parseFieldSheet(rows, rfpDefs, labels);
    if (out.fileError) return setError(t(`fieldsIo.err.${out.fileError}`));
    setPreview({ items: out.items, counts: out.counts });
  }

  const writes = preview?.items.filter((i) => i.kind === 'new' || i.kind === 'update') ?? [];
  const errorItems = preview?.items.filter((i) => i.kind === 'error') ?? [];
  const nothing = !!preview && writes.length === 0;
  const blocked = !preview || errorItems.length > 0 || nothing || viewing;

  const inactive = inactiveWrites(writes);
  const fieldName = (i: FieldImportItem) => {
    const def = i.input?.id ? rfpDefs.find((d) => d.id === i.input!.id) : undefined;
    const fa = i.input?.label_fa ?? def?.label_fa ?? '';
    const en = i.input?.label_en ?? def?.label_en ?? '';
    return (lang === 'fa' ? fa || en : en || fa) || String(i.row);
  };

  function start() {
    if (!preview || blocked) return;
    if (inactive.length > 0) return setAskInactive(true);
    void run(writes);
  }

  async function run(rows: FieldImportItem[]) {
    if (rows.length === 0) return close();
    const inputs = rows.map((i) => i.input!);
    const rowOf = rows.map((i) => i.row);
    setPending(true);
    setSaveErrors([]);
    try {
      const res = await saveSalesFields(inputs, true);
      if (!res.ok) return void toast.error(res.error);
      if (!res.data.ok) {
        return setSaveErrors(res.data.errors.map((e) => ({
          row: rowOf[e.index] ?? 0,
          message: t(`err.${e.code satisfies FieldSaveCode}`),
        })));
      }
      toast.success(t('fieldsIo.done', { added: res.data.added, updated: res.data.updated }));
      close();
      router.refresh();
    } finally {
      // The confirm panel stays up while saving, so the pressed Yes / No button shows the spinner.
      setPending(false);
      setAskInactive(false);
    }
  }

  return (
    <>
      <Button size="sm" variant="outline" onClick={download} data-testid="sales-fields-export">
        <Download className="size-4" aria-hidden />
        {t('fieldsIo.export')}
      </Button>
      <Button size="sm" variant="outline" disabled={viewing} onClick={() => setOpen(true)} data-testid="sales-fields-import">
        <Upload className="size-4" aria-hidden />
        {t('fieldsIo.import')}
      </Button>
      {open ? (
        <Dialog open onOpenChange={(o) => { if (!o) close(); }}>
          <ModalContent className="max-h-[90dvh] overflow-y-auto sm:max-w-2xl" data-testid="sales-fields-import-dialog">
            <DialogHeader>
              <DialogTitle>{t('fieldsIo.title')}</DialogTitle>
              <DialogDescription>{t('fieldsIo.intro')}</DialogDescription>
            </DialogHeader>
            <div className="space-y-4">
              <div>
                <Button variant="outline" onClick={() => input.current?.click()} disabled={pending}>
                  <Upload className="size-4" aria-hidden />
                  {t('fieldsIo.choose')}
                </Button>
                <input ref={input} type="file" accept=".xlsx" className="hidden" data-testid="sales-fields-import-file"
                  onChange={(e) => void choose(e.target.files?.[0])} />
              </div>
              {error ? <p role="alert" className="text-sm text-destructive" data-testid="sales-fields-import-error">{error}</p> : null}
              {preview ? (
                <>
                  <p className="text-sm" data-testid="sales-fields-import-counts">
                    {KINDS.map((k, i) => (
                      <span key={k}>
                        {i > 0 ? ' · ' : ''}
                        <span data-testid={`sales-fields-import-count-${k}`}>{t(`fieldsIo.count.${k}`, { n: preview.counts[k] })}</span>
                      </span>
                    ))}
                  </p>
                  {errorItems.length > 0 ? (
                    <ul className="space-y-1 text-sm text-destructive">
                      {errorItems.map((i) => (
                        <li key={i.row}>{t('fieldsIo.rowError', { row: i.row, message: t(`fieldsIo.err.${i.error}`) })}</li>
                      ))}
                    </ul>
                  ) : null}
                  {saveErrors.length > 0 ? (
                    <ul role="alert" className="space-y-1 text-sm text-destructive" data-testid="sales-fields-import-save-errors">
                      {saveErrors.map((e, n) => <li key={n}>{t('fieldsIo.rowError', { row: e.row, message: e.message })}</li>)}
                    </ul>
                  ) : null}
                  {nothing && errorItems.length === 0 ? <p className="text-sm text-muted-foreground">{t('fieldsIo.nothing')}</p> : null}
                </>
              ) : null}
              {askInactive ? (
                <div role="alertdialog" aria-labelledby="sales-fields-inactive-q" className="space-y-3 border border-amber-300 bg-amber-50 p-3" data-testid="sales-fields-import-inactive">
                  <p id="sales-fields-inactive-q" className="text-sm font-medium">{t('fieldsIo.inactive.question', { n: inactive.length })}</p>
                  <ul className="list-disc space-y-0.5 ps-5 text-sm">
                    {inactive.map((i) => <li key={i.row}>{fieldName(i)}</li>)}
                  </ul>
                  <div className="flex flex-wrap gap-2">
                    <Button pending={pending} disabled={pending} onClick={() => void run(writes)} data-testid="sales-fields-import-inactive-yes">
                      {t('fieldsIo.inactive.yes')}
                    </Button>
                    <Button variant="outline" pending={pending} disabled={pending} onClick={() => void run(withoutInactive(writes))} data-testid="sales-fields-import-inactive-no">
                      {t('fieldsIo.inactive.no')}
                    </Button>
                  </div>
                </div>
              ) : null}
              <div className="flex gap-2">
                {askInactive ? null : (
                  <Button pending={pending} disabled={blocked || pending} onClick={start} data-testid="sales-fields-import-run">
                    {t('fieldsIo.run')}
                  </Button>
                )}
                <Button variant="outline" disabled={pending} onClick={close}>{tSales('cancel')}</Button>
              </div>
            </div>
          </ModalContent>
        </Dialog>
      ) : null}
    </>
  );
}
