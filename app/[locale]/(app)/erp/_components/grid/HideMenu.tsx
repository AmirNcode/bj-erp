'use client';

import { useTranslations } from 'next-intl';
import { Button } from '@/components/ui/button';
import { fieldName } from '@/lib/erp/format';
import type { PrefsChange } from '@/lib/erp/prefs';
import { isAutomatic, type ErpField, type GridPrefs } from '@/lib/erp/types';
import { MenuPopover } from './pickers';

type PanelProps = {
  fields: ErpField[]; // active fields
  primaryId: string;
  prefs: GridPrefs;
  locale: 'fa' | 'en';
  onChange: (c: PrefsChange) => void;
};

export const hiddenCount = (fields: ErpField[], prefs: GridPrefs, primaryId: string): number =>
  fields.filter((f) => f.active && f.id !== primaryId && prefs.hidden.includes(f.id)).length;

export function HideMenu({ fields, primaryId, prefs, locale, onChange }: PanelProps) {
  const t = useTranslations('erp.grid');
  return (
    <MenuPopover label={t('hide')} count={hiddenCount(fields, prefs, primaryId)} className="w-[min(92vw,22rem)]">
      <ul className="flex flex-col">
        {fields.filter((f) => f.active).map((f) => {
          const primary = f.id === primaryId;
          const auto = isAutomatic(f.type);
          const shown = primary || (auto ? (prefs.shown ?? []).includes(f.id) : !prefs.hidden.includes(f.id));
          return (
            <li key={f.id}>
              <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
                <input
                  type="checkbox"
                  className="size-4 accent-primary"
                  checked={shown}
                  disabled={primary}
                  onChange={() => onChange({ kind: 'hide_toggle', field: f.id, automatic: auto })}
                />
                <span className="truncate">{fieldName(f, locale)}</span>
                {primary && <span className="text-xs text-muted-foreground">{t('primaryAlwaysShown')}</span>}
              </label>
            </li>
          );
        })}
      </ul>
      <Button type="button" variant="outline" className="mt-2 max-md:h-11" onClick={() => onChange({ kind: 'show_all', automatic: fields.filter((f) => f.active && isAutomatic(f.type)).map((f) => f.id) })}>
        {t('showAll')}
      </Button>
    </MenuPopover>
  );
}
