// One sentence builder for formula errors, live (TS parser / checker) and server (`bad_formula` names).
// Owner rule: every error reads as a plain sentence naming what is wrong. Keys are relative to `erp`.
// Imports types only, so fieldForm.ts can import it without a cycle.

import { erpLabel } from '@/lib/erp/format';
import type { FormulaError } from '@/lib/erp/formula';
import type { ErpField } from '@/lib/erp/types';

type T = (key: string, values?: Record<string, string>) => string;

const USAGE = ['TODAY', 'DAYS', 'WORKDAYS', 'ROUND', 'ABS', 'MIN', 'MAX'];
const KINDS = ['number', 'money', 'date'];
const OPS: Record<string, string> = { '*': '×', '/': '÷', '-': '−', '+': '+' };

function localDigits(n: number, locale: string): string {
  return locale === 'fa' ? String(n).replace(/[0-9]/g, (d) => String.fromCharCode(0x06f0 + Number(d))) : String(n);
}

export function formulaErrorText(
  t: T, e: Pick<FormulaError, 'code' | 'args' | 'at' | 'detail' | 'near'>, fields: ErpField[], locale: string,
): string {
  const generic = () => t('errors.bad_formula');
  const args = e.args ?? [];
  const label = (name: string | undefined): string => {
    if (name === undefined) return '';
    const f = fields.find((x) => x.active && (x.name_fa || x.name_en) === name);
    return f ? erpLabel(f, locale) : name;
  };
  const kind = (k: string | undefined) => (k && KINDS.includes(k) ? t(`formulas.kind_${k}`) : undefined);

  switch (e.code) {
    case 'syntax': {
      if (!e.detail || e.at === undefined) return generic();
      if (!['unclosed_brace', 'unclosed_paren', 'missing_value', 'unexpected'].includes(e.detail)) return generic();
      return t(`formulas.err_syntax_${e.detail}`, { at: localDigits(e.at + 1, locale), near: e.near ?? '' });
    }
    case 'unknown_field':
      return t('formulas.err_unknown_field', { name: label(args[0]) });
    case 'ambiguous_field':
      return t('formulas.err_ambiguous_field', { name: label(args[0]) });
    case 'bad_kind': {
      if (args[0] === 'field') {
        return t('formulas.err_bad_kind_field', { name: label(args[1]), type: t(`types.${args[2]}`) });
      }
      if (args[0] === 'neg') {
        const left = kind(args[1]);
        return left ? t('formulas.err_bad_kind_neg', { left }) : generic();
      }
      const left = kind(args[1]);
      const right = kind(args[2]);
      if (!args[0] || !left || !right) return generic();
      return t('formulas.err_bad_kind_op', { left, op: OPS[args[0]] ?? args[0], right });
    }
    case 'currency_mismatch':
      return t('formulas.err_currency_mismatch', { a: label(args[0]), b: label(args[1]) });
    case 'unknown_function':
      return t('formulas.err_unknown_function', { name: args[0] ?? '' });
    case 'bad_args': {
      const fn = (args[0] ?? '').toUpperCase();
      if (!USAGE.includes(fn)) return generic();
      return t('formulas.err_bad_args', { name: fn, usage: t(`formulas.usage_${fn}`) });
    }
    case 'too_long':
      if (args[0] === 'expanded' && args[1]) return t('formulas.err_too_long_expanded_dep', { name: label(args[1]) });
      return ['nodes', 'depth', 'chain', 'text', 'expanded', 'number'].includes(args[0])
        ? t(`formulas.err_too_long_${args[0]}`) : generic();
    case 'cycle':
      return t('formulas.err_cycle', { chain: args.map(label).join(' → ') });
    case 'bad_node':
      return t('formulas.err_bad_node');
    default:
      return generic();
  }
}
