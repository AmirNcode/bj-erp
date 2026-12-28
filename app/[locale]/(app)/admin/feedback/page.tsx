/** FR-106 admin panel › User Feedback: read, save and clear what people sent. */
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { getFeedback } from '@/lib/actions/admin-feedback';
import { ADMIN_LOCALE } from '@/lib/admin/locale';
import { ErrorNote, Section } from '../_components/parts';
import { FeedbackList } from './FeedbackList';

type Props = { params: Promise<{ locale: string }> };

export default async function AdminFeedbackPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);
  const t = await getTranslations({ locale: ADMIN_LOCALE, namespace: 'admin.feedback' });
  const result = await getFeedback(null);
  if (!result.ok) return <ErrorNote message={result.error} />;
  return (
    <Section title={t('title')} testId="admin-feedback">
      <FeedbackList first={result.page} />
    </Section>
  );
}
