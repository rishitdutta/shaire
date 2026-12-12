import { Bug, GitPullRequest } from "lucide-react";
import { REPO } from "../data/site";
import { GitHubIcon, Logo } from "./Logo";
import { CodeBlock, buttonStyles } from "./ui";

const FOOTER_LINKS: Array<{ heading: string; links: Array<{ label: string; href: string }> }> = [
  {
    heading: "Product",
    links: [
      { label: "Features", href: "#features" },
      { label: "Download", href: "#download" },
      { label: "FAQ", href: "#faq" },
    ],
  },
  {
    heading: "Developers",
    links: [
      { label: "Source code", href: REPO.url },
      { label: "Self-hosting", href: "#self-host" },
      { label: "Releases", href: REPO.releases },
      { label: "Issues", href: REPO.issues },
    ],
  },
  {
    heading: "Project",
    links: [
      { label: "License (GPL-3.0)", href: REPO.license },
      { label: "README", href: REPO.readme },
    ],
  },
];

export function Footer() {
  return (
    <footer>
      <section aria-labelledby="contribute-title" className="border-t border-neutral-200 py-20 sm:py-24 dark:border-white/10">
        <div className="mx-auto grid max-w-6xl grid-cols-1 items-center gap-10 px-4 sm:px-6 lg:grid-cols-2 lg:gap-16">
          <div>
            <p className="text-sm font-semibold uppercase tracking-wider text-brand-ink dark:text-brand">Contribute</p>
            <h2 id="contribute-title" className="mt-2 font-display text-3xl font-semibold tracking-tight sm:text-4xl">
              Built in the open
            </h2>
            <p className="mt-4 text-lg text-pretty text-neutral-600 dark:text-neutral-400">
              Shaire is made by Team VCRAM and contributors. Bug reports, feature ideas, and pull requests are all
              welcome.
            </p>
            <div className="mt-8 flex flex-col gap-3 sm:flex-row sm:flex-wrap">
              <a href={REPO.newIssue} className={buttonStyles.primary}>
                <Bug className="h-4 w-4" aria-hidden="true" />
                Report a bug
              </a>
              <a href={REPO.url} className={buttonStyles.secondary}>
                <GitHubIcon className="h-4 w-4" />
                Browse the code
              </a>
              <a href={REPO.pulls} className={buttonStyles.secondary}>
                <GitPullRequest className="h-4 w-4" aria-hidden="true" />
                Pull requests
              </a>
            </div>
          </div>
          <div>
            <p className="mb-3 text-sm text-neutral-600 dark:text-neutral-400">
              Before opening a PR, run the checks locally:
            </p>
            <CodeBlock
              label="Terminal"
              code={
                "flutter test                         # unit and widget tests\nflutter analyze                      # static analysis\nflutter run -t lib/widgetbook.dart   # component catalog"
              }
            />
          </div>
        </div>
      </section>

      <div className="border-t border-neutral-200 bg-paper dark:border-white/10 dark:bg-night-alt">
        <div className="mx-auto max-w-6xl px-4 py-12 sm:px-6">
          <div className="grid grid-cols-2 gap-10 md:grid-cols-[minmax(0,1.5fr)_repeat(3,minmax(0,1fr))]">
            <div className="col-span-2 md:col-span-1">
              <Logo />
              <p className="mt-3 max-w-xs text-sm text-neutral-600 dark:text-neutral-400">
                Free and open-source bill splitting and expense management.
              </p>
            </div>
            {FOOTER_LINKS.map((group) => (
              <nav key={group.heading} aria-label={group.heading}>
                <h3 className="text-sm font-semibold">{group.heading}</h3>
                <ul className="mt-3 space-y-2">
                  {group.links.map((link) => (
                    <li key={link.label}>
                      <a
                        href={link.href}
                        className="text-sm text-neutral-600 transition-colors hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-neutral-100"
                      >
                        {link.label}
                      </a>
                    </li>
                  ))}
                </ul>
              </nav>
            ))}
          </div>

          <div className="mt-10 flex flex-col gap-2 border-t border-neutral-200 pt-6 text-xs text-neutral-500 sm:flex-row sm:justify-between dark:border-white/10 dark:text-neutral-400">
            <p>Shaire is free software, released under the GNU General Public License v3.0.</p>
            <p>Splitwise is a trademark of its respective owner. Shaire is not affiliated with Splitwise.</p>
          </div>
        </div>
      </div>
    </footer>
  );
}
