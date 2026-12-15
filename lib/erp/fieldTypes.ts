// Pure data for the field-type picker (icons, groups, search). No Next.js imports.
import {
  AlignLeft, ArrowUpRight, Banknote, CalendarClock, CalendarDays, CircleChevronDown, Coins, Globe, Hash, History, Link2,
  ListChecks, ListOrdered, Mail, Map as MapIcon, MapPin, Percent, Phone, Sigma, SquareCheck, SquareFunction, Star, Timer, Type, User, UserPen,
  UserPlus, ListPlus, type LucideIcon,
} from 'lucide-react';
import { erpNameKey } from '@/lib/erp/fieldForm';
import { normaliseDigits } from '@/lib/erp/query';
import type { FieldType } from '@/lib/erp/types';

export type TypeGroup = {
  key: 'text' | 'numbers' | 'choices' | 'peopleDates' | 'connections' | 'automatic';
  types: FieldType[];
};

export const TYPE_GROUPS: TypeGroup[] = [
  { key: 'text', types: ['text', 'long_text', 'email', 'url', 'phone'] },
  { key: 'numbers', types: ['number', 'money', 'currency', 'percent', 'duration', 'rating', 'auto_number'] },
  { key: 'choices', types: ['single_select', 'multi_select', 'checkbox', 'province', 'city', 'names'] },
  { key: 'peopleDates', types: ['person', 'date'] },
  { key: 'connections', types: ['link', 'lookup', 'rollup', 'formula'] },
  { key: 'automatic', types: ['created_at', 'created_by', 'updated_at', 'updated_by'] },
];

export const TYPE_ICONS: Record<FieldType, LucideIcon> = {
  text: Type, long_text: AlignLeft, number: Hash, money: Banknote, currency: Coins, date: CalendarDays,
  single_select: CircleChevronDown, multi_select: ListChecks, checkbox: SquareCheck, person: User, auto_number: ListOrdered,
  link: Link2, lookup: ArrowUpRight, rollup: Sigma, formula: SquareFunction,
  email: Mail, url: Globe, phone: Phone, percent: Percent, duration: Timer, rating: Star,
  province: MapIcon, city: MapPin, names: ListPlus,
  created_at: CalendarClock, created_by: UserPlus, updated_at: History, updated_by: UserPen,
};

/** English and Farsi names of each type (the browser holds one locale's catalog); a unit test keeps them equal to `erp.types`. */
export const TYPE_KEYWORDS: Record<FieldType, string> = {
  text: 'Text متن',
  long_text: 'Long text متن بلند',
  number: 'Number عدد',
  money: 'Money مبلغ',
  currency: 'Currency ارز',
  date: 'Date تاریخ',
  single_select: 'Single list فهرست تک‌انتخابی',
  multi_select: 'Multi list فهرست چندانتخابی',
  checkbox: 'Yes/no بله/خیر',
  person: 'Person شخص',
  auto_number: 'Auto-number شماره خودکار',
  link: 'Link پیوند',
  lookup: 'Lookup نمایش از جدول دیگر',
  rollup: 'Rollup خلاصه',
  formula: 'Formula فرمول',
  email: 'Email ایمیل',
  url: 'URL نشانی وب',
  phone: 'Phone number شماره تلفن',
  percent: 'Percent درصد',
  duration: 'Duration مدت',
  rating: 'Rating امتیاز',
  province: 'Province استان',
  city: 'City شهر',
  names: 'Name list فهرست نام‌ها',
  created_at: 'Created time زمان ایجاد',
  created_by: 'Created by ایجادکننده',
  updated_at: 'Last modified time زمان آخرین تغییر',
  updated_by: 'Last modified by آخرین تغییردهنده',
};

const fold = (s: string): string => erpNameKey(normaliseDigits(s));

/** Groups whose types match the query (name, description or either language's keywords); empty query = all. */
export function filterTypes(q: string, label: (t: FieldType) => string): TypeGroup[] {
  const needle = fold(q);
  if (!needle) return TYPE_GROUPS;
  return TYPE_GROUPS
    .map((g) => ({ ...g, types: g.types.filter((t) => fold(`${label(t)} ${TYPE_KEYWORDS[t]}`).includes(needle)) }))
    .filter((g) => g.types.length > 0);
}
