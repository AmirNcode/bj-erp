'use client';

import { erpLabel } from '@/lib/erp/format';
import { useEffect, useMemo, useRef, useState } from 'react';
import { flushSync } from 'react-dom';
import { useTranslations } from 'next-intl';
import { Textarea } from '@/components/ui/textarea';
import { erpNameKey } from '@/lib/erp/fieldForm';
import {
  checkFormula, parseFormula, previewFormula, READABLE_TYPES, tehranToday, type FormulaFail,
} from '@/lib/erp/formula';
import { formulaErrorText } from '@/lib/erp/formulaErrors';
import { formulaDisplay } from '@/lib/erp/links';
import type { ComputedValue, ErpField, FormulaKind, FormulaNode } from '@/lib/erp/types';
import type { TableCtx } from '../grid/types';
import { useErpBoot } from '../ErpBootContext';
import { DecimalsSelect } from './FieldDialog';

const esc = (s: string) => s.replace(/\\/g, '\\\\').replace(/\}/g, '\\}').replace(/\{/g, '\\{');

/** The open `{name` before the caret (no closing brace yet), or null. */
function openBrace(text: string, caret: number): { at: number; query: string } | null {
  let at = -1;
  for (let i = 0; i < caret; i++) {
    if (text[i] === '\\') { i++; continue; }
    if (text[i] === '{') at = i;
    else if (text[i] === '}') at = -1;
  }
  return at < 0 ? null : { at, query: text.slice(at + 1, caret) };
}

type Checked =
  | { s: 'empty' } | { s: 'fail'; fail: FormulaFail }
  | { s: 'ok'; ast: FormulaNode; kind: FormulaKind; currencyFieldId: string | null };

type Props = {
  id: string; ctx: TableCtx; field?: ErpField; text: string; onText: (s: string) => void;
  decimals: number; onDecimals: (n: number) => void; showRial: boolean; onShowRial: (b: boolean) => void;
  onResult: (r: { ast: FormulaNode; kind: FormulaKind } | null) => void; serverError?: string | null;
};

export function FormulaConfig({ id, ctx, field, text, onText, decimals, onDecimals, showRial, onShowRial, onResult, serverError }: Props) {
  const t = useTranslations('erp');
  const { places } = useErpBoot();
  const fields = ctx.table.fields;
  const areaRef = useRef<HTMLTextAreaElement>(null);
  const [caret, setCaret] = useState(text.length);
  const [closed, setClosed] = useState(false);
  const [active, setActive] = useState(0);
  const listId = `${id}-list`;

  const result = useMemo((): Checked => {
    if (!text.trim()) return { s: 'empty' };
    const p = parseFormula(text, fields);
    if (!p.ok) return { s: 'fail', fail: p };
    const c = checkFormula(p.ast, fields, field?.id, field ? field.name_fa || field.name_en : undefined);
    if (!c.ok) return { s: 'fail', fail: c };
    return { s: 'ok', ast: p.ast, kind: c.kind, currencyFieldId: c.currencyFieldId };
  }, [text, fields, field]);

  const ok = result.s === 'ok' ? result : null;
  useEffect(() => {
    onResult(ok ? { ast: ok.ast, kind: ok.kind } : null);
  }, [ok, onResult]);

  const open = openBrace(text, caret);
  const suggestions = useMemo(() => {
    if (!open) return [];
    const q = erpNameKey(open.query);
    return fields.filter((f) => f.active && READABLE_TYPES.includes(f.type) && f.id !== field?.id
      && (!q || (f.name_fa ? erpNameKey(f.name_fa).includes(q) : false) || erpNameKey(f.name_en).includes(q)));
  }, [open, fields, field]);
  const expanded = !!open && !closed && suggestions.length > 0;
  const safeActive = Math.min(active, Math.max(0, suggestions.length - 1));

  function pick(f: ErpField) {
    if (!open) return;
    const name = erpLabel(f, ctx.locale);
    const after = text.slice(caret);
    const rest = after.startsWith('}') ? after.slice(1) : after;
    const ins = `{${esc(name)}}`;
    const next = text.slice(0, open.at) + ins + rest;
    const pos = open.at + ins.length;
    // Now, not in a later frame: keys typed before that frame would end up behind the moved caret.
    flushSync(() => {
      onText(next);
      setCaret(pos);
      setActive(0);
    });
    areaRef.current?.focus();
    areaRef.current?.setSelectionRange(pos, pos);
  }

  function onKeyDown(e: React.KeyboardEvent<HTMLTextAreaElement>) {
    if (!expanded) return;
    if (e.key === 'ArrowDown') { e.preventDefault(); setActive((safeActive + 1) % suggestions.length); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); setActive((safeActive - 1 + suggestions.length) % suggestions.length); }
    else if (e.key === 'Enter') { e.preventDefault(); pick(suggestions[safeActive]); }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setClosed(true); }
  }

  const message = result.s === 'empty'
    ? null
    : result.s === 'fail' ? formulaErrorText(t, result.fail, fields, ctx.locale) : t('formulas.ok', { kind: t(`formulas.kind_${result.kind}`) });
  const failed = result.s === 'fail';
  const kind = ok?.kind;

  const previewField: ErpField = {
    id: field?.id ?? 'preview', table_id: ctx.table.id, type: 'formula', name_fa: null, name_en: '', position: 0, active: true,
    config: { decimals, show_rial: showRial, kind, currency_field_id: ok?.currencyFieldId ?? undefined },
  };
  const rows = ctx.rows.slice(0, 3);
  const previews = ok ? rows.map((row) => {
    const raw = previewFormula(ok.ast, row, fields, ctx.currencies, tehranToday(), decimals);
    if (raw === 'workdays') return { key: row.id, text: t('formulas.afterSave') };
    if (raw === null) return { key: row.id, text: '—' };
    let v: ComputedValue = raw;
    if (ok.kind === 'money' && typeof raw === 'number') {
      const cell = ok.currencyFieldId ? row.cells[ok.currencyFieldId] as { c?: string } | undefined : undefined;
      v = { v: raw, c: cell && typeof cell === 'object' && !Array.isArray(cell) ? cell.c ?? null : null } as ComputedValue;
    }
    const d = formulaDisplay(previewField, v, { locale: ctx.locale, people: ctx.people, currencies: ctx.currencies, places });
    return { key: row.id, text: d.main || '—' };
  }) : [];

  const hintIds = `${id}-help${message || serverError ? ` ${id}-msg` : ''}`;

  return (
    <>
      <div className="relative grid gap-1.5">
        <label htmlFor={`${id}-text`} className="text-sm font-medium">{t('formulas.label')}</label>
        <Textarea
          id={`${id}-text`} ref={areaRef} dir="ltr" value={text} rows={3}
          className="w-full font-mono md:max-w-xl"
          role="combobox" aria-expanded={expanded} aria-controls={listId} aria-autocomplete="list"
          aria-activedescendant={expanded ? `${id}-opt-${safeActive}` : undefined}
          aria-invalid={failed || serverError ? true : undefined} aria-describedby={hintIds}
          onChange={(e) => { onText(e.target.value); setCaret(e.target.selectionStart); setClosed(false); setActive(0); }}
          onSelect={(e) => setCaret(e.currentTarget.selectionStart)}
          onKeyDown={onKeyDown}
        />
        {expanded && (
          <div className="grid gap-1">
            <span className="text-xs text-muted-foreground">{t('formulas.suggest')}</span>
            <ul id={listId} role="listbox" aria-label={t('formulas.suggest')}
              className="max-h-44 w-full overflow-y-auto rounded-md border bg-popover p-1 md:max-w-xl">
              {suggestions.map((f, i) => (
                <li key={f.id} id={`${id}-opt-${i}`} role="option" aria-selected={i === safeActive}
                  onMouseDown={(e) => { e.preventDefault(); pick(f); }}
                  className={`flex min-h-9 cursor-pointer items-center justify-between gap-3 rounded-sm px-2 text-sm max-md:min-h-11 ${i === safeActive ? 'bg-accent text-accent-foreground' : ''}`}>
                  <span>{erpLabel(f, ctx.locale)}</span>
                  {f.name_en && <span dir="ltr" className="text-muted-foreground">{f.name_en}</span>}
                </li>
              ))}
            </ul>
          </div>
        )}
        <p id={`${id}-help`} className="max-w-prose text-sm text-muted-foreground">{t('formulas.help')}</p>
        <div id={`${id}-msg`} aria-live="polite">
          {failed && <p className="text-sm text-destructive">{message}</p>}
          {!failed && message && !serverError && <p className="text-sm text-muted-foreground">{message}</p>}
          {serverError && <p className="text-sm text-destructive">{serverError}</p>}
        </div>
      </div>

      {(kind === 'number' || kind === 'money') && <DecimalsSelect id={`${id}-dec`} value={decimals} onChange={onDecimals} />}
      {kind === 'money' && (
        <label className="flex min-h-9 items-center gap-2 text-sm max-md:min-h-11">
          <input type="checkbox" className="size-4 accent-primary" checked={showRial} onChange={(e) => onShowRial(e.target.checked)} />
          {t('build.showRial')}
        </label>
      )}

      {ok && (
        <div className="grid gap-1">
          <span className="text-sm font-medium">{t('formulas.preview')}</span>
          {rows.length === 0 ? (
            <p className="text-sm text-muted-foreground">{t('formulas.previewEmpty')}</p>
          ) : (
            <ul className="grid gap-0.5 text-sm">
              {previews.map((p) => <li key={p.key} className="tabular-nums">{p.text}</li>)}
            </ul>
          )}
        </div>
      )}
    </>
  );
}
