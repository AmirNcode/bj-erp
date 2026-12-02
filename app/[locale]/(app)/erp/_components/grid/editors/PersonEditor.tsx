'use client';

import { PersonPicker } from '../pickers';
import type { Person } from '@/lib/erp/types';

export function PersonEditor({ value, onChange, label, people, onPeople }: {
  value: string[]; onChange: (v: string[]) => void; label: string; people: Record<string, Person>;
  onPeople: (p: Record<string, Person>) => void;
}) {
  return <PersonPicker value={value} onChange={onChange} multiple={false} label={label} people={people} onPeople={onPeople} />;
}
