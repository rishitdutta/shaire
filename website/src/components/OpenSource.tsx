import type { ComponentType, ReactNode } from "react";
import { Database, FileDown, MessageSquare, RefreshCw, ScanLine, Scale, Server, ShieldCheck, Smartphone } from "lucide-react";
import { REPO } from "../data/site";
import { GitHubIcon } from "./Logo";
import { InlineCode, SectionHeader, buttonStyles, cardStyles, linkStyles } from "./ui";

type Reason = {
  icon: ComponentType<{ className?: string }>;
  title: string;
  body: ReactNode;
};

const REASONS: Reason[] = [
  {
    icon: Scale,
    title: "Audit the math",
    body: (
      <>
        Split arithmetic and debt simplification are plain, unit-tested Dart — see{" "}
        <a href={REPO.splitCalculator} className={linkStyles}>
          split_calculator.dart
        </a>
        . Splits that don't add up are rejected instead of saved.
      </>
    ),
  },
  {
    icon: FileDown,
    title: "Keep your data portable",
    body: "Export your complete expense and settlement history to CSV whenever you like.",
  },
  {
    icon: Server,
    title: "Run it on your own backend",
    body: (
      <>
        Point the app at your own Supabase project, database, and Gemini key.{" "}
        <a href="#self-host" className={linkStyles}>
          Self-hosting guide
        </a>
      </>
    ),
  },
  {
    icon: ShieldCheck,
    title: "Free, and it stays free",
    body: "Under the GPL-3.0, anyone who distributes a modified Shaire has to publish their source too.",
  },
];

type DataFlow = {
  icon: ComponentType<{ className?: string }>;
  what: string;
  where: ReactNode;
};

const DATA_FLOWS: DataFlow[] = [
  {
    icon: Database,
    what: "Account, expenses, groups",
    where:
      "Stored in Supabase (PostgreSQL) with row-level security. Prebuilt APKs use the Shaire team's hosted project; self-hosters use their own.",
  },
  {
    icon: ScanLine,
    what: "Receipt photos",
    where: (
      <>
        Only when you scan: the photo goes to the <InlineCode>scan-receipt</InlineCode> Edge Function, which asks
        Google Gemini to read it.
      </>
    ),
  },
  {
    icon: Smartphone,
    what: "Offline changes and drafts",
    where: "Kept on your device until they sync.",
  },
  {
    icon: RefreshCw,
    what: "Update checks",
    where: "The Android app asks GitHub Releases whether a newer version exists.",
  },
  {
    icon: MessageSquare,
    what: "Feedback",
    where: "Only if you send it from Settings. Attaching recent app logs is optional.",
  },
];

export function OpenSource() {
  return (
    <section id="open-source" aria-labelledby="open-source-title" className="border-t border-neutral-200 py-20 sm:py-24 dark:border-white/10">
      <div className="mx-auto max-w-6xl px-4 sm:px-6">
        <SectionHeader
          id="open-source-title"
          eyebrow="Open source"
          title="Software that handles your money should be inspectable"
          description="Shaire is licensed under the GNU General Public License v3.0. Read how every split is calculated, run your own copy, and take your data with you."
        />

        <div className="mt-12 grid grid-cols-1 gap-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.1fr)] lg:gap-12">
          <div>
            <ul className="space-y-7">
              {REASONS.map(({ icon: Icon, title, body }) => (
                <li key={title} className="flex gap-4">
                  <span className="flex h-10 w-10 shrink-0 items-center justify-center rounded-xl bg-brand-tint text-brand-ink dark:bg-brand/15 dark:text-brand">
                    <Icon className="h-5 w-5" />
                  </span>
                  <div>
                    <h3 className="font-semibold">{title}</h3>
                    <p className="mt-1 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">{body}</p>
                  </div>
                </li>
              ))}
            </ul>
            <div className="mt-9 flex flex-col gap-3 sm:flex-row">
              <a href={REPO.url} className={buttonStyles.secondary}>
                <GitHubIcon className="h-4 w-4" />
                Browse the source
              </a>
              <a href={REPO.license} className={buttonStyles.secondary}>
                Read the GPL-3.0 license
              </a>
            </div>
          </div>

          <div className={`${cardStyles} p-6 sm:p-8`}>
            <h3 className="font-display text-xl font-semibold">Where your data goes</h3>
            <p className="mt-2 text-sm text-neutral-600 dark:text-neutral-400">
              A plain-language summary. The code is the final word — every path below can be traced in the repository.
            </p>
            <dl className="mt-6 divide-y divide-neutral-200 dark:divide-white/10">
              {DATA_FLOWS.map(({ icon: Icon, what, where }) => (
                <div key={what} className="flex gap-4 py-4 first:pt-0 last:pb-0">
                  <Icon className="mt-0.5 h-5 w-5 shrink-0 text-neutral-500 dark:text-neutral-400" />
                  <div>
                    <dt className="text-sm font-semibold">{what}</dt>
                    <dd className="mt-1 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">{where}</dd>
                  </div>
                </div>
              ))}
            </dl>
          </div>
        </div>
      </div>
    </section>
  );
}
