import type { ComponentType } from "react";
import {
  CalendarDays,
  ChartColumn,
  Coins,
  FileDown,
  Handshake,
  History,
  LayoutGrid,
  RefreshCw,
  Split,
  Tag,
  UserPlus,
  Users,
} from "lucide-react";
import { CURRENCIES } from "../data/site";
import { SectionHeader } from "./ui";

type Feature = {
  icon: ComponentType<{ className?: string }>;
  title: string;
  body: string;
};

const FEATURES: Feature[] = [
  {
    icon: Split,
    title: "Flexible splits",
    body: "Split equally, by exact amounts, or by percentage, with one or several payers. Type sums like 120+85 straight into amount fields.",
  },
  {
    icon: Users,
    title: "Groups with per-person control",
    body: "Pick a group, then include or exclude specific members while the expense stays tagged to that group.",
  },
  {
    icon: CalendarDays,
    title: "Trips and events",
    body: "Run a “Goa trip” inside a group for just the people who went, with dates, an emoji, its own currency, and a PDF summary.",
  },
  {
    icon: UserPlus,
    title: "Friends and name-only contacts",
    body: "Add people by username, email, or invite link — or track someone by name now and link their account later.",
  },
  {
    icon: Handshake,
    title: "Settlements",
    body: "Record full or partial payments in either direction, with optional notes and a complete history.",
  },
  {
    icon: History,
    title: "Shared editing with history",
    body: "Anyone involved in an expense can edit it, and the edit history shows who changed what.",
  },
  {
    icon: LayoutGrid,
    title: "Home screen widgets",
    body: "Live get/owe totals with shortcuts to add or scan, plus a Quick Friends widget that pins up to four people.",
  },
  {
    icon: ChartColumn,
    title: "Spending insights",
    body: "Category breakdowns, weekly trends, who-paid charts, and daily, weekly, and monthly spending forecasts.",
  },
  {
    icon: FileDown,
    title: "PDF and CSV export",
    body: "Generate split-bill PDF statements, or export your full expense and settlement history to CSV.",
  },
  {
    icon: Coins,
    title: "Multi-currency",
    body: `${CURRENCIES.join(", ")}. Balances in different currencies are never mixed together.`,
  },
  {
    icon: Tag,
    title: "Drafts and quick tags",
    body: "Half-finished expenses save themselves, and reusable tags make repeat entries quick.",
  },
  {
    icon: RefreshCw,
    title: "In-app updates",
    body: "Shaire checks GitHub Releases and installs the build that matches your phone's processor.",
  },
];

export function FeatureGrid() {
  return (
    <section aria-labelledby="more-features-title" className="border-t border-neutral-200 bg-paper py-20 sm:py-24 dark:border-white/10 dark:bg-night-alt">
      <div className="mx-auto max-w-6xl px-4 sm:px-6">
        <SectionHeader
          id="more-features-title"
          eyebrow="Everything else"
          title="All the everyday tools, included"
          description="No feature is locked behind a subscription. Light, dark, and system themes are built in, and the layout adapts to tablets."
        />
        <ul className="mt-12 grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {FEATURES.map(({ icon: Icon, title, body }) => (
            <li
              key={title}
              className="rounded-2xl border border-neutral-200 bg-white p-6 dark:border-white/10 dark:bg-night-card"
            >
              <span className="flex h-10 w-10 items-center justify-center rounded-xl bg-brand-tint text-brand-ink dark:bg-brand/15 dark:text-brand">
                <Icon className="h-5 w-5" />
              </span>
              <h3 className="mt-4 font-semibold">{title}</h3>
              <p className="mt-2 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">{body}</p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
