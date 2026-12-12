import { useState, type ReactNode } from "react";
import { ArrowRight } from "lucide-react";
import { netBalances, simplifyFromNetBalances, totalMoved, type Debt } from "../../lib/debts";
import { formatINR } from "../../lib/money";
import { cn } from "../../utils/cn";

type Node = { id: string; x: number; y: number };

const RADIUS = 24;

const NODES: Node[] = [
  { id: "Aarav", x: 70, y: 70 },
  { id: "Meera", x: 290, y: 70 },
  { id: "Kabir", x: 290, y: 230 },
  { id: "Riya", x: 70, y: 230 },
];

const NODE_STYLES: Record<string, { circle: string; initial: string }> = {
  Aarav: { circle: "fill-[#DCEEFB] dark:fill-[#1B3A54]", initial: "fill-[#0E4A7B] dark:fill-[#9AD1FA]" },
  Meera: { circle: "fill-[#FDE2D8] dark:fill-[#4F241A]", initial: "fill-[#8C2D19] dark:fill-[#FFB5A0]" },
  Kabir: { circle: "fill-[#EBDDF8] dark:fill-[#3A2352]", initial: "fill-[#522582] dark:fill-[#D6B8FB]" },
  Riya: { circle: "fill-[#D6F2EB] dark:fill-[#174239]", initial: "fill-[#0D594B] dark:fill-[#8CE6D2]" },
};

/** Pairwise debts in a group, including a cycle: Aarav → Meera → Kabir → Aarav. */
const BEFORE: Debt[] = [
  { from: "Aarav", to: "Meera", amount: 40000 },
  { from: "Meera", to: "Kabir", amount: 30000 },
  { from: "Kabir", to: "Aarav", amount: 20000 },
  { from: "Riya", to: "Aarav", amount: 25000 },
  { from: "Riya", to: "Kabir", amount: 15000 },
];

const NET = netBalances(
  BEFORE,
  NODES.map((n) => n.id),
);
const AFTER = simplifyFromNetBalances(NET);

type View = "before" | "after";

export function DebtDemo() {
  const [view, setView] = useState<View>("before");
  const debts = view === "before" ? BEFORE : AFTER;

  return (
    <div className="rounded-2xl border border-neutral-200 bg-white shadow-sm dark:border-white/10 dark:bg-night-card dark:shadow-none">
      <div className="flex flex-wrap items-center justify-between gap-3 border-b border-neutral-200 p-4 sm:p-5 dark:border-white/10">
        <div role="group" aria-label="Choose which debts to show" className="inline-flex rounded-xl bg-neutral-100 p-1 dark:bg-white/5">
          <ToggleButton active={view === "before"} onClick={() => setView("before")}>
            Before · {BEFORE.length} debts
          </ToggleButton>
          <ToggleButton active={view === "after"} onClick={() => setView("after")}>
            Simplified · {AFTER.length} payments
          </ToggleButton>
        </div>
        <p className="text-xs text-neutral-500 dark:text-neutral-400">Arrows point from who owes to who is owed</p>
      </div>

      <div className="px-3 pt-4 sm:px-6">
        <svg viewBox="0 0 360 300" className="mx-auto h-auto w-full max-w-md" aria-hidden="true" focusable="false">
          <defs>
            <ArrowMarker id="debt-arrow-neutral" className="fill-neutral-400 dark:fill-neutral-500" />
            <ArrowMarker id="debt-arrow-brand" className="fill-brand-ink dark:fill-brand" />
          </defs>

          <g key={view} className="animate-fade-in">
            {debts.map((debt) => (
              <Edge key={`${debt.from}-${debt.to}`} debt={debt} tone={view === "after" ? "brand" : "neutral"} />
            ))}
          </g>

          {NODES.map((node) => {
            const net = NET.get(node.id) ?? 0;
            const isTop = node.y < 150;
            return (
              <g key={node.id}>
                <circle cx={node.x} cy={node.y} r={RADIUS} className={NODE_STYLES[node.id].circle} />
                <text
                  x={node.x}
                  y={node.y}
                  dy="0.35em"
                  textAnchor="middle"
                  className={cn("text-[15px] font-semibold", NODE_STYLES[node.id].initial)}
                >
                  {node.id.charAt(0)}
                </text>
                <text
                  x={node.x}
                  y={isTop ? node.y - RADIUS - 12 : node.y + RADIUS + 22}
                  textAnchor="middle"
                  className="text-[13px]"
                >
                  <tspan className="fill-neutral-900 font-semibold dark:fill-neutral-100">{node.id}</tspan>
                  <tspan dx="5" className={net >= 0 ? "fill-brand-ink dark:fill-brand" : "fill-neg dark:fill-neg-soft"}>
                    {formatINR(net, { whole: true, signed: true })}
                  </tspan>
                </text>
              </g>
            );
          })}
        </svg>
      </div>

      <dl className="mx-4 grid grid-cols-2 gap-3 border-t border-neutral-200 py-4 sm:mx-5 dark:border-white/10">
        <Stat label="Transfers" before={String(BEFORE.length)} after={String(AFTER.length)} />
        <Stat
          label="Money changing hands"
          before={formatINR(totalMoved(BEFORE), { whole: true })}
          after={formatINR(totalMoved(AFTER), { whole: true })}
        />
      </dl>

      <div className="border-t border-neutral-200 p-4 sm:p-5 dark:border-white/10" aria-live="polite">
        <h4 className="text-sm font-semibold">{view === "before" ? "Who owes whom" : "Payment sequence"}</h4>
        <ol className="mt-2 space-y-1.5 text-sm">
          {debts.map((debt, index) => (
            <li key={`${debt.from}-${debt.to}`} className="flex items-center gap-2">
              <span
                className={cn(
                  "flex h-5 w-5 shrink-0 items-center justify-center rounded-full text-[11px] font-semibold",
                  view === "after"
                    ? "bg-brand-tint text-brand-ink dark:bg-brand/15 dark:text-brand"
                    : "bg-neutral-100 text-neutral-600 dark:bg-white/10 dark:text-neutral-300",
                )}
                aria-hidden="true"
              >
                {index + 1}
              </span>
              <span>
                {debt.from} {view === "before" ? "owes" : "pays"} {debt.to}{" "}
                <span className="font-semibold tabular-nums">{formatINR(debt.amount, { whole: true })}</span>
              </span>
            </li>
          ))}
        </ol>
        <p className="mt-3 text-xs text-neutral-500 dark:text-neutral-400">
          Everyone's net balance is identical in both views — only the route the money takes changes.
        </p>
      </div>
    </div>
  );
}

