import type { ReactNode } from "react";
import {
  ArrowDownLeft,
  ArrowUpRight,
  Car,
  ChartPie,
  House,
  Plus,
  ShoppingCart,
  UserRound,
  Users,
  Utensils,
} from "lucide-react";
import { Avatar } from "./ui";
import { cn } from "../utils/cn";

/**
 * Illustration of the Shaire home screen: the green Total Balance card, the 3-cell
 * Quick Access strip (live event, most-used group, top friends) and recent activity.
 * Amounts match the receipt example further down the page.
 */
export function PhoneMockup() {
  return (
    <div
      role="img"
      aria-label="Illustration of the Shaire home screen: a total balance of plus ₹1,860, quick access to the Goa trip event, the Flatmates group and two friends, and a list of recent expenses."
      className="w-[290px] shrink-0 rounded-[2.6rem] bg-neutral-900 p-2.5 dark:bg-neutral-800 shadow-2xl shadow-neutral-900/20 ring-1 ring-neutral-900/10 sm:w-[310px] dark:shadow-black/40 dark:ring-white/10"
    >
      <div aria-hidden="true" className="relative overflow-hidden rounded-[2.1rem] bg-[#FAFAF8] text-neutral-900 dark:bg-night dark:text-[#E2E7E0]">
        {/* Status bar */}
        <div className="flex items-center justify-between px-7 pt-3 text-[11px] font-semibold">
          <span>9:41</span>
          <span className="flex items-center gap-1">
            <span className="flex items-end gap-[2px]">
              <span className="h-1.5 w-[3px] rounded-sm bg-current" />
              <span className="h-2 w-[3px] rounded-sm bg-current" />
              <span className="h-2.5 w-[3px] rounded-sm bg-current" />
            </span>
            <span className="ml-1 h-2.5 w-5 rounded-[3px] border border-current p-[1px]">
              <span className="block h-full w-3/4 rounded-[1px] bg-current" />
            </span>
          </span>
        </div>
        <div className="absolute top-2.5 left-1/2 h-5 w-20 -translate-x-1/2 rounded-full bg-neutral-900" />

        <div className="px-4 pt-5 pb-16">
          {/* Greeting */}
          <div className="flex items-center justify-between">
            <div>
              <p className="text-[11px] text-neutral-500 dark:text-neutral-400">Good evening</p>
              <p className="font-display text-lg leading-tight font-semibold">Aarav</p>
            </div>
            <Avatar name="Aarav" size="md" decorative />
          </div>

          {/* Total balance card */}
          <div className="mt-4 rounded-2xl bg-gradient-to-br from-brand to-brand-strong p-4 text-brand-deep">
            <p className="text-[11px] font-medium opacity-80">Total Balance</p>
            <p className="mt-0.5 font-display text-[28px] leading-tight font-semibold">+₹1,860.00</p>
            <div className="mt-3 grid grid-cols-2 gap-2">
              <div className="rounded-xl bg-white/15 px-3 py-2">
                <p className="flex items-center gap-1 text-[10px] font-medium">
                  <ArrowUpRight className="h-3 w-3 text-[#1E4D12]" strokeWidth={2.5} />
                  You get
                </p>
                <p className="text-sm font-semibold">₹2,240.00</p>
              </div>
              <div className="rounded-xl bg-white/15 px-3 py-2">
                <p className="flex items-center gap-1 text-[10px] font-medium">
                  <ArrowDownLeft className="h-3 w-3" strokeWidth={2.5} />
                  You owe
                </p>
                <p className="text-sm font-semibold">₹380.00</p>
              </div>
            </div>
          </div>

          {/* Quick access */}
          <p className="mt-4 mb-2 text-[11px] font-semibold text-neutral-500 dark:text-neutral-400">Quick Access</p>
          <div className="grid grid-cols-3 gap-2">
            <QuickCell
              icon={<span className="text-base leading-none">🏖️</span>}
              title="Goa trip"
              subtitle={
                <span className="flex items-center gap-1 text-brand-ink dark:text-brand">
                  <span className="h-1.5 w-1.5 rounded-full bg-current" /> Live
                </span>
              }
            />
            <QuickCell
              icon={
                <span className="flex h-6 w-6 items-center justify-center rounded-lg bg-[#FAECD1] text-[#784908] dark:bg-[#4A3512] dark:text-[#F9D082]">
                  <Users className="h-3.5 w-3.5" />
                </span>
              }
              title="Flatmates"
              subtitle="Group"
            />
            <QuickCell
              icon={
                <span className="flex -space-x-1.5">
                  <Avatar name="Meera" size="sm" decorative className="ring-2 ring-white dark:ring-night-card" />
                  <Avatar name="Kabir" size="sm" decorative className="ring-2 ring-white dark:ring-night-card" />
                </span>
              }
              title="Friends"
              subtitle="Meera, Kabir"
            />
          </div>

          {/* Recent */}
          <p className="mt-4 mb-2 text-[11px] font-semibold text-neutral-500 dark:text-neutral-400">Recent</p>
          <ul className="space-y-1.5">
            <ActivityRow
              icon={<Utensils className="h-3.5 w-3.5" />}
              tone="bg-[#FDE2D8] text-[#8C2D19] dark:bg-[#4F241A] dark:text-[#FFB5A0]"
              title="Dinner at Spice Route"
              subtitle="You paid ₹979.00"
              amount="+₹752.66"
              positive
            />
            <ActivityRow
              icon={<Car className="h-3.5 w-3.5" />}
              tone="bg-[#DCEEFB] text-[#0E4A7B] dark:bg-[#1B3A54] dark:text-[#9AD1FA]"
              title="Cab to airport"
              subtitle="Meera paid ₹720.00"
              amount="−₹240.00"
            />
            <ActivityRow
              icon={<ShoppingCart className="h-3.5 w-3.5" />}
              tone="bg-[#D6F2EB] text-[#0D594B] dark:bg-[#174239] dark:text-[#8CE6D2]"
              title="Groceries"
              subtitle="You paid ₹1,230.00"
              amount="+₹820.00"
              positive
            />
          </ul>
        </div>

        {/* Add expense button */}
        <div className="absolute right-4 bottom-[62px] flex h-11 w-11 items-center justify-center rounded-2xl bg-brand text-brand-deep shadow-lg shadow-brand-deep/20">
          <Plus className="h-5 w-5" strokeWidth={2.5} />
        </div>

        {/* Bottom navigation */}
        <div className="grid grid-cols-4 border-t border-neutral-200 bg-white px-2 pt-2 pb-3 dark:border-white/10 dark:bg-night-card">
          <NavItem icon={<House className="h-4 w-4" />} label="Home" active />
          <NavItem icon={<Users className="h-4 w-4" />} label="Groups" />
          <NavItem icon={<UserRound className="h-4 w-4" />} label="Friends" />
          <NavItem icon={<ChartPie className="h-4 w-4" />} label="Insights" />
        </div>
      </div>
    </div>
  );
}

