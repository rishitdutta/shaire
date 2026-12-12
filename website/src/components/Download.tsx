import type { ReactNode } from "react";
import { ChevronDown, CodeXml, Download as DownloadIcon, ExternalLink, RefreshCw, Smartphone } from "lucide-react";
import { QRCodeSVG } from "qrcode.react";
import { ANDROID_BUILDS, REPO, latestAssetUrl } from "../data/site";
import type { ReleaseAsset, ReleaseState } from "../hooks/useLatestRelease";
import { formatBytes, formatDate } from "../lib/money";
import { CodeBlock, CopyButton, SectionHeader, buttonStyles, cardStyles, linkStyles } from "./ui";

export function Download({ releaseState }: { releaseState: ReleaseState }) {
  const { status, release } = releaseState;
  const findAsset = (name: string): ReleaseAsset | undefined => release?.assets.find((a) => a.name === name);

  const primary = ANDROID_BUILDS[0];
  const primaryAsset = findAsset(primary.asset);
  // Prefer the exact versioned URL (so checksums shown match), else GitHub's "latest" redirect.
  const urlFor = (assetName: string) => findAsset(assetName)?.url ?? latestAssetUrl(assetName);

  return (
    <section
      id="download"
      aria-labelledby="download-title"
      className="border-t border-neutral-200 bg-paper py-20 sm:py-24 dark:border-white/10 dark:bg-night-alt"
    >
      <div className="mx-auto max-w-6xl px-4 sm:px-6">
        <SectionHeader
          id="download-title"
          eyebrow="Download"
          title="Get Shaire"
          description="Android builds are published on GitHub Releases. Every link here points to the newest release, so it's always up to date."
        />

        <div className="mt-12 grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1.45fr)_minmax(0,1fr)]">
          {/* Android */}
          <div className={`${cardStyles} p-6 sm:p-8`}>
            <div className="flex flex-wrap items-start justify-between gap-3">
              <div>
                <h3 className="flex items-center gap-2 font-display text-xl font-semibold">
                  <Smartphone className="h-5 w-5 text-brand-ink dark:text-brand" aria-hidden="true" />
                  Android
                </h3>
                <p className="mt-1 text-sm text-neutral-600 dark:text-neutral-400" aria-live="polite">
                  {release ? (
                    <>
                      Version <strong className="font-semibold text-neutral-900 dark:text-neutral-100">{release.tag}</strong>
                      {release.publishedAt && ` · released ${formatDate(release.publishedAt)}`}
                    </>
                  ) : status === "loading" ? (
                    "Checking GitHub for the latest version…"
                  ) : (
                    "Links point to the newest release on GitHub."
                  )}
                </p>
              </div>
              <a href={release?.url ?? REPO.latestRelease} className={`${linkStyles} inline-flex items-center gap-1 text-sm`}>
                Release page
                <ExternalLink className="h-3.5 w-3.5" aria-hidden="true" />
              </a>
            </div>

            <div className="mt-6 flex flex-col gap-6 sm:flex-row sm:items-center sm:justify-between">
              <div>
                <a href={urlFor(primary.asset)} className={buttonStyles.primary}>
                  <DownloadIcon className="h-4 w-4" aria-hidden="true" />
                  Download APK
                </a>
                <p className="mt-2 text-xs text-neutral-500 dark:text-neutral-400">
                  {primary.abi}
                  {primaryAsset?.size ? ` · ${formatBytes(primaryAsset.size)}` : ""}
                  <span className="block">Works on most Android phones</span>
                </p>
              </div>

              <div className="hidden items-center gap-4 rounded-xl border border-neutral-200 p-3 sm:flex dark:border-white/10">
                <div className="rounded-lg bg-white p-1.5">
                  <QRCodeSVG
                    value={latestAssetUrl(primary.asset)}
                    size={88}
                    level="M"
                    marginSize={0}
                    title="QR code linking to the latest Shaire APK for arm64-v8a"
                  />
                </div>
                <p className="max-w-[10rem] text-xs leading-relaxed text-neutral-600 dark:text-neutral-400">
                  On a computer? Scan with your phone's camera to download the APK there.
                </p>
              </div>
            </div>

            <h4 className="mt-10 text-sm font-semibold">All Android builds</h4>
            <p className="mt-1 text-sm text-neutral-600 dark:text-neutral-400">
              Each build targets one processor type, which keeps downloads small. Not sure? Choose{" "}
              <span className="font-mono text-[13px]">arm64-v8a</span>.
            </p>
            <ul className="mt-4 divide-y divide-neutral-200 rounded-xl border border-neutral-200 dark:divide-white/10 dark:border-white/10">
              {ANDROID_BUILDS.map((build) => {
                const asset = findAsset(build.asset);
                return (
                  <li key={build.abi} className="flex flex-wrap items-center gap-x-4 gap-y-3 p-4">
                    <div className="min-w-0 flex-1">
                      <p className="flex flex-wrap items-center gap-2">
                        <span className="font-mono text-sm font-semibold">{build.abi}</span>
                        {asset?.size ? (
                          <span className="text-xs text-neutral-500 dark:text-neutral-400">{formatBytes(asset.size)}</span>
                        ) : null}
                        {build.recommended && (
                          <span className="rounded-full bg-brand-tint px-2 py-0.5 text-[11px] font-semibold text-brand-ink dark:bg-brand/15 dark:text-brand">
                            Recommended
                          </span>
                        )}
                      </p>
                      <p className="mt-0.5 text-sm text-neutral-600 dark:text-neutral-400">
                        {build.label} — {build.detail}
                      </p>
                      {asset?.sha256 && (
                        <p className="mt-1.5 flex min-w-0 items-center gap-1.5 text-xs text-neutral-500 dark:text-neutral-400">
                          <span className="shrink-0 font-medium">SHA-256</span>
                          <code className="truncate font-mono" title={asset.sha256}>
                            {asset.sha256}
                          </code>
                          <CopyButton text={asset.sha256} label={`Copy ${build.abi} SHA-256`} compact />
                        </p>
                      )}
                    </div>
                    <a href={urlFor(build.asset)} className={buttonStyles.small} aria-label={`Download ${build.abi} APK`}>
                      <DownloadIcon className="h-3.5 w-3.5" aria-hidden="true" />
                      APK
                    </a>
                  </li>
                );
              })}
            </ul>

            <div className="mt-6 space-y-3">
              <Disclosure title="How do I install an APK?">
                <ol className="list-decimal space-y-2 pl-5">
                  <li>Download the APK on your Android phone, or scan the QR code from a computer.</li>
                  <li>Open the file from your notifications or the Downloads app.</li>
                  <li>
                    If Android asks, allow your browser or file manager to <em>install unknown apps</em>. That's
                    standard for apps installed outside an app store.
                  </li>
                  <li>Tap Install, open Shaire, and create your account.</li>
                </ol>
                <p className="mt-3">
                  Seeing “App not installed”? Your phone may need the <span className="font-mono text-[13px]">armeabi-v7a</span>{" "}
                  build instead.
                </p>
              </Disclosure>

              <Disclosure title="How do I verify a download?">
                <p>
                  Compare the file's SHA-256 checksum with the one listed above or on the{" "}
                  <a href={release?.url ?? REPO.latestRelease} className={linkStyles}>
                    release page
                  </a>
                  . If they match, the file is exactly what was published.
                </p>
                <div className="mt-3 space-y-2">
                  <CodeBlock label="Linux" code={`sha256sum ${primary.asset}`} />
                  <CodeBlock label="macOS" code={`shasum -a 256 ${primary.asset}`} />
                  <CodeBlock label="Windows (PowerShell)" code={`Get-FileHash ${primary.asset} -Algorithm SHA256`} />
                </div>
              </Disclosure>
            </div>
          </div>

          {/* Side column */}
          <div className="flex flex-col gap-6">
            <div className={`${cardStyles} p-6`}>
              <h3 className="flex items-center gap-2 font-display text-lg font-semibold">
                <CodeXml className="h-5 w-5 text-brand-ink dark:text-brand" aria-hidden="true" />
                iPhone and iPad
              </h3>
              <p className="mt-2 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">
                There's no prebuilt iOS release yet. The Flutter codebase includes an iOS target with WidgetKit
                widgets, so you can build and run it yourself with Xcode.
              </p>
              <a href="#self-host" className={`${linkStyles} mt-3 inline-block text-sm`}>
                Build from source
              </a>
            </div>

            <div className={`${cardStyles} p-6`}>
              <h3 className="flex items-center gap-2 font-display text-lg font-semibold">
                <RefreshCw className="h-5 w-5 text-brand-ink dark:text-brand" aria-hidden="true" />
                Updates are built in
              </h3>
              <p className="mt-2 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">
                The Android app checks GitHub Releases for new versions and downloads the build that matches your
                phone's processor. You can also tap <em>Check for updates</em> in Settings.
              </p>
            </div>

            <div className={`${cardStyles} p-6`}>
              <h3 className="font-display text-lg font-semibold">
                {release ? `What's new in ${release.tag}` : "What's new"}
              </h3>
              {release && release.notes.length > 0 ? (
                <ul className="mt-3 space-y-2 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">
                  {release.notes.slice(0, 4).map((note) => (
                    <li key={note} className="flex gap-2.5">
                      <span className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-brand" aria-hidden="true" />
                      <span>{note}</span>
                    </li>
                  ))}
                </ul>
              ) : (
                <p className="mt-2 text-sm text-neutral-600 dark:text-neutral-400">
                  Release notes for every version are published alongside the downloads.
                </p>
              )}
              <a href={REPO.releases} className={`${linkStyles} mt-4 inline-block text-sm`}>
                Full changelog
              </a>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

function Disclosure({ title, children }: { title: string; children: ReactNode }) {
  return (
    <details className="group rounded-xl border border-neutral-200 dark:border-white/10">
      <summary className="flex items-center justify-between gap-4 rounded-xl px-4 py-3 text-sm font-semibold hover:bg-neutral-50 dark:hover:bg-white/5">
        {title}
        <ChevronDown
          className="h-4 w-4 shrink-0 text-neutral-500 transition-transform group-open:rotate-180"
          aria-hidden="true"
        />
      </summary>
      <div className="px-4 pt-1 pb-4 text-sm leading-relaxed text-neutral-600 dark:text-neutral-400">{children}</div>
    </details>
  );
}
