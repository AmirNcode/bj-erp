'use client';

import { useTranslations } from 'next-intl';
import { Rows3 } from 'lucide-react';
import { erpLabel } from '@/lib/erp/format';
import type { PrefsChange } from '@/lib/erp/prefs';
import { canGroupBy } from '@/lib/erp/views';
import type { ErpField, GridPrefs } from '@/lib/erp/types';
import { MenuPopover } from '../grid/pickers';

/** Toolbar "Group": one field to group the rows by, or none. */
export function GroupMenu({ fields, prefs, locale, onChange }: {
  fields: ErpField[]; prefs: GridPrefs; locale: 'fa' | 'en'; onChange: (c: PrefsChange) => void;
}) {
  const t = useTranslations('erp.views');
  const usable = fields.filter(canGroupBy);
  const current = prefs.kind === 'group' ? prefs.group ?? null : null;
  const field = usable.find((f) => f.id === current);
  if (usable.length === 0) return null;
  const name = 'erp-group-by';
  return (
    <MenuPopover
      label={field ? t('groupedBy', { field: erpLabel(field, locale) }) : t('group')}
      count={0}
      active={!!field}
      icon={<Rows3 aria-hidden="true" />}
      className="w-64"
    >
      <fieldset className="flex flex-col gap-0.5">
        <legend className="mb-1 text-sm font-semibold">{t('groupBy')}</legend>
        {[{ id: '', label: t('noGroup') }, ...usable.map((f) => ({ id: f.id, label: erpLabel(f, locale) }))].map((o) => (
          <label key={o.id || 'none'} className="flex min-h-9 cursor-pointer items-center gap-2 rounded-sm px-1.5 text-sm hover:bg-band max-md:min-h-11">
            <input
              type="radio"
              name={name}
              className="size-4 accent-primary"
              checked={(current ?? '') === o.id}
              onChange={() => onChange({ kind: 'group_set', group: o.id || null })}
            />
            {o.label}
          </label>
        ))}
      </fieldset>
    </MenuPopover>
  );
}
