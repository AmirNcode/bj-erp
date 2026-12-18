import { notFound } from 'next/navigation';
import { erpTable, listAutomations } from '@/lib/actions/erp';
import { AutomationBuilder } from '../../../../_components/build/AutomationBuilder';

/** One automation's page (`new` = a new rule on this table). Builders only. */
export default async function Page({ params }: { params: Promise<{ tableId: string; ruleId: string }> }) {
  const { tableId, ruleId } = await params;
  const r = await erpTable(tableId);
  if (!r.ok || !r.data.build) notFound();
  if (ruleId === 'new') return <AutomationBuilder table={r.data} />;
  const list = await listAutomations(tableId);
  const rule = list.ok ? list.data.find((x) => x.id === ruleId) : undefined;
  if (!rule) notFound();
  return <AutomationBuilder table={r.data} rule={rule} />;
}
