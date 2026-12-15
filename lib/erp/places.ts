// Province / City helpers (FR-104). Pure; no Next.js imports.
import type { ErpField, ListOption, Places } from '@/lib/erp/types';

const byFarsi = (a: { name_fa: string }, b: { name_fa: string }) => a.name_fa.localeCompare(b.name_fa, 'fa');

/**
 * Picker options of a province / city field. A city field lists the cities of `province`; `undefined` = every
 * province (filters), where a city reads `City — Province`; `null` = none. Hidden cities come back `active: false`.
 */
export function placeOptions(field: ErpField, places: Places | null, province?: string | null): ListOption[] {
  if (!places) return [];
  if (field.type === 'province') {
    return places.provinces.map((p) => ({ id: p.code, name_fa: p.name_fa, name_en: p.name_en, color: 'gray', active: true }));
  }
  if (field.type !== 'city' || province === null) return [];
  const named = (code: string) => places.provinces.find((p) => p.code === code);
  return places.cities
    .filter((c) => province === undefined || c.province_code === province)
    .sort(byFarsi)
    .map((c) => {
      const p = province === undefined ? named(c.province_code) : undefined;
      return {
        id: c.id,
        name_fa: p ? `${c.name_fa} — ${p.name_fa}` : c.name_fa,
        name_en: p ? `${c.name_en || c.name_fa} — ${p.name_en}` : c.name_en,
        color: 'gray' as const,
        active: c.active,
      };
    });
}

/** Name of a province code or city id; '' when unknown; English falls back to Farsi. */
export function placeName(type: 'province' | 'city', id: string, places: Places | null, locale: 'fa' | 'en'): string {
  if (!places) return '';
  if (type === 'province') {
    const p = places.provinces.find((x) => x.code === id);
    return p ? (locale === 'en' ? p.name_en || p.name_fa : p.name_fa) : '';
  }
  const c = places.cities.find((x) => x.id === id);
  return c ? (locale === 'en' ? c.name_en || c.name_fa : c.name_fa) : '';
}

/** Active City fields that follow the given Province field. */
export const cityFieldsOf = (fields: ErpField[], provinceFieldId: string): ErpField[] =>
  fields.filter((f) => f.active && f.type === 'city' && f.config?.province_field_id === provinceFieldId);
