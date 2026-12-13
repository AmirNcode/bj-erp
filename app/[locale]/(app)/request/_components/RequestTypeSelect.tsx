'use client';

import type { FormKey } from './RequestTypeTabs';
import { nativeSelectClass } from '@/lib/native-select';

type Props = {
  label: string;
  value: FormKey;
  options: { value: FormKey; label: string }[];
  onChange: (key: FormKey) => void;
};

export function RequestTypeSelect({ label, value, options, onChange }: Props) {
  return (
    <div className="space-y-1.5">
      <label htmlFor="request-type" className="block text-sm leading-none font-medium">
        {label}
      </label>
      <select
        id="request-type"
        value={value}
        onChange={(event) => onChange(options[event.target.selectedIndex].value)}
        className={nativeSelectClass}
        data-testid="request-type-select"
      >
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
    </div>
  );
}
