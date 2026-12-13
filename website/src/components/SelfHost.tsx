import type { ReactNode } from "react";
import { BookOpen, TriangleAlert } from "lucide-react";
import { REPO } from "../data/site";
import { CodeBlock, InlineCode, SectionHeader, cardStyles, linkStyles } from "./ui";

const PREREQUISITES = [
  <>
    Flutter SDK (Dart <InlineCode>^3.5.4</InlineCode>)
  </>,
  <>A Supabase project</>,
  <>A Google AI Studio API key, for receipt scanning</>,
  <>The Supabase CLI, to deploy the Edge Function</>,
];

const TECH_STACK: Array<{ layer: string; tech: string }> = [
  { layer: "Client", tech: "Flutter, Dart, Provider, fl_chart, pdf / printing, home_widget, ota_update" },
  { layer: "Native widgets", tech: "Android AppWidgetProvider (Kotlin), iOS WidgetKit (Swift)" },
  { layer: "Backend", tech: "Supabase: Auth, PostgreSQL with RLS and RPCs, Realtime, Storage, Edge Functions" },
  { layer: "Receipt OCR", tech: "Google Gemini (gemini-3.5-flash-lite) via the scan-receipt Edge Function" },
  { layer: "Forecasting", tech: "Python prediction service" },
];

export function SelfHost() {
  return (
    <section id="self-host" aria-labelledby="self-host-title" className="border-t border-neutral-200 py-20 sm:py-24 dark:border-white/10">
      <div className="mx-auto max-w-6xl px-4 sm:px-6">
        <SectionHeader
          id="self-host-title"
          eyebrow="Self-host"
          title="Build Shaire against your own backend"
          description="Use your own Supabase project for auth, data, and receipt scanning. This is also how you build for iOS."
        />

        <div className="mt-12 grid grid-cols-1 gap-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,2fr)] lg:gap-12">
          <aside className="space-y-6 lg:sticky lg:top-24 lg:self-start">
            <div className={`${cardStyles} p-6`}>
              <h3 className="font-semibold">Prerequisites</h3>
              <ul className="mt-3 space-y-2 text-sm text-neutral-600 dark:text-neutral-400">
                {PREREQUISITES.map((item, i) => (
                  <li key={i} className="flex gap-2.5">
                    <span className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-brand" aria-hidden="true" />
                    <span>{item}</span>
                  </li>
                ))}
              </ul>
            </div>

            <div className={`${cardStyles} p-6`}>
              <h3 className="font-semibold">Tech stack</h3>
              <dl className="mt-3 space-y-3 text-sm">
                {TECH_STACK.map(({ layer, tech }) => (
                  <div key={layer}>
                    <dt className="font-medium">{layer}</dt>
                    <dd className="text-neutral-600 dark:text-neutral-400">{tech}</dd>
                  </div>
                ))}
              </dl>
            </div>

            <div className="flex gap-3 rounded-2xl border border-brand/40 bg-brand-tint p-5 text-sm text-brand-deep dark:border-brand/20 dark:bg-brand/10 dark:text-brand-soft">
              <BookOpen className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
              <p>
                The{" "}
                <a href={REPO.readme} className="font-semibold underline underline-offset-4">
                  README
                </a>{" "}
                is the source of truth. If anything here differs, follow the README.
              </p>
            </div>
          </aside>

          <ol className="space-y-10">
            <Step number={1} title="Clone and install dependencies">
              <CodeBlock
                label="Terminal"
                code={"git clone https://github.com/rishitdutta/shaire.git\ncd shaire\nflutter pub get"}
              />
            </Step>

            <Step number={2} title="Add your public Supabase settings">
              <p>
                Create <InlineCode>.env.public</InlineCode> in the project root, using{" "}
                <a href={REPO.envExample} className={linkStyles}>
                  .env.example
                </a>{" "}
                as a reference.
              </p>
              <CodeBlock
                label=".env.public"
                code={"SUPABASE_URL=https://your-project.supabase.co\nSUPABASE_ANON_KEY=your-anon-key"}
              />
              <div className="flex gap-3 rounded-xl border border-[#F1D9A6] bg-[#FEF6E4] p-4 text-[#6B4A00] dark:border-[#4A3512] dark:bg-[#2A2112] dark:text-[#FFCF68]">
                <TriangleAlert className="mt-0.5 h-4 w-4 shrink-0" aria-hidden="true" />
                <p>
                  This file is bundled into the app, so only public values belong in it. Never add{" "}
                  <code className="font-mono text-[0.85em] font-semibold">GEMINI_API_KEY</code> or a service-role
                  key. You can also pass both values at build time with <code className="font-mono text-[0.85em] whitespace-nowrap">--dart-define</code>.
                </p>
              </div>
            </Step>

            <Step number={3} title="Set up the database and auth">
              <p>
                Run every SQL file in{" "}
                <a href={REPO.migrations} className={linkStyles}>
                  database/migrations/
                </a>{" "}
                in filename order, using the Supabase SQL Editor. Then, under{" "}
                <strong className="font-semibold text-neutral-900 dark:text-neutral-100">
                  Authentication → URL Configuration
                </strong>
                , add these redirect URLs:
              </p>
              <CodeBlock label="Redirect URLs" code={"io.supabase.shaire://login-callback/\nio.supabase.shaire://reset-password/"} />
              <p>
                Optional: for instant cross-device sync, add the app's tables to the{" "}
                <InlineCode>supabase_realtime</InlineCode> publication under{" "}
                <strong className="font-semibold text-neutral-900 dark:text-neutral-100">Database → Replication</strong>.
                The README lists the tables.
              </p>
            </Step>

            <Step number={4} title="Deploy the receipt-scanning function">
              <p>The Gemini key is stored as a Supabase secret, so it never ships inside the app.</p>
              <CodeBlock
                label="Terminal"
                code={"supabase secrets set GEMINI_API_KEY=your-gemini-api-key\nsupabase functions deploy scan-receipt"}
              />
            </Step>

            <Step number={5} title="Run it">
              <CodeBlock label="Terminal" code="flutter run" />
              <p>To build per-processor release APKs like the official ones:</p>
              <CodeBlock label="Terminal" code="flutter build apk --release --split-per-abi" />
            </Step>
          </ol>
        </div>
      </div>
    </section>
  );
}

function Step({ number, title, children }: { number: number; title: string; children: ReactNode }) {
  return (
    <li className="relative pl-12">
      <span
        className="absolute top-0 left-0 flex h-8 w-8 items-center justify-center rounded-full bg-brand font-display text-sm font-semibold text-brand-deep"
        aria-hidden="true"
      >
        {number}
      </span>
      <h3 className="pt-1 font-display text-lg font-semibold">
        <span className="sr-only">Step {number}: </span>
        {title}
      </h3>
      <div className="mt-3 space-y-3 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">{children}</div>
    </li>
  );
}