function QuickCell({ icon, title, subtitle }: { icon: ReactNode; title: string; subtitle: ReactNode }) {
  return (
    <div className="rounded-xl bg-white p-2 shadow-sm shadow-neutral-900/5 dark:bg-night-card dark:shadow-none">
      <div className="flex h-6 items-center">{icon}</div>
      <p className="mt-1.5 truncate text-[11px] font-semibold">{title}</p>
      <div className="truncate text-[10px] text-neutral-500 dark:text-neutral-400">{subtitle}</div>
    </div>
  );
}

function ActivityRow({
  icon,
  tone,
  title,
  subtitle,
  amount,
  positive = false,
}: {
  icon: ReactNode;
  tone: string;
  title: string;
  subtitle: string;
  amount: string;
  positive?: boolean;
}) {
  return (
    <li className="flex items-center gap-2.5 rounded-xl bg-white px-2.5 py-2 shadow-sm shadow-neutral-900/5 dark:bg-night-card dark:shadow-none">
      <span className={cn("flex h-7 w-7 shrink-0 items-center justify-center rounded-lg", tone)}>{icon}</span>
      <span className="min-w-0 flex-1">
        <span className="block truncate text-[11px] font-semibold">{title}</span>
        <span className="block truncate text-[10px] text-neutral-500 dark:text-neutral-400">{subtitle}</span>
      </span>
      <span
        className={cn(
          "text-[11px] font-semibold tabular-nums",
          positive ? "text-brand-ink dark:text-brand" : "text-neg dark:text-neg-soft",
        )}
      >
        {amount}
      </span>
    </li>
  );
}

function NavItem({ icon, label, active = false }: { icon: ReactNode; label: string; active?: boolean }) {
  return (
    <div className="flex flex-col items-center gap-0.5">
      <span
        className={cn(
          "flex h-6 w-11 items-center justify-center rounded-full",
          active ? "bg-brand/30 text-brand-deep dark:bg-brand/20 dark:text-brand" : "text-neutral-500 dark:text-neutral-400",
        )}
      >
        {icon}
      </span>
      <span
        className={cn(
          "text-[9px] font-medium",
          active ? "text-neutral-900 dark:text-neutral-100" : "text-neutral-500 dark:text-neutral-400",
        )}
      >
        {label}
      </span>
    </div>
  );
}
