import { useEffect, useRef, useState, type ReactNode } from "react";
import { Check, Copy } from "lucide-react";
import { copyText } from "../lib/clipboard";
import { cn } from "../utils/cn";

export const buttonStyles = {
  primary:
    "inline-flex items-center justify-center gap-2 rounded-xl bg-brand px-5 py-3 text-sm font-semibold text-brand-deep shadow-sm transition-colors hover:bg-brand-strong",
  secondary:
    "inline-flex items-center justify-center gap-2 rounded-xl border border-neutral-300 bg-white px-5 py-3 text-sm font-semibold text-neutral-900 transition-colors hover:bg-neutral-50 dark:border-white/15 dark:bg-white/5 dark:text-neutral-100 dark:hover:bg-white/10",
  small:
    "inline-flex items-center justify-center gap-1.5 rounded-lg border border-neutral-300 bg-white px-3 py-1.5 text-sm font-medium text-neutral-900 transition-colors hover:bg-neutral-50 dark:border-white/15 dark:bg-white/5 dark:text-neutral-100 dark:hover:bg-white/10",
} as const;

export const linkStyles =
  "font-medium text-brand-ink underline decoration-brand-ink/30 underline-offset-4 hover:decoration-brand-ink dark:text-brand dark:decoration-brand/40 dark:hover:decoration-brand";

export const cardStyles =
  "rounded-2xl border border-neutral-200 bg-white dark:border-white/10 dark:bg-night-card";

export function SectionHeader({
  id,
  eyebrow,
  title,
  description,
  align = "left",
}: {
  id: string;
  eyebrow: string;
  title: ReactNode;
  description?: ReactNode;
  align?: "left" | "center";
}) {
  return (
    <div className={cn("max-w-2xl", align === "center" && "mx-auto text-center")}>
      <p className="text-sm font-semibold uppercase tracking-wider text-brand-ink dark:text-brand">{eyebrow}</p>
      <h2 id={id} className="mt-2 font-display text-3xl font-semibold tracking-tight text-balance sm:text-4xl">
        {title}
      </h2>
      {description && (
        <p className="mt-4 text-lg text-pretty text-neutral-600 dark:text-neutral-400">{description}</p>
      )}
    </div>
  );
}

/** Avatar colours from the app's light/dark avatar palette (Cobalt, Coral, Plum, Teal). */
const AVATAR_STYLES: Record<string, string> = {
  Aarav: "bg-[#DCEEFB] text-[#0E4A7B] dark:bg-[#1B3A54] dark:text-[#9AD1FA]",
  Meera: "bg-[#FDE2D8] text-[#8C2D19] dark:bg-[#4F241A] dark:text-[#FFB5A0]",
  Kabir: "bg-[#EBDDF8] text-[#522582] dark:bg-[#3A2352] dark:text-[#D6B8FB]",
  Riya: "bg-[#D6F2EB] text-[#0D594B] dark:bg-[#174239] dark:text-[#8CE6D2]",
};

const AVATAR_SIZES = {
  xs: "h-5 w-5 text-[10px]",
  sm: "h-6 w-6 text-[11px]",
  md: "h-8 w-8 text-xs",
  lg: "h-10 w-10 text-sm",
} as const;

export function Avatar({
  name,
  size = "md",
  className,
  decorative = false,
}: {
  name: string;
  size?: keyof typeof AVATAR_SIZES;
  className?: string;
  decorative?: boolean;
}) {
  return (
    <span
      role={decorative ? undefined : "img"}
      aria-label={decorative ? undefined : name}
      aria-hidden={decorative || undefined}
      title={decorative ? undefined : name}
      className={cn(
        "inline-flex shrink-0 select-none items-center justify-center rounded-full font-semibold",
        AVATAR_SIZES[size],
        AVATAR_STYLES[name] ?? "bg-neutral-200 text-neutral-700 dark:bg-neutral-700 dark:text-neutral-200",
        className,
      )}
    >
      {name.charAt(0)}
    </span>
  );
}

export function CopyButton({
  text,
  label = "Copy",
  className,
  compact = false,
}: {
  text: string;
  label?: string;
  className?: string;
  compact?: boolean;
}) {
  const [copied, setCopied] = useState(false);
  const timer = useRef<number | undefined>(undefined);

  useEffect(() => () => window.clearTimeout(timer.current), []);

  async function handleCopy() {
    const ok = await copyText(text);
    if (!ok) return;
    setCopied(true);
    window.clearTimeout(timer.current);
    timer.current = window.setTimeout(() => setCopied(false), 2000);
  }

  return (
    <button
      type="button"
      onClick={handleCopy}
      className={cn(
        "inline-flex shrink-0 items-center gap-1.5 rounded-md text-xs font-medium text-neutral-600 transition-colors hover:bg-neutral-200/70 hover:text-neutral-900 dark:text-neutral-400 dark:hover:bg-white/10 dark:hover:text-neutral-100",
        compact ? "p-1" : "px-2 py-1",
        className,
      )}
      aria-label={compact ? `${label} to clipboard` : undefined}
    >
      {copied ? (
        <Check className="h-3.5 w-3.5 text-brand-ink dark:text-brand" aria-hidden="true" />
      ) : (
        <Copy className="h-3.5 w-3.5" aria-hidden="true" />
      )}
      {!compact && <span>{copied ? "Copied" : label}</span>}
      <span className="sr-only" aria-live="polite">
        {copied ? "Copied to clipboard" : ""}
      </span>
    </button>
  );
}

export function CodeBlock({ code, label }: { code: string; label: string }) {
  return (
    <div className="overflow-hidden rounded-xl border border-neutral-200 bg-neutral-50 dark:border-white/10 dark:bg-[#1c1c1c]">
      <div className="flex items-center justify-between gap-3 border-b border-neutral-200 py-1.5 pr-2 pl-4 dark:border-white/10">
        <span className="truncate font-mono text-xs text-neutral-500 dark:text-neutral-400">{label}</span>
        <CopyButton text={code} />
      </div>
      <pre className="overflow-x-auto p-4 text-[13px] leading-relaxed text-neutral-800 dark:text-neutral-200">
        <code className="font-mono">{code}</code>
      </pre>
    </div>
  );
}

export function InlineCode({ children }: { children: ReactNode }) {
  return (
    <code className="rounded-md bg-neutral-100 px-1.5 py-0.5 font-mono text-[0.85em] text-neutral-800 dark:bg-white/10 dark:text-neutral-200">
      {children}
    </code>
  );
}
