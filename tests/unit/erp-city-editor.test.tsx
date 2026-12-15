import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import en from '@/messages/en.json';
import { CitiesEditor } from '@/app/[locale]/(app)/erp/_components/CitiesEditor';
import type { Places } from '@/lib/erp/types';

const mocks = vi.hoisted(() => ({ saveCity: vi.fn(), refresh: vi.fn(), viewAs: { value: false } }));
vi.mock('@/lib/actions/erp', () => ({ saveCity: mocks.saveCity }));
vi.mock('next/navigation', () => ({ useRouter: () => ({ refresh: mocks.refresh }) }));
vi.mock('@/app/[locale]/(app)/_components/ViewAsContext', () => ({ useViewAs: () => mocks.viewAs.value }));
vi.mock('@/app/[locale]/(app)/_components/PageHeader', () => ({
  PageHeader: ({ title, action }: { title: string; action?: React.ReactNode }) => <header><h1>{title}</h1>{action}</header>,
}));
vi.mock('@/app/[locale]/(app)/erp/_components/ErpBootContext', () => ({ useErpBoot: () => ({ caps: { build: true } }) }));

const places: Places = {
  provinces: [{ code: 'P1', name_fa: 'استان', name_en: 'Province' }],
  cities: [{ id: 'c1', province_code: 'P1', name_fa: 'الف', name_en: 'Alpha', active: true }],
};
const show = () => render(
  <NextIntlClientProvider locale="en" messages={en}>
    <CitiesEditor tabs={null} places={places} />
  </NextIntlClientProvider>,
);

beforeEach(() => { mocks.saveCity.mockReset(); mocks.refresh.mockReset(); mocks.viewAs.value = false; });
afterEach(cleanup);

describe('CitiesEditor', () => {
  it('adds a city and lists it', async () => {
    mocks.saveCity.mockResolvedValue({ ok: true, data: { id: 'c2', province_code: 'P1', name_fa: 'ب', name_en: null, active: true } });
    show();
    fireEvent.click(screen.getAllByRole('button', { name: 'Add city' })[0]);
    fireEvent.change(screen.getByLabelText('Name (Farsi)'), { target: { value: 'ب' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    await waitFor(() => expect(screen.getAllByText('ب').length).toBeGreaterThan(0));
    expect(mocks.saveCity).toHaveBeenCalledWith({ province_code: 'P1', name_fa: 'ب', name_en: null });
    expect(mocks.refresh).toHaveBeenCalled();
  });

  it('shows the duplicate error under the name', async () => {
    mocks.saveCity.mockResolvedValue({ ok: false, code: 'invalid', reason: 'city_exists' });
    show();
    fireEvent.click(screen.getAllByRole('button', { name: 'Add city' })[0]);
    fireEvent.change(screen.getByLabelText('Name (Farsi)'), { target: { value: 'الف' } });
    fireEvent.click(screen.getByRole('button', { name: 'Save' }));
    expect(await screen.findByText(en.erp.errors.city_exists)).toBeTruthy();
  });

  it('hides a city sending both names', async () => {
    mocks.saveCity.mockResolvedValue({ ok: true, data: { ...places.cities[0], active: false } });
    show();
    fireEvent.click(screen.getAllByRole('button', { name: 'Hide Alpha' })[0]);
    await waitFor(() => expect(screen.getAllByText('Hidden').length).toBeGreaterThan(0));
    expect(mocks.saveCity).toHaveBeenCalledWith({ id: 'c1', name_fa: 'الف', name_en: 'Alpha', active: false });
  });

  it('has no write controls in View as', () => {
    mocks.viewAs.value = true;
    show();
    expect(screen.queryByRole('button', { name: 'Add city' })).toBeNull();
    expect(screen.queryByRole('button', { name: 'Hide Alpha' })).toBeNull();
  });
});
