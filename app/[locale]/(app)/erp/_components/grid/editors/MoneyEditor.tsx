'use client';

import { NumberEditor } from './NumberEditor';
import type { InputEditorProps } from './TextEditor';

/** The amount; the row's currency symbol or ISO code is a read-only suffix. */
export function MoneyEditor(props: InputEditorProps & { currencyLabel: string }) {
  const { currencyLabel, ...rest } = props;
  return <NumberEditor {...rest} suffix={currencyLabel} />;
}
