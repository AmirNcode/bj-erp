import { notFound } from 'next/navigation';
import { loadForm } from '@/lib/actions/erp';
import { FormFill } from '../../_components/forms/FormFill';

export default async function FormFillPage({
  params, searchParams,
}: { params: Promise<{ formId: string }>; searchParams: Promise<{ row?: string | string[] }> }) {
  const { formId } = await params;
  const { row } = await searchParams;
  const r = await loadForm(formId);
  if (!r.ok) notFound();
  return <FormFill form={r.data} rowId={typeof row === 'string' && row ? row : null} />;
}
