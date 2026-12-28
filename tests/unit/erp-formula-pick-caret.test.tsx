import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { useState } from 'react';
import { afterEach, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { FormulaConfig } from '@/app/[locale]/(app)/erp/_components/build/FormulaConfig';
import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import type { TableCtx } from '@/app/[locale]/(app)/erp/_components/grid/types';
import type { ErpBootstrap, ErpField } from '@/lib/erp/types';

vi.mock('@/lib/actions/erp', () => ({ saveUiPrefs: vi.fn() }));
afterEach(cleanup);

const boot = { caps: { build: true }, me: 'u', modules: [], currencies: [], forms: [], places: null, tables: [] } as unknown as ErpBootstrap;
const f = (name: string, position: number) =>
  ({ id: name, table_id: 't', type: 'number', name_fa: null, name_en: name, config: {}, position, active: true }) as ErpField;
const ctx = { table: { id: 't', fields: [f('Qty', 0), f('Price', 1)] }, rows: [], currencies: [], people: {}, locale: 'en' } as unknown as TableCtx;
const noop = () => {};

function Host({ initial }: { initial: string }) {
  const [text, setText] = useState(initial);
  return (
    <NextIntlClientProvider locale="en" messages={en}>
      <ErpBootstrapProvider value={boot}>
        <FormulaConfig id="x" ctx={ctx} text={text} onText={setText} decimals={0} onDecimals={noop}
          showRial={false} onShowRial={noop} onResult={noop} />
      </ErpBootstrapProvider>
    </NextIntlClientProvider>
  );
}
const box = () => screen.getByLabelText(en.erp.formulas.label) as HTMLTextAreaElement;
const frame = () => new Promise((r) => requestAnimationFrame(r));

it('picking a field puts the caret after it at once, and never moves it again under the next keys', async () => {
  render(<Host initial=" + 1" />);
  fireEvent.change(box(), { target: { value: '{Q + 1', selectionStart: 2, selectionEnd: 2 } });
  fireEvent.keyDown(box(), { key: 'Enter' });
  expect(box().value).toBe('{Qty} + 1');
  expect(box().selectionStart).toBe(5);

  // The next key arrives before the browser draws a frame.
  fireEvent.change(box(), { target: { value: '{Qty}0 + 1', selectionStart: 6, selectionEnd: 6 } });
  await frame();
  await frame();
  expect(box().selectionStart).toBe(6);
});
