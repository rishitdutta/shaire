import { Clock, CloudOff, RotateCcw, Trash2, TriangleAlert } from "lucide-react";
import { cn } from "../../utils/cn";

type QueuedChange = {
  title: string;
  action: string;
  status: "queued" | "rejected";
};

const CHANGES: QueuedChange[] = [
  { title: "Cab to airport", action: "New expense · ₹720.00", status: "queued" },
  { title: "Dinner at Spice Route", action: "Edited split", status: "queued" },
  { title: "Snacks", action: "Deleted", status: "rejected" },
];

export function OfflineDemo() {
  const queued = CHANGES.filter((c) => c.status === "queued").length;

  return (
    <figure className="rounded-2xl border border-neutral-200 bg-white shadow-sm dark:border-white/10 dark:bg-night-card dark:shadow-none">
      <div className="flex items-center gap-3 rounded-t-2xl border-b border-[#F1D9A6] bg-[#FEF6E4] px-5 py-3 text-sm text-[#6B4A00] dark:border-[#4A3512] dark:bg-[#2A2112] dark:text-[#FFCF68]">
        <CloudOff className="h-4 w-4 shrink-0" aria-hidden="true" />
        <span>
          <strong className="font-semibold">You're offline.</strong> {queued} changes will sync when you reconnect.
        </span>
      </div>

      <ul className="divide-y divide-neutral-100 dark:divide-white/5">
        {CHANGES.map((change) => (
          <li key={change.title} className="flex flex-wrap items-center gap-3 px-5 py-3.5">
            <div className="min-w-0 flex-1">
              <p className="truncate text-sm font-medium">{change.title}</p>
              <p className="text-xs text-neutral-500 dark:text-neutral-400">{change.action}</p>
            </div>
            <StatusBadge status={change.status} />
            {change.status === "rejected" && (
              <div className="flex w-full justify-end gap-2 sm:w-auto">
                <span className="inline-flex items-center gap-1 rounded-lg border border-neutral-300 px-2.5 py-1 text-xs font-medium dark:border-white/15">
                  <RotateCcw className="h-3 w-3" aria-hidden="true" /> Retry
                </span>
                <span className="inline-flex items-center gap-1 rounded-lg border border-neutral-300 px-2.5 py-1 text-xs font-medium dark:border-white/15">
                  <Trash2 className="h-3 w-3" aria-hidden="true" /> Discard
                </span>
              </div>
            )}
          </li>
        ))}
      </ul>

      <figcaption className="rounded-b-2xl border-t border-neutral-200 bg-paper px-5 py-3 text-xs text-neutral-600 dark:border-white/10 dark:bg-white/[0.03] dark:text-neutral-400">
        Queued changes replay automatically when you reconnect. Anything the server rejects stays visible until you
        retry or discard it.
      </figcaption>
    </figure>
  );
}

function StatusBadge({ status }: { status: QueuedChange["status"] }) {
  const queued = status === "queued";
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-semibold",
        queued
          ? "bg-neutral-100 text-neutral-700 dark:bg-white/10 dark:text-neutral-300"
          : "bg-[#FBE5E2] text-[#8E3B33] dark:bg-[#4F241A] dark:text-[#FFB5A0]",
      )}
    >
      {queued ? <Clock className="h-3 w-3" aria-hidden="true" /> : <TriangleAlert className="h-3 w-3" aria-hidden="true" />}
      {queued ? "Waiting to sync" : "Rejected by server"}
    </span>
  );
}
