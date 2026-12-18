import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { useState } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import type { ErpBootstrap } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ saveUiPrefs: vi.fn(), viewAs: null as unknown }));
vi.mock('@/lib/actions/erp', () => ({ saveUiPrefs: mocks.saveUiPrefs }));
vi.mock('@/app/[locale]/(app)/_components/ViewAsContext', () => ({ useViewAs: () => mocks.viewAs }));

import { ErpBootstrapProvider } from '@/app/[locale]/(app)/erp/_components/ErpBootContext';
import { Section } from '@/app/[locale]/(app)/erp/_components/ui/Section';
import { Switch } from '@/app/[locale]/(app)/erp/_components/ui/Switch';
import { ChoiceButtons } from '@/app/[locale]/(app)/erp/_components/ui/ChoiceButtons';
import { optionTone } from '@/app/[locale]/(app)/erp/_components/ui/Tag';

afterEach(() => { cleanup(); mocks.saveUiPrefs.mockReset(); mocks.viewAs = null; });
const boot = (ui = {}) => ({ caps: { build: false }, modules: [], tables: [], forms: [], currencies: [], places: null, ui } as unknown as ErpBootstrap);
const wrap = (node: React.ReactNode, ui = {}) => render(
  <NextIntlClientProvider locale="en" messages={en}><ErpBootstrapProvider value={boot(ui)}>{node}</ErpBootstrapProvider></NextIntlClientProvider>,
);

describe('Section', () => {
  it('opens from the remembered state and saves a toggle for the person', () => {
    wrap(<Section prefKey="admin.forms" title="Forms" count={3}>body</Section>, { sections: { 'admin.forms': true } });
    const toggle = screen.getByRole('button', { name: /Forms/ });
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
    fireEvent.click(toggle);
    expect(toggle.getAttribute('aria-expanded')).toBe('false');
    expect(mocks.saveUiPrefs).toHaveBeenCalledWith({ sections: { 'admin.forms': false } });
  });
  it('falls back to defaultOpen and saves nothing under View as', () => {
    mocks.viewAs = { id: 'x' };
    wrap(<Section prefKey="t" title="Tables" defaultOpen>body</Section>);
    const toggle = screen.getByRole('button', { name: /Tables/ });
    expect(toggle.getAttribute('aria-expanded')).toBe('true');
    fireEvent.click(toggle);
    expect(toggle.getAttribute('aria-expanded')).toBe('false');
    expect(mocks.saveUiPrefs).not.toHaveBeenCalled();
  });
});

describe('Switch', () => {
  it('is a labelled switch that reports the new state', () => {
    const on = vi.fn();
    render(<Switch checked={false} onChange={on} label="Create sale on Bid" />);
    const sw = screen.getByRole('switch', { name: 'Create sale on Bid' });
    expect(sw.getAttribute('aria-checked')).toBe('false');
    fireEvent.click(sw);
    expect(on).toHaveBeenCalledWith(true);
  });
});

describe('ChoiceButtons', () => {
  function Multi() {
    const [v, setV] = useState<string[]>(['a']);
    return <ChoiceButtons multiple label="Reaches" value={v} onChange={setV} options={[{ value: 'a', label: 'Bid' }, { value: 'b', label: 'No bid' }]} />;
  }
  it('single choice is a radio group', () => {
    const on = vi.fn();
    render(<ChoiceButtons label="Do this" value="fill" onChange={on} options={[{ value: 'fill', label: 'Fill' }, { value: 'create', label: 'Create' }]} />);
    expect(screen.getByRole('radio', { name: /Fill/ }).getAttribute('aria-checked')).toBe('true');
    fireEvent.click(screen.getByRole('radio', { name: /Create/ }));
    expect(on).toHaveBeenCalledWith('create');
  });
  it('multiple choice toggles checkboxes', () => {
    render(<Multi />);
    fireEvent.click(screen.getByRole('checkbox', { name: /No bid/ }));
    fireEvent.click(screen.getByRole('checkbox', { name: /Bid$/ }));
    expect(screen.getByRole('checkbox', { name: /No bid/ }).getAttribute('aria-checked')).toBe('true');
    expect(screen.getByRole('checkbox', { name: /^Bid$/ }).getAttribute('aria-checked')).toBe('false');
  });
});

describe('optionTone', () => {
  it('maps list colours to the status tones', () => {
    expect(['gray', 'blue', 'green', 'yellow', 'orange', 'red', 'purple', undefined].map((c) => optionTone(c as never)))
      .toEqual(['neutral', 'open', 'success', 'warn', 'warn', 'danger', 'open', 'neutral']);
  });
});
