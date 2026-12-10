'use client';

import { useEffect, useRef } from 'react';
import { useTranslations } from 'next-intl';
import { Archive, ArchiveRestore, ArrowDown, ArrowUp, Plus, X } from 'lucide-react';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { nativeSelectClass } from '@/lib/native-select';
import { optionDotClass } from '@/lib/erp/format';
import type { ListOption, OptionColor } from '@/lib/erp/types';
import { newId } from '@/lib/erp/uuid';

const COLORS: OptionColor[] = ['gray', 'blue', 'green', 'yellow', 'orange', 'red', 'purple'];

type Props = {
  value: ListOption[];
  onChange: (next: ListOption[]) => void;
  savedIds: ReadonlySet<string>; // saved options are retired, never deleted
  error?: string | null;
  errorId: string;
};

export function OptionsEditor({ value, onChange, savedIds, error, errorId }: Props) {
  const t = useTranslations('erp');
  const focusId = useRef<string | null>(null);
  const refs = useRef(new Map<string, HTMLInputElement>());

  useEffect(() => {
    if (!focusId.current) return;
    refs.current.get(focusId.current)?.focus();
    focusId.current = null;
  }, [value.length]);

  const patch = (id: string, p: Partial<ListOption>) => onChange(value.map((o) => (o.id === id ? { ...o, ...p } : o)));
  const move = (i: number, d: -1 | 1) => {
    const next = [...value];
    [next[i], next[i + d]] = [next[i + d], next[i]];
    onChange(next);
  };
  const add = () => {
    const id = newId().slice(0, 8);
    focusId.current = id;
    onChange([...value, { id, name_fa: '', name_en: null, color: 'gray', active: true }]);
  };
  const addButton = (
    <Button type="button" variant="outline" onClick={add} className="max-md:h-11 max-md:w-full md:w-fit">
      <Plus aria-hidden="true" />
      {t('build.addOption')}
    </Button>
  );

  return (
    <div className="grid gap-2" aria-describedby={error ? errorId : undefined}>
      {value.length === 0 ? (
        <p className="max-w-prose text-sm text-muted-foreground">{t('build.noOptions')}</p>
      ) : (
        <ul className="divide-y divide-border border-y border-border">
          {value.map((o, i) => (
            <li key={o.id} className={`grid gap-2 py-2 md:flex md:items-center ${o.active ? '' : 'bg-muted/40 text-muted-foreground'}`}>
              <div className="flex min-w-0 flex-1 items-center gap-2">
                <span className={`size-2.5 shrink-0 rounded-full ${optionDotClass(o.color)}`} aria-hidden="true" />
                <Input
                  ref={(el) => { if (el) refs.current.set(o.id, el); else refs.current.delete(o.id); }}
                  value={o.name_fa}
                  onChange={(e) => patch(o.id, { name_fa: e.target.value })}
                  aria-label={`${t('build.optionNameFa')} ${i + 1}`}
                  aria-invalid={error && !o.name_fa.trim() ? true : undefined}
                  disabled={!o.active}
                  className="max-md:h-11"
                />
                <Input
                  dir="ltr"
                  value={o.name_en ?? ''}
                  onChange={(e) => patch(o.id, { name_en: e.target.value || null })}
                  aria-label={`${t('build.optionNameEn')} ${i + 1}`}
                  disabled={!o.active}
                  className="max-md:h-11"
                />
              </div>
              <div className="flex items-center gap-1">
                <select
                  value={o.color}
                  onChange={(e) => patch(o.id, { color: e.target.value as OptionColor })}
                  aria-label={`${t('build.optionColor')} ${i + 1}`}
                  disabled={!o.active}
                  className={`${nativeSelectClass} w-32 max-md:h-11 max-md:flex-1`}
                >
                  {COLORS.map((c) => <option key={c} value={c}>{t(`build.colors.${c}`)}</option>)}
                </select>
                {i > 0 && (
                  <Button type="button" variant="ghost" size="icon" aria-label={t('build.moveUp')} onClick={() => move(i, -1)} className="max-md:size-11">
                    <ArrowUp aria-hidden="true" />
                  </Button>
                )}
                {i < value.length - 1 && (
                  <Button type="button" variant="ghost" size="icon" aria-label={t('build.moveDown')} onClick={() => move(i, 1)} className="max-md:size-11">
                    <ArrowDown aria-hidden="true" />
                  </Button>
                )}
                {savedIds.has(o.id) ? (
                  <Button
                    type="button"
                    variant="ghost"
                    size="icon"
                    aria-label={`${t(o.active ? 'build.retireOption' : 'build.restoreOption')} ${i + 1}`}
                    onClick={() => patch(o.id, { active: !o.active })}
                    className="max-md:size-11"
                  >
                    {o.active ? <Archive aria-hidden="true" /> : <ArchiveRestore aria-hidden="true" />}
                  </Button>
                ) : (
                  <Button type="button" variant="ghost" size="icon" aria-label={`${t('common.delete')} ${i + 1}`} onClick={() => onChange(value.filter((x) => x.id !== o.id))} className="max-md:size-11">
                    <X aria-hidden="true" />
                  </Button>
                )}
                {!o.active && <span className="rounded-sm bg-secondary px-1.5 py-0.5 text-xs">{t('common.retired')}</span>}
              </div>
            </li>
          ))}
        </ul>
      )}
      {error && <p id={errorId} className="text-sm text-destructive">{error}</p>}
      {addButton}
    </div>
  );
}
