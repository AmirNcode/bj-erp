import { TableSkeleton } from '@/components/Skeletons';

export default function Loading() {
  return (
    <div className="p-4 md:p-5">
      <TableSkeleton rows={10} cols={6} />
    </div>
  );
}
