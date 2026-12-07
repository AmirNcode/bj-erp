'use client';

import { useTranslations } from 'next-intl';
import { useErpBoot } from '../ErpBootContext';
import { fieldName } from '@/lib/erp/format';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { nativeSelectClass } from '@/lib/native-select';
import { linkTargetGroups } from './linkTargets';

/** Link settings: target table (new fields only) and "Allow several rows". */
export function LinkConfig({ id, hostId, edit, target, onTarget, multiple, onMultiple, error, multipleError, locale, hostName }: {
  id: string; hostId: string; edit: boolean; target: string; onTarget: (id: string) => void;
  multiple: boolean; onMultiple: (b: boolean) => void; error?: string | null; multipleError?: string | null;
  locale: 'fa' | 'en'; hostName: string;
}) {
  const t = useTranslations('erp.build');
  const { modules, tables } = useErpBoot();
  const groups = linkTargetGroups(modules, tables, hostId);
  const targetTable = tables.find((x) => x.id === target);
  const tn = targetTable ? fieldName(targetTable, locale) : '';

  return (
    <>
      <div className="grid gap-1.5">
        <label htmlFor={`${id}-target`} className="text-sm font-medium">{t('linkTo')}</label>
        {edit ? (
          <p id={`${id}-target`} className="text-sm">{t('targetReadOnly', { table: tn })}</p>
        ) : (
          <select id={`${id}-target`} value={target} onChange={(e) => onTarget(e.target.value)}
            aria-invalid={error ? true : undefined} aria-describedby={error ? `${id}-config-err` : undefined}
            className={`${nativeSelectClass} ${FIELD_W.name} max-md:h-11`}>
            <option value="">—</option>
            {groups.map((g) => (
              <optgroup key={g.module.id} label={fieldName(g.module, locale)}>
                {g.tables.map((x) => <option key={x.id} value={x.id}>{fieldName(x, locale)}</option>)}
              </optgroup>
            ))}
          </select>
        )}
        {!edit && target && <p className="text-sm text-muted-foreground">{t('linkNote', { host: hostName, target: tn })}</p>}
        {error && <p id={`${id}-config-err`} className="text-sm text-destructive">{error}</p>}
      </div>
      <div className="grid gap-1.5">
        <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
          <input type="checkbox" className="size-4 accent-primary" checked={multiple}
            aria-describedby={multipleError ? `${id}-multi-err` : undefined}
            onChange={(e) => onMultiple(e.target.checked)} />
          {t('linkMultiple')}
        </label>
        {multipleError && <p id={`${id}-multi-err`} className="text-sm text-destructive">{multipleError}</p>}
      </div>
    </>
  );
}
