'use client';

import { useState } from 'react';
import { useTranslations } from 'next-intl';
import { Plus } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { asValueField } from '@/lib/erp/formula';
import { rollupTargets } from '@/lib/erp/links';
import { FIELD_W } from '@/lib/ui/fieldWidths';
import { nativeSelectClass } from '@/lib/native-select';
import type { ErpCurrency, ErpField, Person, RollupFn, RowFilter } from '@/lib/erp/types';
import { DecimalsSelect } from './FieldDialog';
import { ConditionEditor } from './ConditionEditor';
import { TargetSelect, ThroughSelect, useTargetFields } from './LookupConfig';

export const ROLLUP_FNS: RollupFn[] = ['count', 'count_filled', 'sum', 'avg', 'min', 'max'];

/** Whether a rollup shows a plain number (so decimals apply). */
const rollupIsNumber = (fn: RollupFn, target: ErpField | undefined): boolean =>
  fn === 'count' || fn === 'count_filled' || fn === 'avg'
  || (!!target && ['number', 'auto_number', 'percent'].includes(asValueField(target).type));

export function RollupConfig({ id, links, linkId, onLink, fn, onFn, targetId, onTarget, decimals, onDecimals, condition, onCondition,
  locale, currencies, people, error }: {
  id: string; links: ErpField[]; linkId: string; onLink: (v: string) => void; fn: RollupFn | ''; onFn: (f: RollupFn | '') => void;
  targetId: string; onTarget: (v: string) => void; decimals: number; onDecimals: (n: number) => void;
  condition: RowFilter | undefined; onCondition: (c: RowFilter | undefined) => void;
  locale: 'fa' | 'en'; currencies: ErpCurrency[]; people: Record<string, Person>; error?: string | null;
}) {
  const t = useTranslations('erp');
  const link = links.find((f) => f.id === linkId);
  const { fields, error: loadError } = useTargetFields(link);
  const [showCond, setShowCond] = useState(!!condition);
  const target = (fields ?? []).find((f) => f.id === targetId);

  return (
    <>
      <ThroughSelect id={id} links={links} value={linkId} locale={locale} error={link ? null : error}
        onChange={(v) => { onLink(v); onTarget(''); onCondition(undefined); setShowCond(false); }} />
      {link && (
        <>
          <div className="grid gap-1.5">
            <label htmlFor={`${id}-fn`} className="text-sm font-medium">{t('build.summary')}</label>
            <select id={`${id}-fn`} value={fn} className={`${nativeSelectClass} ${FIELD_W.shortSelect} max-md:h-11`}
              aria-invalid={!fn && error ? true : undefined} aria-describedby={!fn && error ? `${id}-fn-err` : undefined}
              onChange={(e) => { onFn(e.target.value as RollupFn | ''); onTarget(''); }}>
              <option value="">—</option>
              {ROLLUP_FNS.map((f) => <option key={f} value={f}>{t(`rollup.${f}`)}</option>)}
            </select>
            {!fn && error && <p id={`${id}-fn-err`} className="text-sm text-destructive">{error}</p>}
          </div>
          <TargetSelect id={`${id}-of`} label={t('build.of')} options={fn ? rollupTargets(fn, fields ?? []) : []}
            loading={!fields && !loadError} loadError={loadError} value={targetId} onChange={onTarget} locale={locale}
            error={error} hidden={fn === 'count' || !fn} />
          {fn && rollupIsNumber(fn, target) && <DecimalsSelect id={`${id}-dec`} value={decimals} onChange={onDecimals} />}
          {fn === 'count' && error && <p className="text-sm text-destructive">{error}</p>}
          <div className="grid gap-1.5">
            <span className="text-sm font-medium">{t('build.onlyRowsWhere')}</span>
            {showCond && fields ? (
              <ConditionEditor fields={fields} value={condition} onChange={onCondition} people={people} currencies={currencies} locale={locale} />
            ) : (
              <Button type="button" variant="outline" disabled={!fields} className="self-start max-md:h-11" onClick={() => setShowCond(true)}>
                <Plus aria-hidden="true" />
                {t('build.addCondition')}
              </Button>
            )}
          </div>
        </>
      )}
    </>
  );
}
