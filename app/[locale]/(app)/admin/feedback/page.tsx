/** FR-106 admin panel › User Feedback: read, save and clear what people sent. */
import { randomUUID } from 'node:crypto';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { ADMIN_LOCALE } from '@/lib/admin/locale';
import { Section } from '../_components/parts';
import { FeedbackList } from './FeedbackList';

type Props = { params: Promise<{ locale: string }> };

export default async function AdminFeedbackPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale: ADMIN_LOCALE, namespace: 'admin.feedback' });
  return (
    <Section title={t('title')} testId="admin-feedback">
      <FeedbackList stamp={randomUUID()} />
    </Section>
  );
}
