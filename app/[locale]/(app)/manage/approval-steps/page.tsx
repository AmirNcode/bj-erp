/**
 * Manage › Approval steps (FR-36, FR-42): who must sign, in what order, and
 * whether that order binds. The chain is shown to callers with approval_steps
 * read and edited with approval_steps edit (FR-55); approval_steps edit also
 * makes the order binding (FR-66). Everyone else is sent home. Below the chain, the
 * absence notifications list (FR-75): who sees approved absences, of which types.
 */
export const dynamic = 'force-dynamic';

import { localeRedirect } from '@/lib/i18n/redirect';
import { getTranslations, setRequestLocale } from 'next-intl/server';
import { getCachedUser, getCachedPermissions } from '@/lib/auth/context';
import { can } from '@/lib/permissions/catalog';
import { getApprovalSteps } from '@/lib/actions/settings';
import { PageHeader } from '../../_components/PageHeader';
import { listAbsenceWatchers, listAbsenceWatcherCandidates } from '@/lib/actions/absence-watchers';
import { ApprovalStepsCard } from './ApprovalStepsCard';
import { AbsenceWatchersCard } from './AbsenceWatchersCard';

type Props = { params: Promise<{ locale: string }> };

export default async function ApprovalStepsPage({ params }: Props) {
  const { locale } = await params;
  setRequestLocale(locale);

  const user = await getCachedUser();
  if (!user) localeRedirect('/login', locale);
  const perms = await getCachedPermissions(user.id);
  if (!can(perms, 'approval_steps', 'read')) localeRedirect('/home', locale);

  const tNav = await getTranslations('nav');
  const canEdit = can(perms, 'approval_steps');
  const [approvalData, watchers, candidates] = await Promise.all([
    getApprovalSteps(),
    listAbsenceWatchers(),
    canEdit ? listAbsenceWatcherCandidates() : null,
  ]);

  return (
    <div className="flex w-full flex-col">
      <PageHeader section title={tNav('approvalSteps')} />
      <ApprovalStepsCard
        steps={approvalData.ok ? approvalData.steps : []}
        orderEnforced={approvalData.ok ? approvalData.orderEnforced : false}
        // FR-66: whoever edits the steps sets whether their order binds, the
        // same gate as setApprovalOrderEnforced and its RPC.
        canEnforceOrder={can(perms, 'approval_steps')}
        canEdit={canEdit}
      />
      {watchers.ok ? (
        <AbsenceWatchersCard
          watchers={watchers.watchers}
          people={candidates?.ok ? candidates.people : []}
          canEdit={canEdit}
        />
      ) : (
        <p role="alert" className="text-sm text-destructive">
          {watchers.error}
        </p>
      )}
    </div>
  );
}
