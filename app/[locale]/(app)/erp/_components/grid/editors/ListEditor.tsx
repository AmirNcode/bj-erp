'use client';

import { OptionPicker } from '../pickers';
import type { ListOption } from '@/lib/erp/types';

export function ListEditor({ options, value, onChange, multiple, label, locale, invalid, describedBy }: {
  invalid?: boolean; describedBy?: string;
  options: ListOption[]; value: string[]; onChange: (v: string[]) => void; multiple: boolean; label: string; locale: 'fa' | 'en';
}) {
  return <OptionPicker options={options} value={value} onChange={onChange} multiple={multiple} label={label} locale={locale} invalid={invalid} describedBy={describedBy} />;
}
