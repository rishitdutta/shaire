import type { ReactNode } from "react";
import { Plus } from "lucide-react";
import { CURRENCIES, REPO } from "../data/site";
import { InlineCode, SectionHeader, linkStyles } from "./ui";

type Question = { q: string; a: ReactNode };

const QUESTIONS: Question[] = [
  {
    q: "Is Shaire really free?",
    a: (
      <>
        Yes. Shaire is free and open-source software under the{" "}
        <a href={REPO.license} className={linkStyles}>
          GNU GPL v3.0
        </a>
        . There's no paid tier, no subscription, and no ads — every feature on this page is in the app.
      </>
    ),
  },
  {
    q: "How is it different from Splitwise?",
    a: "It does the same everyday job — tracking who owes whom — but it's open source, so you can read the code, self-host the backend, and export your history whenever you want. Receipt itemization, debt simplification, charts, and offline editing are all included.",
  },
  {
    q: "Is there an iPhone version?",
    a: (
      <>
        Not as a prebuilt download yet. The codebase includes an iOS target, so you can{" "}
        <a href="#self-host" className={linkStyles}>
          build it from source
        </a>{" "}
        with Flutter and Xcode.
      </>
    ),
  },
  {
    q: "Which APK should I download?",
    a: (
      <>
        <InlineCode>arm64-v8a</InlineCode> works on most Android phones. Use <InlineCode>armeabi-v7a</InlineCode> for
        older 32-bit devices and <InlineCode>x86_64</InlineCode> for emulators and Chromebooks. After that, in-app
        updates pick the right build automatically.
      </>
    ),
  },
  {
    q: "Is installing an APK safe?",
    a: (
      <>
        Official builds are published only on the project's{" "}
        <a href={REPO.releases} className={linkStyles}>
          GitHub Releases
        </a>{" "}
        page, and every download link on this site points there. To confirm a file wasn't altered, compare its
        SHA-256 checksum with the one shown in the{" "}
        <a href="#download" className={linkStyles}>
          download section
        </a>
        .
      </>
    ),
  },
  {
    q: "Where is my data stored?",
    a: "In a Supabase (PostgreSQL) backend protected by row-level security. The prebuilt APKs use the Shaire team's hosted project. If you'd rather keep everything on infrastructure you control, self-host with your own Supabase project.",
  },
  {
    q: "What happens when I scan a receipt?",
    a: (
      <>
        The photo is sent to the <InlineCode>scan-receipt</InlineCode> Supabase Edge Function, which uses Google
        Gemini (gemini-3.5-flash-lite) to extract the merchant, date, line items, taxes, and discounts. The Gemini API key
        is a server-side secret and is never included in the app. Scanning needs an internet connection.
      </>
    ),
  },
  {
    q: "Does it work offline?",
    a: "Yes. Creating, editing, and deleting expenses works offline. Changes are queued on your device and replayed when you reconnect, and anything the server rejects is listed so you can retry or discard it.",
  },
  {
    q: "Which currencies are supported?",
    a: `${CURRENCIES.join(", ")} — with INR as the default. Debts are simplified separately for each currency, so amounts in different currencies are never mixed.`,
  },
  {
    q: "How do I report a bug or contribute?",
    a: (
      <>
        Open an{" "}
        <a href={REPO.issues} className={linkStyles}>
          issue
        </a>{" "}
        or a{" "}
        <a href={REPO.pulls} className={linkStyles}>
          pull request
        </a>{" "}
        on GitHub. You can also send feedback from Settings inside the app. If you change split math, balances, or
        offline sync, please add tests and make sure <InlineCode>flutter test</InlineCode> and{" "}
        <InlineCode>flutter analyze</InlineCode> pass.
      </>
    ),
  },
];

export function FAQ() {
  return (
    <section
      id="faq"
      aria-labelledby="faq-title"
      className="border-t border-neutral-200 bg-paper py-20 sm:py-24 dark:border-white/10 dark:bg-night-alt"
    >
      <div className="mx-auto max-w-3xl px-4 sm:px-6">
        <SectionHeader id="faq-title" eyebrow="FAQ" title="Questions, answered" align="center" />
        <div className="mt-12 divide-y divide-neutral-200 overflow-hidden rounded-2xl border border-neutral-200 bg-white dark:divide-white/10 dark:border-white/10 dark:bg-night-card">
          {QUESTIONS.map(({ q, a }) => (
            <details key={q} className="group">
              <summary className="flex items-center justify-between gap-6 px-5 py-4 font-medium transition-colors hover:bg-neutral-50 focus-visible:rounded-none focus-visible:-outline-offset-2 sm:px-6 dark:hover:bg-white/5">
                {q}
                <Plus
                  className="h-4 w-4 shrink-0 text-neutral-500 transition-transform duration-200 group-open:rotate-45"
                  aria-hidden="true"
                />
              </summary>
              <div className="px-5 pb-5 text-sm leading-relaxed text-neutral-600 sm:px-6 dark:text-neutral-400">{a}</div>
            </details>
          ))}
        </div>
      </div>
    </section>
  );
}
