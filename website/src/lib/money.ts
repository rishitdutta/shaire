/**
 * Money helpers used by the on-page demos. Like the Shaire app, every amount is an
 * integer number of cents (paise) so shares always add up to the bill exactly.
 */

/**
 * Splits `totalCents` equally across `count` people. Leftover cents go to the first
 * people in order — the same rule as `SplitCalculator` in the app.
 * Negative totals (e.g. discounts) are split by magnitude and keep their sign.
 */
export function splitEqualCents(totalCents: number, count: number): number[] {
  if (count <= 0) return [];
  const sign = totalCents < 0 ? -1 : 1;
  const magnitude = Math.abs(Math.round(totalCents));
  const base = Math.floor(magnitude / count);
  const remainder = magnitude - base * count;
  return Array.from({ length: count }, (_, i) => sign * (base + (i < remainder ? 1 : 0)));
}

const inrExact = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 2,
  maximumFractionDigits: 2,
});

const inrWhole = new Intl.NumberFormat("en-IN", {
  style: "currency",
  currency: "INR",
  minimumFractionDigits: 0,
  maximumFractionDigits: 0,
});

/** Formats cents as rupees, e.g. 97900 → "₹979.00". `whole` drops ".00" for round amounts. */
export function formatINR(cents: number, options: { whole?: boolean; signed?: boolean } = {}): string {
  const useWhole = options.whole && cents % 100 === 0;
  const formatted = (useWhole ? inrWhole : inrExact).format(Math.abs(cents) / 100);
  if (cents < 0) return `−${formatted}`;
  if (options.signed && cents > 0) return `+${formatted}`;
  return formatted;
}

/** Formats a byte count the way GitHub shows release asset sizes (e.g. "26.2 MB"). */
export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return "";
  const mb = bytes / (1024 * 1024);
  return mb >= 1 ? `${mb.toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`;
}

export function formatDate(iso: string): string {
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return "";
  return new Intl.DateTimeFormat("en", { day: "numeric", month: "short", year: "numeric" }).format(date);
}
