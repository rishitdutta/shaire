import { CloudOff, Scale, Server, ShieldCheck } from "lucide-react";

const FACTS = [
  {
    icon: ShieldCheck,
    title: "Open source, GPL-3.0",
    body: "Read, audit, and fork every line. Improvements stay open too.",
  },
  {
    icon: CloudOff,
    title: "Offline-first",
    body: "Adds, edits, and deletes queue on your phone and sync later.",
  },
  {
    icon: Scale,
    title: "Exact to the paisa",
    body: "Integer-cent math, so shares always add up to the bill.",
  },
  {
    icon: Server,
    title: "Self-hostable",
    body: "Run the backend on your own Supabase project if you prefer.",
  },
];

export function Facts() {
  return (
    <section aria-label="Shaire at a glance" className="border-b border-neutral-200 bg-paper dark:border-white/10 dark:bg-night-alt">
      <ul className="mx-auto grid max-w-6xl grid-cols-1 gap-px px-4 py-10 sm:grid-cols-2 sm:px-6 lg:grid-cols-4">
        {FACTS.map(({ icon: Icon, title, body }) => (
          <li key={title} className="flex gap-3 p-3">
            <Icon className="mt-0.5 h-5 w-5 shrink-0 text-brand-ink dark:text-brand" aria-hidden="true" />
            <div>
              <p className="font-semibold">{title}</p>
              <p className="mt-1 text-sm text-neutral-600 dark:text-neutral-400">{body}</p>
            </div>
          </li>
        ))}
      </ul>
    </section>
  );
}
