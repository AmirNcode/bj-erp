import { cleanup, fireEvent, render, screen } from '@testing-library/react';
import { NextIntlClientProvider } from 'next-intl';
import { afterEach, expect, it, vi } from 'vitest';
import { RequestTypeTabs } from '@/app/[locale]/(app)/request/_components/RequestTypeTabs';
import en from '@/messages/en.json';
import fa from '@/messages/fa.json';

afterEach(cleanup);

it.each(['en', 'fa'])('leaves browser shortcuts alone and follows the %s reading direction', (locale) => {
  const onSelect = vi.fn();
  render(
    <NextIntlClientProvider locale={locale} messages={locale === 'fa' ? fa : en}>
      <RequestTypeTabs active="hourly" onSelect={onSelect} />
    </NextIntlClientProvider>
  );
  const tab = screen.getByTestId('request-tab-hourly');
  tab.focus();
  for (const key of ['ArrowLeft', 'ArrowRight']) {
    expect(fireEvent.keyDown(tab, { key, altKey: true })).toBe(true);
  }
  expect(onSelect).not.toHaveBeenCalled();
  expect(document.activeElement).toBe(tab);
  fireEvent.keyDown(tab, { key: locale === 'fa' ? 'ArrowLeft' : 'ArrowRight' });
  expect(onSelect).toHaveBeenCalledExactlyOnceWith('daily-errand');
  expect(document.activeElement).toBe(screen.getByTestId('request-tab-dailyErrand'));
});
