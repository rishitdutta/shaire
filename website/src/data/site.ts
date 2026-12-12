const REPO_URL = "https://github.com/rishitdutta/shaire";

/** Every outbound link on the site lives here so it can be audited in one place. */
export const REPO = {
  url: REPO_URL,
  readme: `${REPO_URL}#readme`,
  releases: `${REPO_URL}/releases`,
  latestRelease: `${REPO_URL}/releases/latest`,
  issues: `${REPO_URL}/issues`,
  newIssue: `${REPO_URL}/issues/new`,
  pulls: `${REPO_URL}/pulls`,
  license: `${REPO_URL}/blob/main/LICENSE`,
  envExample: `${REPO_URL}/blob/main/.env.example`,
  migrations: `${REPO_URL}/tree/main/database/migrations`,
  tests: `${REPO_URL}/tree/main/test`,
  splitCalculator: `${REPO_URL}/blob/main/lib/services/split_calculator.dart`,
  debtSimplifier: `${REPO_URL}/blob/main/lib/services/debt_simplification_service.dart`,
  offlineQueue: `${REPO_URL}/blob/main/lib/services/offline_queue_service.dart`,
  scanFunction: `${REPO_URL}/tree/main/supabase/functions/scan-receipt`,
  /** GitHub REST endpoint used to show version, sizes and checksums (optional enhancement). */
  latestReleaseApi: "https://api.github.com/repos/rishitdutta/shaire/releases/latest",
} as const;

/**
 * GitHub redirects `/releases/latest/download/<asset>` to that asset in the newest
 * release, so these links keep working without updating the site.
 */
export function latestAssetUrl(assetName: string): string {
  return `${REPO.latestRelease}/download/${assetName}`;
}

export type AndroidBuild = {
  abi: string;
  asset: string;
  label: string;
  detail: string;
  recommended?: boolean;
};

export const ANDROID_BUILDS: AndroidBuild[] = [
  {
    abi: "arm64-v8a",
    asset: "app-arm64-v8a-release.apk",
    label: "Most Android phones",
    detail: "64-bit ARM. Pick this if you're not sure.",
    recommended: true,
  },
  {
    abi: "armeabi-v7a",
    asset: "app-armeabi-v7a-release.apk",
    label: "Older or entry-level phones",
    detail: "32-bit ARM devices.",
  },
  {
    abi: "x86_64",
    asset: "app-x86_64-release.apk",
    label: "Emulators and Chromebooks",
    detail: "64-bit Intel / AMD devices.",
  },
];

export const CURRENCIES = ["INR", "USD", "EUR", "GBP", "JPY", "AUD", "CAD"] as const;
