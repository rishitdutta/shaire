import { useEffect, useState } from "react";
import { REPO } from "../data/site";

export type ReleaseAsset = {
  name: string;
  size: number;
  url: string;
  sha256?: string;
};

export type Release = {
  tag: string;
  publishedAt: string;
  url: string;
  notes: string[];
  assets: ReleaseAsset[];
};

export type ReleaseState = {
  status: "loading" | "ready" | "unavailable";
  release: Release | null;
};

const CACHE_KEY = "shaire:latest-release:v1";
const CACHE_TTL_MS = 60 * 60 * 1000; // GitHub allows 60 unauthenticated requests/hour.
const TIMEOUT_MS = 8000;

type CacheEntry = { savedAt: number; release: Release };

function readCache(): CacheEntry | null {
  try {
    const raw = localStorage.getItem(CACHE_KEY);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as CacheEntry;
    if (!parsed?.release?.tag || typeof parsed.savedAt !== "number") return null;
    return parsed;
  } catch {
    return null;
  }
}

function writeCache(release: Release) {
  try {
    localStorage.setItem(CACHE_KEY, JSON.stringify({ savedAt: Date.now(), release } satisfies CacheEntry));
  } catch {
    // Storage can be unavailable (private mode, quota) — caching is optional.
  }
}

/** Pulls bullet points out of the release body and strips basic Markdown. */
function parseNotes(body: unknown): string[] {
  if (typeof body !== "string") return [];
  return body
    .split(/\r?\n/)
    .map((line) => line.trim())
    .filter((line) => /^[-*•]\s+/.test(line))
    .map((line) =>
      line
        .replace(/^[-*•]\s+/, "")
        .replace(/\*\*(.+?)\*\*/g, "$1")
        .replace(/`([^`]+)`/g, "$1")
        .replace(/\[([^\]]+)\]\([^)]+\)/g, "$1")
        .trim(),
    )
    .filter(Boolean);
}

function parseRelease(data: unknown): Release | null {
  if (!data || typeof data !== "object") return null;
  const d = data as Record<string, unknown>;
  if (typeof d.tag_name !== "string") return null;

  const assets: ReleaseAsset[] = Array.isArray(d.assets)
    ? d.assets.flatMap((a): ReleaseAsset[] => {
        if (!a || typeof a !== "object") return [];
        const asset = a as Record<string, unknown>;
        if (typeof asset.name !== "string" || typeof asset.browser_download_url !== "string") return [];
        const digest = typeof asset.digest === "string" ? asset.digest : "";
        return [
          {
            name: asset.name,
            size: typeof asset.size === "number" ? asset.size : 0,
            url: asset.browser_download_url,
            sha256: digest.startsWith("sha256:") ? digest.slice(7) : undefined,
          },
        ];
      })
    : [];

  return {
    tag: d.tag_name,
    publishedAt: typeof d.published_at === "string" ? d.published_at : "",
    url: typeof d.html_url === "string" ? d.html_url : REPO.latestRelease,
    notes: parseNotes(d.body),
    assets,
  };
}

/**
 * Fetches details of the newest GitHub release (version, sizes, SHA-256 digests).
 * Purely an enhancement: every download link on the site works without it.
 */
export function useLatestRelease(): ReleaseState {
  const [state, setState] = useState<ReleaseState>(() => {
    const cached = readCache();
    return cached ? { status: "ready", release: cached.release } : { status: "loading", release: null };
  });

  useEffect(() => {
    const cached = readCache();
    if (cached && Date.now() - cached.savedAt < CACHE_TTL_MS) return;

    let cancelled = false;
    const controller = new AbortController();
    const timer = window.setTimeout(() => controller.abort(), TIMEOUT_MS);

    fetch(REPO.latestReleaseApi, {
      signal: controller.signal,
      headers: { Accept: "application/vnd.github+json" },
    })
      .then((res) => {
        if (!res.ok) throw new Error(`GitHub API responded with ${res.status}`);
        return res.json();
      })
      .then((json) => {
        const release = parseRelease(json);
        if (!release) throw new Error("Unexpected release payload");
        writeCache(release);
        if (!cancelled) setState({ status: "ready", release });
      })
      .catch(() => {
        if (cancelled) return;
        // Keep stale cached data if we have it; otherwise fall back to plain links.
        setState((prev) => (prev.release ? prev : { status: "unavailable", release: null }));
      })
      .finally(() => window.clearTimeout(timer));

    return () => {
      cancelled = true;
      window.clearTimeout(timer);
      controller.abort();
    };
  }, []);

  return state;
}
