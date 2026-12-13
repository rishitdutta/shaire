import type { ComponentType, ReactNode } from "react";
import { Check, CloudOff, CodeXml, Route, ScanLine } from "lucide-react";
import { REPO } from "../data/site";
import { cn } from "../utils/cn";
import { DebtDemo } from "./demos/DebtDemo";
import { OfflineDemo } from "./demos/OfflineDemo";
import { ReceiptDemo } from "./demos/ReceiptDemo";
import { SectionHeader, linkStyles } from "./ui";

type Highlight = {
  icon: ComponentType<{ className?: string }>;
  eyebrow: string;
  title: string;
  body: ReactNode;
  points: string[];
  source: { label: string; href: string };
  note?: string;
  demo: ReactNode;
};

const HIGHLIGHTS: Highlight[] = [
  {
    icon: ScanLine,
    eyebrow: "AI receipt scanning",
    title: "Snap the receipt. Split it line by line.",
    body: "Take or upload a photo and Shaire extracts the merchant, date, total, every line item, and any taxes, fees, or discounts. Then assign each line to the people who actually had it.",
    points: [
      "Runs Gemini 3.5 Flash-Lite through a Supabase Edge Function",
      "The Gemini API key stays on the server and is never shipped in the app",
      "Add or fix lines by hand when a photo is hard to read",
      "Attach the receipt image to a PDF statement if you want a record",
    ],
    source: { label: "supabase/functions/scan-receipt", href: REPO.scanFunction },
    demo: <ReceiptDemo />,
  },
  {
    icon: Route,
    eyebrow: "Debt simplification",
    title: "Untangle group debts in fewer payments.",
    body: "When everyone owes everyone, Shaire nets it out and suggests the smallest set of transfers that settles the group. Try it with this example, which includes a circular debt.",
    points: [
      "Minimum-cash-flow algorithm, run separately for each currency",
      "Interactive debt graph in the app — tap a member to highlight, pinch to zoom",
      "Step-by-step payment sequence, plus one-tap settlement for trips",
      "Filter to simplify only between selected members",
    ],
    source: { label: "lib/services/debt_simplification_service.dart", href: REPO.debtSimplifier },
    note: "This demo runs a TypeScript port of the app's algorithm.",
    demo: <DebtDemo />,
  },
  {
    icon: CloudOff,
    eyebrow: "Offline-first",
    title: "A bad connection won't cost you an expense.",
    body: "Add, edit, or delete expenses on a flight or in a basement café. Changes queue on your phone and replay safely once you're back online.",
    points: [
      "Replays are idempotent, so retries never create duplicates",
      "Changes the server rejects are listed with Retry and Discard",
      "Unfinished expenses auto-save as drafts",
      "Supabase Realtime pushes updates from other devices instantly",
    ],
    source: { label: "lib/services/offline_queue_service.dart", href: REPO.offlineQueue },
    demo: <OfflineDemo />,
  },
];

export function Highlights() {
  return (
    <section id="features" aria-labelledby="features-title" className="py-20 sm:py-24">
      <div className="mx-auto max-w-6xl px-4 sm:px-6">
        <SectionHeader
          id="features-title"
          eyebrow="Features"
          title="The hard parts of sharing expenses, handled"
          description="Itemizing a dinner bill, working out who pays whom after a trip, and not losing data on a patchy connection."
        />

        <div className="mt-16 space-y-20 sm:space-y-24">
          {HIGHLIGHTS.map((item, index) => (
            <HighlightRow key={item.eyebrow} item={item} reversed={index % 2 === 1} />
          ))}
        </div>
      </div>
    </section>
  );
}

function HighlightRow({ item, reversed }: { item: Highlight; reversed: boolean }) {
  const Icon = item.icon;
  return (
    <article className="grid grid-cols-1 items-center gap-10 lg:grid-cols-2 lg:gap-16">
      <div className={cn(reversed && "lg:order-last")}>
        <p className="inline-flex items-center gap-2 text-sm font-semibold text-brand-ink dark:text-brand">
          <Icon className="h-4 w-4" />
          {item.eyebrow}
        </p>
        <h3 className="mt-3 font-display text-2xl font-semibold tracking-tight text-balance sm:text-3xl">{item.title}</h3>
        <p className="mt-4 text-pretty text-neutral-600 dark:text-neutral-400">{item.body}</p>
        <ul className="mt-6 space-y-2.5">
          {item.points.map((point) => (
            <li key={point} className="flex gap-3 text-sm text-neutral-700 dark:text-neutral-300">
              <Check className="mt-0.5 h-4 w-4 shrink-0 text-brand-ink dark:text-brand" aria-hidden="true" />
              {point}
            </li>
          ))}
        </ul>
        <p className="mt-6 flex flex-wrap items-center gap-x-2 gap-y-1 text-sm text-neutral-600 dark:text-neutral-400">
          <CodeXml className="h-4 w-4 shrink-0" aria-hidden="true" />
          <span>Read the code:</span>
          <a href={item.source.href} className={cn(linkStyles, "font-mono text-[13px] break-all")}>
            {item.source.label}
          </a>
        </p>
        {item.note && <p className="mt-2 text-xs text-neutral-500 dark:text-neutral-400">{item.note}</p>}
      </div>
      <div>{item.demo}</div>
    </article>
  );
}
