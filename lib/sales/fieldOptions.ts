/**
 * Values of a List extra field (`sales_field_defs.options`).
 * - Settings › Extra fields types them one per line (`'line'`).
 * - A new List column on a product page types them on one line, comma-separated (`'comma'`,
 *   Latin `,` or Persian `،`); the first value is the product's default.
 * Blanks and repeats (case-insensitive) drop out; each value is cut to 80 characters like the SQL save.
 */
export type OptionsFormat = 'line' | 'comma';

const SPLIT: Record<OptionsFormat, RegExp> = { line: /\r?\n/, comma: /[,،]/ };
const JOIN: Record<OptionsFormat, string> = { line: '\n', comma: ', ' };

export function parseFieldOptions(text: string, format: OptionsFormat = 'line'): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of text.split(SPLIT[format])) {
    const value = raw.trim().slice(0, 80).trim();
    const key = value.toLocaleLowerCase();
    if (!value || seen.has(key)) continue;
    seen.add(key);
    out.push(value);
  }
  return out;
}

export function formatFieldOptions(options: string[], format: OptionsFormat = 'line'): string {
  return options.join(JOIN[format]);
}
