import { CircleCheck, ReceiptText } from "lucide-react";
import { formatINR, splitEqualCents } from "../../lib/money";
import { cn } from "../../utils/cn";
import { Avatar } from "../ui";

type EntryKind = "item" | "tax" | "discount";

type BillEntry = {
  label: string;
  cents: number;
  kind: EntryKind;
  assignedTo: string[];
};

const PEOPLE = ["Aarav", "Meera", "Kabir"];

// In the app, tax/fee and discount lines are assigned to people just like items.
const ENTRIES: BillEntry[] = [
  { label: "Paneer Tikka", cents: 32000, kind: "item", assignedTo: ["Aarav", "Meera"] },
  { label: "Butter Naan × 4", cents: 20000, kind: "item", assignedTo: ["Aarav", "Meera", "Kabir"] },
  { label: "Dal Makhani", cents: 28000, kind: "item", assignedTo: ["Meera", "Kabir"] },
  { label: "Mango Lassi × 2", cents: 18000, kind: "item", assignedTo: ["Kabir"] },
  { label: "GST 5%", cents: 4900, kind: "tax", assignedTo: PEOPLE },
  { label: "Happy hour", cents: 5000, kind: "discount", assignedTo: PEOPLE },
];

function signed(entry: BillEntry) {
  return entry.kind === "discount" ? -entry.cents : entry.cents;
}

function computeShares(entries: BillEntry[], people: string[]) {
  const shares = new Map<string, number>(people.map((p) => [p, 0]));
  for (const entry of entries) {
    const parts = splitEqualCents(signed(entry), entry.assignedTo.length);
    entry.assignedTo.forEach((person, i) => shares.set(person, (shares.get(person) ?? 0) + parts[i]));
  }
  return shares;
}

const TOTAL = ENTRIES.reduce((sum, e) => sum + signed(e), 0);
const SHARES = computeShares(ENTRIES, PEOPLE);
const SHARES_SUM = [...SHARES.values()].reduce((a, b) => a + b, 0);

const KIND_LABEL: Record<EntryKind, string | null> = { item: null, tax: "Tax/Fee", discount: "Discount" };

export function ReceiptDemo() {
  return (
    <figure className="rounded-2xl border border-neutral-200 bg-white shadow-sm dark:border-white/10 dark:bg-night-card dark:shadow-none">
      <div className="flex items-start justify-between gap-4 border-b border-neutral-200 p-5 dark:border-white/10">
        <div className="flex items-center gap-3">
          <span className="flex h-10 w-10 items-center justify-center rounded-xl bg-brand-tint text-brand-ink dark:bg-brand/15 dark:text-brand">
            <ReceiptText className="h-5 w-5" aria-hidden="true" />
          </span>
          <div>
            <p className="font-semibold">Spice Route</p>
            <p className="text-sm text-neutral-500 dark:text-neutral-400">14 Dec · {ENTRIES.length} lines extracted</p>
          </div>
        </div>
        <p className="font-display text-xl font-semibold tabular-nums">{formatINR(TOTAL)}</p>
      </div>

      <table className="w-full text-sm">
        <caption className="sr-only">Receipt lines, amounts and who each line is assigned to</caption>
        <thead className="sr-only">
          <tr>
            <th scope="col">Line</th>
            <th scope="col">Amount</th>
            <th scope="col">Assigned to</th>
          </tr>
        </thead>
        <tbody className="divide-y divide-neutral-100 dark:divide-white/5">
          {ENTRIES.map((entry) => {
            const tag = KIND_LABEL[entry.kind];
            const everyone = entry.assignedTo.length === PEOPLE.length && entry.kind !== "item";
            return (
              <tr key={entry.label}>
                <th scope="row" className="py-2.5 pl-5 text-left font-normal">
                  <span className="flex flex-wrap items-center gap-2">
                    {entry.label}
                    {tag && (
                      <span className="rounded-md bg-neutral-100 px-1.5 py-0.5 text-[11px] font-medium text-neutral-600 dark:bg-white/10 dark:text-neutral-300">
                        {tag}
                      </span>
                    )}
                  </span>
                </th>
                <td
                  className={cn(
                    "py-2.5 pr-3 text-right tabular-nums",
                    entry.kind === "discount" && "text-brand-ink dark:text-brand",
                  )}
                >
                  {formatINR(signed(entry))}
                </td>
                <td className="py-2.5 pr-5">
                  {everyone ? (
                    <span className="block text-right text-xs text-neutral-500 dark:text-neutral-400">Everyone</span>
                  ) : (
                    <span className="flex justify-end -space-x-1">
                      {entry.assignedTo.map((person) => (
                        <Avatar key={person} name={person} size="xs" className="ring-2 ring-white dark:ring-night-card" />
                      ))}
                    </span>
                  )}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>

      <div className="border-t border-neutral-200 p-5 dark:border-white/10">
        <ul className="grid grid-cols-3 gap-2">
          {PEOPLE.map((person) => (
            <li key={person} className="rounded-xl bg-paper p-3 dark:bg-white/5">
              <span className="flex items-center gap-2">
                <Avatar name={person} size="sm" decorative />
                <span className="truncate text-sm font-medium">{person}</span>
              </span>
              <span className="mt-1.5 block font-semibold tabular-nums">{formatINR(SHARES.get(person) ?? 0)}</span>
            </li>
          ))}
        </ul>
        <figcaption className="mt-3 flex items-center gap-2 text-sm text-neutral-600 dark:text-neutral-400">
          <CircleCheck className="h-4 w-4 shrink-0 text-brand-ink dark:text-brand" aria-hidden="true" />
          {SHARES_SUM === TOTAL
            ? `Shares add up to ${formatINR(TOTAL)} exactly.`
            : `Shares total ${formatINR(SHARES_SUM)}.`}
        </figcaption>
      </div>
    </figure>
  );
}
