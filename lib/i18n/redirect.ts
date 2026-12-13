import { redirect } from 'next/navigation';
import { DEFAULT_LOCALE, isAppLocale, withLocalePrefix } from './locale';

export function localeRedirect(path: string, locale: string): never {
  redirect(withLocalePrefix(path, isAppLocale(locale) ? locale : DEFAULT_LOCALE));
}
