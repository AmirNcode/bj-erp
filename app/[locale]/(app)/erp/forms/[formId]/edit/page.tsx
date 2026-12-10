import { notFound } from 'next/navigation';
import { loadForm } from '@/lib/actions/erp';
import { loadErpBootstrap } from '../../../_components/load';
import { FormBuilder } from '../../../_components/forms/FormBuilder';

export default async function FormBuilderPage({ params }: { params: Promise<{ formId: string }> }) {
  const { formId } = await params;
  const boot = await loadErpBootstrap();
  if (!boot?.caps.build) notFound();
  const r = await loadForm(formId);
  if (!r.ok) notFound();
  return <FormBuilder initial={r.data} />;
}
