---
name: shaire-system-design-guardrails
description: System design, Flutter engineering, Provider state, and Supabase sync guardrails for Shaire. Enforces cross-cutting consistency across lib/providers, lib/services, lib/database, and lib/widgets whenever isolated features or bug fixes are implemented.
---

# Shaire Engineering & System Design Guardrails

## Purpose
Prevent isolated feature additions from degrading system consistency, UI cohesion, or offline reliability. Keep the existing layer structure (`lib/database`, `lib/models`, `lib/providers`, `lib/screens`, `lib/services`, `lib/theme`, `lib/widgets`) clean and decoupled rather than forcing an architectural rewrite.

---

## 1. Pre-Implementation Impact Check
Before writing or editing code for an isolated feature, trace its blast radius across existing layers:

```text
🛡️ SYSTEM IMPACT CHECK
- Affected Layers: [ screens | widgets | providers | services | database ]
- Mutation Path: [ Read-only | Direct RPC | Offline Queue + Cache Invalidation ]
- Currency & Math: [ Integer minor units only | Per-currency isolation preserved ]
- UI Adaptivity: [ Phone (<720dp) + Tablet/Desktop (>=720dp) | Light + Dark tokens ]
- Widgetbook / Tests: [ New shared widget registered? | Unit test needed for math/sync? ]
```

---

## 2. Layer Boundaries & Separation of Concerns
Respect strict one-way responsibility across the existing folders so features don't turn into monolith files:

- **`lib/screens/` & `lib/widgets/` (Pure Presentation):**
  - Zero direct Supabase client calls, SQL/RPC names, or JSON parsing inside widgets.
  - Zero domain math (split calculations, balance netting, currency conversion, forecasting) inside `build()` or `State` classes.
  - Keep files focused: if a screen exceeds ~300 lines or builds independent sub-sections, extract private sub-widgets or reusable components into `lib/widgets/`.
- **`lib/providers/` (State Orchestration):**
  - `ChangeNotifier` classes coordinate between `services/` and `database/` DAOs, hold UI state (`isLoading`, `error`, cached views), and call `notifyListeners()`.
  - Avoid cross-provider spaghetti: providers must not hold mutable references to sibling providers. Pass required IDs/inputs explicitly from the action trigger or coordinate via a service.
- **`lib/services/` (Pure Domain & Infrastructure Logic):**
  - Stateless or well-encapsulated engines (split math, min-cash-flow debt simplification, offline mutation queue, TTL memory cache, realtime bus, PDF/CSV export).
  - Services must remain completely independent of Flutter `BuildContext` and UI widgets.
- **`lib/database/` (Data Access & RPC Contracts):**
  - All Supabase table queries, multi-step atomic RPC calls, and row-to-model serialization live exclusively here.

---

## 3. Data Integrity, Offline Sync & Caching Guardrails
Every isolated feature that reads or mutates data must plug into the existing reliability pipeline rather than bypassing it:

1. **Offline-First Writes:** Any user-facing create, update, or delete action must support the **offline mutation queue** with an idempotency key / deterministic client ID—never assume live network connectivity.
2. **Atomic Multi-Table Writes:** Any mutation touching more than one table (e.g., `expenses` + `expense_participants`, or settlements + balances) must execute via an atomic PostgreSQL RPC in `database/migrations/`, never as sequential client-side `insert`/`update` calls that can partially fail.
3. **Cache & Realtime Coherence:**
   - Every write path must invalidate or optimistically update the relevant **TTL memory cache** keys immediately so tab switches never flash stale numbers.
   - Verify whether new tables or columns require subscription updates on the shared `postgres_changes` Realtime channel.
4. **Integer Minor-Unit & Multi-Currency Invariants:**
   - All monetary storage, split allocation, and debt simplification must operate strictly in `int` minor units (cents/paise). Convert to formatted strings only at the final text-rendering leaf.
   - Never aggregate, net, or simplify balances across different currencies (`INR`, `USD`, `EUR`, `GBP`, `JPY`, `AUD`, `CAD`) without an explicit, user-visible currency group boundary.
5. **Custom vs. Registered Friends Parity:** Any feature involving participants, splits, settlements, or exports must handle both registered `profiles` and unlinked `custom_friends` gracefully without null-crash assumptions.

---

## 4. Flutter Performance & `Provider` Discipline
Prevent frame drops, memory leaks, and cascade rebuilds as the app grows:

- **Granular Rebuilds:** Never wrap a whole screen in `context.watch<SomeProvider>()` when only a sub-tree needs updates. Use `context.select<T, R>()` or scoped `Selector` / `Consumer` widgets, and always use `context.read<T>()` inside button callbacks (`onPressed`, `onSubmitted`).
- **Async Lifecycle Safety:** Always check `if (!context.mounted) return;` (or `if (!mounted) return;` in `State`) before using `BuildContext`, showing a `SnackBar`, or navigating after any `await`.
- **Resource Disposal:** Every `TextEditingController`, `ScrollController`, `FocusNode`, `AnimationController`, `Timer`, or `StreamSubscription` created in a widget or provider must be disposed in `dispose()`.
- **List & Chart Efficiency:** Use `ListView.builder` / `SliverList.builder` for unbounded feeds (expenses, activity, notifications), `const` constructors wherever possible, and pre-compute chart series (`fl_chart`) outside `build()`.

---

## 5. UI Consistency, Adaptive Layout & Design Tokens
New features must look and feel native to the rest of the app on day one:

- **Strict Theme Token Usage:** Pull all colors, surface elevations, borders, and text styles from `lib/theme/`. Never hardcode hex values or raw `Colors.*` that break light/dark mode parity.
- **Responsive Breakpoint (`>= 720 dp`):** Every new screen, modal, or graph control must work seamlessly across both compact phone viewports (Bottom Navigation) and wide tablet/desktop/web viewports (`NavigationRail`). Constrain wide-screen form/card max-widths (`ConstrainedBox(maxWidth: ...)`) instead of stretching inputs edge-to-edge.
- **Complete 4-State Handling:** Every async view or component must explicitly handle:
  1. `Loading` (non-janky placeholder/indicator)
  2. `Empty` (clear message + actionable next step)
  3. `Error` (non-destructive retry option; surface queued/rejected sync errors clearly if offline)
  4. `Populated` (with `FontFeature.tabularFigures()` on currency columns and safe `TextOverflow.ellipsis` on user/merchant names)
- **Component Reuse & Widgetbook:** Check `lib/widgets/` before building any new pill, card, sheet, or split control. When creating a genuinely new shared widget, add a story/use-case entry to `lib/widgetbook.dart` so visual regressions are easy to spot.

---

## 6. Security, Secrets & Quality Gate
Before considering any feature or fix complete:

1. **Zero Client Secrets:** Only public values (`SUPABASE_URL`, `SUPABASE_ANON_KEY`) belong in `.env.public` or `--dart-define`. API keys (like `GEMINI_API_KEY`) and privileged operations must stay inside Supabase Edge Functions (`supabase/functions/`) and RLS-protected RPCs.
2. **Database RLS First:** Any new table or column added in `database/migrations/` must ship with Row Level Security (RLS) policies enabled in the same migration file.
3. **Verification Gate:**
   - Run `flutter analyze` — zero new warnings or lint violations against `analysis_options.yaml`.
   - Run `flutter test` — add or update unit tests in `test/` whenever touching split math, balance/settlement calculations, currency handling, or offline queue replay logic.