function ToggleButton({ active, onClick, children }: { active: boolean; onClick: () => void; children: ReactNode }) {
  return (
    <button
      type="button"
      onClick={onClick}
      aria-pressed={active}
      className={cn(
        "rounded-lg px-3 py-1.5 text-sm font-medium transition-colors",
        active
          ? "bg-white text-neutral-900 shadow-sm dark:bg-night-card dark:text-neutral-100"
          : "text-neutral-600 hover:text-neutral-900 dark:text-neutral-400 dark:hover:text-neutral-100",
      )}
    >
      {children}
    </button>
  );
}

function Stat({ label, before, after }: { label: string; before: string; after: string }) {
  return (
    <div>
      <dt className="text-xs text-neutral-500 dark:text-neutral-400">{label}</dt>
      <dd className="mt-1 flex items-center gap-1.5 font-semibold tabular-nums">
        <span className="text-neutral-500 line-through decoration-neutral-400/60 dark:text-neutral-400">{before}</span>
        <ArrowRight className="h-3.5 w-3.5 text-neutral-400" aria-label="becomes" />
        <span className="text-brand-ink dark:text-brand">{after}</span>
      </dd>
    </div>
  );
}

function ArrowMarker({ id, className }: { id: string; className: string }) {
  return (
    <marker
      id={id}
      viewBox="0 0 10 10"
      refX="9"
      refY="5"
      markerWidth="9"
      markerHeight="9"
      markerUnits="userSpaceOnUse"
      orient="auto"
    >
      <path d="M0,0 L10,5 L0,10 z" className={className} />
    </marker>
  );
}

function Edge({ debt, tone }: { debt: Debt; tone: "neutral" | "brand" }) {
  const from = NODES.find((n) => n.id === debt.from);
  const to = NODES.find((n) => n.id === debt.to);
  if (!from || !to) return null;

  const dx = to.x - from.x;
  const dy = to.y - from.y;
  const length = Math.hypot(dx, dy) || 1;
  const ux = dx / length;
  const uy = dy / length;

  const x1 = from.x + ux * (RADIUS + 4);
  const y1 = from.y + uy * (RADIUS + 4);
  const x2 = to.x - ux * (RADIUS + 5);
  const y2 = to.y - uy * (RADIUS + 5);
  const mx = (x1 + x2) / 2;
  const my = (y1 + y2) / 2;

  const label = formatINR(debt.amount, { whole: true });
  const width = 14 + label.length * 7;
  const brand = tone === "brand";

  return (
    <g>
      <line
        x1={x1}
        y1={y1}
        x2={x2}
        y2={y2}
        strokeWidth={2}
        strokeLinecap="round"
        markerEnd={`url(#${brand ? "debt-arrow-brand" : "debt-arrow-neutral"})`}
        className={brand ? "stroke-brand-ink dark:stroke-brand" : "stroke-neutral-400 dark:stroke-neutral-500"}
      />
      <rect
        x={mx - width / 2}
        y={my - 11}
        width={width}
        height={22}
        rx={11}
        strokeWidth={1}
        className={
          brand
            ? "fill-brand-tint stroke-brand dark:fill-[#23421B] dark:stroke-brand/60"
            : "fill-white stroke-neutral-300 dark:fill-night-card dark:stroke-neutral-600"
        }
      />
      <text
        x={mx}
        y={my}
        dy="0.35em"
        textAnchor="middle"
        className={cn(
          "text-[12px] font-semibold",
          brand ? "fill-brand-deep dark:fill-brand-soft" : "fill-neutral-700 dark:fill-neutral-200",
        )}
      >
        {label}
      </text>
    </g>
  );
}
