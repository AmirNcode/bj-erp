import { TableSkeleton } from '@/components/Skeletons';

export default function Loading() {
  return (
    <div data-wide className="flex flex-col gap-4">
      <TableSkeleton rows={10} cols={6} />
    </div>
  );
}
