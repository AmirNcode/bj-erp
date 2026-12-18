import { act, cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { useEffect } from 'react';
import { afterEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { AutomationConfirmProvider, useAutomationConfirm, useCreatedToast } from '@/app/[locale]/(app)/erp/_components/AutomationConfirm';
import type { ConfirmPlan, CreatedRow } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ toast: { success: vi.fn(), info: vi.fn(), warning: vi.fn() } }));
vi.mock('sonner', () => ({ toast: mocks.toast }));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({
  useErpBoot: () => ({ tables: [{ id: 'sales', name_fa: null, name_en: 'Sales' }] }),
}));
afterEach(() => { cleanup(); mocks.toast.success.mockReset(); mocks.toast.info.mockReset(); mocks.toast.warning.mockReset(); });

const plan = (token = 'tok', names = ['Pars – pumps', 'Pars – valves'], notes: ConfirmPlan['creates'][number]['notes'] = []): ConfirmPlan => ({
  token,
  creates: [{
    rule: { name_fa: null, name_en: 'Bid creates' }, why: 'reached',
    source: { table: { name_fa: null, name_en: 'Inquiries' }, auto_no: 8990, title: 'Pars' },
    trigger: { field: { name_fa: null, name_en: 'Status' }, value: { name_fa: null, name_en: 'Bid' } },
    target: { name_fa: null, name_en: 'Sales' }, names, notes,
  }],
});

const held: { ask: ReturnType<typeof useAutomationConfirm>; show: ReturnType<typeof useCreatedToast> } = {
  ask: async () => false, show: () => {},
};
function Probe() { const a = useAutomationConfirm(); useEffect(() => { held.ask = a; }, [a]); return null; }
const mount = () => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <AutomationConfirmProvider><Probe /></AutomationConfirmProvider>
  </NextIntlClientProvider>,
);
const open = (p = plan()) => { let r!: Promise<boolean>; act(() => { r = held.ask(p); }); return r; };

describe('AutomationConfirm dialog', () => {
  it('shows the title, the names, the footer, and starts focus on Cancel', async () => {
    mount();
    const answer = open();
    expect(await screen.findByText('Create 2 entries in Sales?')).toBeTruthy();
    expect(screen.getByText('Pars – pumps')).toBeTruthy();
    expect(screen.getByText("You can't undo this from Inquiries.")).toBeTruthy();
    await waitFor(() => expect(document.activeElement).toBe(screen.getByRole('button', { name: 'Cancel' })));
    fireEvent.click(screen.getByRole('button', { name: 'Cancel' }));
    expect(await answer).toBe(false);
  });
  it('Enter at once presses Cancel, so the answer is no', async () => {
    mount();
    const answer = open();
    await waitFor(() => expect(document.activeElement).toBe(screen.getByRole('button', { name: 'Cancel' })));
    // The browser turns Enter on a focused button into a click on it.
    fireEvent.click(document.activeElement as HTMLElement);
    expect(await answer).toBe(false);
  });
  it('the Create button answers yes and closes', async () => {
    mount();
    const answer = open();
    fireEvent.click(await screen.findByRole('button', { name: 'Create 2 entries' }));
    expect(await answer).toBe(true);
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull());
  });
  it('Escape cancels', async () => {
    mount();
    const answer = open();
    await screen.findByRole('dialog');
    fireEvent.keyDown(screen.getByRole('dialog'), { key: 'Escape' });
    expect(await answer).toBe(false);
  });
  it('the close button cancels', async () => {
    mount();
    const answer = open();
    fireEvent.click(await screen.findByRole('button', { name: 'Close' }));
    expect(await answer).toBe(false);
  });
  it('shows the notes', async () => {
    mount();
    open(plan('t', ['A'], [{ k: 'no_option', field: { name_fa: null, name_en: 'Priority' }, value: 'Urgent' }]));
    expect(await screen.findByText('Priority: “Urgent” is not in that list, so it stays empty.')).toBeTruthy();
  });
  it('a second plan waits for the first, so neither save is lost', async () => {
    mount();
    const first = open(plan('one', ['A']));
    await screen.findByText('Create 1 entry in Sales?');
    const second = open(plan('two', ['B', 'C', 'D']));
    expect(screen.queryByText('Create 3 entries in Sales?')).toBeNull();
    fireEvent.click(screen.getByRole('button', { name: 'Create 1 entry' }));
    expect(await first).toBe(true);
    expect(await screen.findByText('Create 3 entries in Sales?')).toBeTruthy();
    expect(document.activeElement).toBe(screen.getByRole('button', { name: 'Cancel' }));
    fireEvent.click(screen.getByRole('button', { name: 'Create 3 entries' }));
    expect(await second).toBe(true);
  });
  it('without a provider the answer is no', async () => {
    function Lone() { const a = useAutomationConfirm(); useEffect(() => { held.ask = a; }, [a]); return null; }
    render(<Lone />);
    expect(await held.ask(plan())).toBe(false);
  });
});

describe('useCreatedToast', () => {
  function Toaster() { const s = useCreatedToast(); useEffect(() => { held.show = s; }, [s]); return null; }
  const created: CreatedRow[] = [
    { id: 'r1', table_id: 'sales', p: 'x', auto_no: 5, title: 'Pars – pumps' },
    { id: 'r2', table_id: 'hidden', p: 'y', auto_no: null, title: 'Secret' },
  ];
  it('links only rows of tables the person can open; nothing for an empty list', () => {
    render(<NextIntlClientProvider locale="en" messages={en}><Toaster /></NextIntlClientProvider>);
    held.show({});
    held.show({ created: [] });
    expect(mocks.toast.success).not.toHaveBeenCalled();
    held.show({ created: created, updated: [{ id: 'u1', table_id: 'sales', p: 'x', auto_no: 6, title: 'Old sale' }] });
    expect(mocks.toast.success).toHaveBeenCalledTimes(1);
    cleanup();
    render(<NextIntlClientProvider locale="en" messages={en}>{mocks.toast.success.mock.calls[0][0]}</NextIntlClientProvider>);
    expect(screen.getByText('Created in Sales:')).toBeTruthy();
    expect(screen.getByRole('link', { name: 'Pars – pumps' }).getAttribute('href')).toBe('/en/erp/t/sales?row=r1');
    expect(screen.getByText('Secret')).toBeTruthy();
    expect(screen.getByText('Changed in Sales:')).toBeTruthy();
    expect(screen.getByRole('link', { name: 'Old sale' })).toBeTruthy();
    expect(screen.getAllByRole('link')).toHaveLength(2);
  });
  it('says which finished rows stayed, even when nothing else happened', () => {
    render(<NextIntlClientProvider locale="en" messages={en}><Toaster /></NextIntlClientProvider>);
    held.show({ skipped: [{ target: { name_fa: null, name_en: 'Sales' }, names: ['2 pumps'] }] });
    expect(mocks.toast.warning).toHaveBeenCalledWith('Not changed in Sales, because already finished: 2 pumps', expect.anything());
  });
});
