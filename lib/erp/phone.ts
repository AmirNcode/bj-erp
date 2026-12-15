// Phone format (FR-104). Twin of SQL `private.erp_phone_format`; both run tests/fixtures/erp-phone-cases.json. No Next.js imports.

const toAscii = (s: string): string =>
  s.replace(/[۰-۹]/g, (d) => String(d.charCodeAt(0) - 0x06f0)).replace(/[٠-٩]/g, (d) => String(d.charCodeAt(0) - 0x0660));

/** A phone number with dashes; anything outside the rules (other characters included) comes back as typed. */
export function formatPhone(s: string): string {
  const t = toAscii(s).trim();
  if (!/^\+?[0-9 ()-]+$/.test(t)) return s; // not a phone number: never drop what was typed
  const digits = t.replace(/\D/g, '');
  const plus = t.startsWith('+');
  let national: string | null = null;
  if (plus && /^98\d{10}$/.test(digits)) national = digits.slice(2);
  else if (!plus && /^0098\d{10}$/.test(digits)) national = digits.slice(4);
  if (national !== null) {
    if (national.startsWith('0')) return t;
    return `+98-${national.startsWith('9') ? `${national.slice(0, 3)}-${national.slice(3, 6)}-${national.slice(6)}` : `${national.slice(0, 2)}-${national.slice(2, 6)}-${national.slice(6)}`}`;
  }
  if (plus) return t;
  if (/^09\d{9}$/.test(digits)) return `${digits.slice(0, 4)}-${digits.slice(4, 7)}-${digits.slice(7)}`;
  if (/^0\d{10}$/.test(digits)) return `${digits.slice(0, 3)}-${digits.slice(3, 7)}-${digits.slice(7)}`;
  if (/^[1-9]\d{9}$/.test(digits)) return `${digits.slice(0, 3)}-${digits.slice(3, 6)}-${digits.slice(6)}`;
  return t;
}

/** `tel:` link: digits and a leading `+` only. */
export function phoneHref(s: string): string {
  const t = toAscii(s).trim();
  return `tel:${t.startsWith('+') ? '+' : ''}${t.replace(/\D/g, '')}`;
}
