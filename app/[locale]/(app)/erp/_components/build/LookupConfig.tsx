'use client';

import { useEffect, useState } from 'react';
import { useTranslations } from 'next-intl';
import { erpTable } from '@/lib/actions/erp';
import { erpErrorText } from '@/lib/erp/fieldForm';
import { fieldName } from '@/lib/erp/format';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { nativeSelectClass } from '@/lib/native-select';
import { lookupTargets } from '@/lib/erp/links';
import type { ErpField } from '@/lib/erp/types';

/** Fields of the table a link field points at (loaded once per target; the admin can read every table). */
export function useTargetFields(linkField: ErpField | undefined): { fields: ErpField[] | null; error: string | null } {
  const t = useTranslations('erp');
  const target = linkField?.config.target_table_id;
  const [state, setState] = useState<{ target?: string; fields: ErpField[] | null; error: string | null }>({ fields: null, error: null });
  useEffect(() => {
    if (!target) return;
    let live = true;
    erpTable(target).then((r) => {
      if (!live) return;
      setState(r.ok ? { target, fields: r.data.fields, error: null } : { target, fields: null, error: erpErrorText(t, r) });
    });
    return () => { live = false; };
  }, [target, t]);
  if (!target || state.target !== target) return { fields: null, error: null };
  return { fields: state.fields, error: state.error };
}

/** "Through": this table's active link fields. */
export function ThroughSelect({ id, links, value, onChange, locale, error }: {
  id: string; links: ErpField[]; value: string; onChange: (v: string) => void; locale: 'fa' | 'en'; error?: string | null;
}) {
  const t = useTranslations('erp.build');
  if (links.length === 0) {
    return (
      <div className="grid gap-1.5">
        <p className="text-sm text-muted-foreground">{t('needLink')}</p>
        {error && <p id={`${id}-through-err`} className="text-sm text-destructive">{error}</p>}
      </div>
    );
  }
  return (
    <div className="grid gap-1.5">
      <label htmlFor={`${id}-through`} className="text-sm font-medium">{t('through')}</label>
      <select id={`${id}-through`} value={value} onChange={(e) => onChange(e.target.value)}
        aria-invalid={error ? true : undefined} aria-describedby={error ? `${id}-through-err` : undefined}
        className={`${nativeSelectClass} ${FIELD_W.name} max-md:h-11`}>
        <option value="">—</option>
        {links.map((f) => <option key={f.id} value={f.id}>{fieldName(f, locale)}</option>)}
      </select>
      {error && <p id={`${id}-through-err`} className="text-sm text-destructive">{error}</p>}
    </div>
  );
}

export function TargetSelect({ id, label, options, loading, loadError, value, onChange, locale, error, hidden }: {
  id: string; label: string; options: ErpField[]; loading: boolean; loadError: string | null; value: string;
  onChange: (v: string) => void; locale: 'fa' | 'en'; error?: string | null; hidden?: boolean;
}) {
  if (hidden) return null;
  return (
    <div className="grid gap-1.5">
      <label htmlFor={id} className="text-sm font-medium">{label}</label>
      {loading ? (
        <div aria-busy="true" className={`${FIELD_W.name} h-9 animate-pulse rounded-md bg-muted max-md:h-11`} />
      ) : (
        <select id={id} value={value} onChange={(e) => onChange(e.target.value)}
          aria-invalid={error ? true : undefined} aria-describedby={error ? `${id}-err` : undefined}
          className={`${nativeSelectClass} ${FIELD_W.name} max-md:h-11`}>
          <option value="">—</option>
          {options.map((f) => <option key={f.id} value={f.id}>{fieldName(f, locale)}</option>)}
        </select>
      )}
      {loadError && <p className="text-sm text-destructive">{loadError}</p>}
      {error && <p id={`${id}-err`} className="text-sm text-destructive">{error}</p>}
    </div>
  );
}

/** Lookup settings: link field + the target table's field to show. */
export function LookupConfig({ id, links, linkId, onLink, targetId, onTarget, locale, error }: {
  id: string; links: ErpField[]; linkId: string; onLink: (v: string) => void; targetId: string; onTarget: (v: string) => void;
  locale: 'fa' | 'en'; error?: string | null;
}) {
  const t = useTranslations('erp.build');
  const link = links.find((f) => f.id === linkId);
  const { fields, error: loadError } = useTargetFields(link);
  return (
    <>
      <ThroughSelect id={id} links={links} value={linkId} onChange={(v) => { onLink(v); onTarget(''); }} locale={locale}
        error={link ? null : error} />
      {link && (
        <TargetSelect id={`${id}-show`} label={t('show')} options={lookupTargets(fields ?? [])} loading={!fields && !loadError}
          loadError={loadError} value={targetId} onChange={onTarget} locale={locale} error={error} />
      )}
    </>
  );
}
