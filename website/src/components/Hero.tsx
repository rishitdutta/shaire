import { Check, Download } from "lucide-react";
import { ANDROID_BUILDS, REPO, latestAssetUrl } from "../data/site";
import type { ReleaseState } from "../hooks/useLatestRelease";
import { formatBytes } from "../lib/money";
import { GitHubIcon } from "./Logo";
import { PhoneMockup } from "./PhoneMockup";
import { buttonStyles, linkStyles } from "./ui";

const HIGHLIGHTS = ["No ads, no subscription", "Works offline", "Self-hostable"];

export function Hero({ releaseState }: { releaseState: ReleaseState }) {
  const build = ANDROID_BUILDS[0];
  const release = releaseState.release;
  const asset = release?.assets.find((a) => a.name === build.asset);
  const downloadUrl = asset?.url ?? latestAssetUrl(build.asset);

  return (
    <section id="top" aria-labelledby="hero-title" className="border-b border-neutral-200 dark:border-white/10">
      <div className="mx-auto grid max-w-6xl grid-cols-1 items-center gap-14 px-4 py-14 sm:px-6 md:py-20 lg:grid-cols-[minmax(0,1.15fr)_minmax(0,0.85fr)] lg:gap-10">
        <div>
          <a
            href={REPO.license}
            className="inline-flex items-center gap-2 rounded-full border border-brand/50 bg-brand-tint px-3 py-1 text-xs font-semibold text-brand-ink transition-colors hover:border-brand dark:border-brand/30 dark:bg-brand/10 dark:text-brand"
          >
            <span className="h-1.5 w-1.5 rounded-full bg-current" aria-hidden="true" />
            Free and open source · GPL-3.0
          </a>

          <h1
            id="hero-title"
            className="mt-6 font-display text-4xl leading-[1.1] font-semibold tracking-tight text-balance sm:text-5xl lg:text-[3.5rem]"
          >
            Split bills fairly.{" "}
            <span className="text-brand-ink dark:text-brand">Settle up with fewer payments.</span>
          </h1>

          <p className="mt-6 max-w-xl text-lg leading-relaxed text-pretty text-neutral-600 dark:text-neutral-400">
            Shaire is a free, open-source alternative to Splitwise. Scan a receipt to split it item by item, let the
            app reduce group debts to the fewest transfers, and keep adding expenses even when you're offline.
          </p>

          <div className="mt-8 flex flex-col gap-3 sm:flex-row">
            <a href={downloadUrl} className={buttonStyles.primary}>
              <Download className="h-4 w-4" aria-hidden="true" />
              Download for Android
            </a>
            <a href={REPO.url} className={buttonStyles.secondary}>
              <GitHubIcon className="h-4 w-4" />
              View source on GitHub
            </a>
          </div>

          <p className="mt-4 text-sm text-neutral-500 dark:text-neutral-400">
            {release ? (
              <>
                Latest {release.tag} · APK for {build.abi}
                {asset?.size ? ` · ${formatBytes(asset.size)}` : ""}
              </>
            ) : (
              <>APK for {build.abi} from GitHub Releases</>
            )}
            {" · "}
            <a href="#download" className={linkStyles}>
              Other devices &amp; iOS
            </a>
          </p>

          <ul className="mt-8 flex flex-wrap gap-x-6 gap-y-2 text-sm text-neutral-700 dark:text-neutral-300">
            {HIGHLIGHTS.map((item) => (
              <li key={item} className="flex items-center gap-2">
                <Check className="h-4 w-4 text-brand-ink dark:text-brand" aria-hidden="true" />
                {item}
              </li>
            ))}
          </ul>
        </div>

        <div className="flex justify-center lg:justify-end">
          <PhoneMockup />
        </div>
      </div>
    </section>
  );
}
