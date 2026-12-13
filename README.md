# ![Shaire App](assets/images/logo-full.png?text=Shaire+App+Logo)

**[Website](https://rishitdutta.github.io/shaire/)** · **[Latest Release](https://github.com/rishitdutta/shaire/releases/latest)**

Split bills, simplify group debts, and track spending with AI receipt scanning.

Shaire is an open-source Flutter app backed by Supabase for managing shared expenses between friends and groups. Scan receipts into itemized splits with Gemini, simplify tangled group debts with an interactive graph, work offline without losing edits, and export statements as PDF or CSV.

## Screenshots

<table>
  <tr>
    <td><img src="screenshots/landing-dark.png" alt="Landing Screen Dark"/></td>
    <td><img src="screenshots/home.png" alt="Home Screen"/></td>
    <td><img src="screenshots/add-expense.png" alt="Add Expense Screen"/></td>
  </tr>
</table>

## Features

### Expense Splitting & Settlements

- **Flexible splits & inline calculator** — Split equally, by exact amounts, or by percentage, with single or multiple payers. Built-in arithmetic expressions (`+`, `-`, `*`, `/`) work directly inside total and manual share inputs, and all split math runs in integer cents so shares always match the bill total.
- **Per-member group splits** — Selecting a group expands its members so you can include or exclude specific people while keeping the expense tagged to the group.
- **Friends, custom contacts & quick expenses** — Add registered users by username, email, or `io.supabase.shaire://add-friend` deep link, or track balances with custom (name-only) friends and link them later. Select friends in the Friends tab and tap **`+`** to start an expense with them pre-added, or long-press a friend for an instant quick expense.
- **Explicit settlements** — Record full or partial settlements in either direction with optional notes and full history.
- **Drafts & quick tags** — Unfinished expenses auto-save locally; reusable quick tags speed up repeat entries.

### Group Events & Quick Access

- **Events inside groups** — Organize trips or occasions (e.g., *"Goa trip"*) for a subset of group members with optional dates, emoji, and event currency while keeping overall group balances unified.
- **Event balances & summaries** — View day-grouped event expenses, per-event simplified debts with one-tap settlement (recognizing debts already settled at the group level), category/daily breakdowns, and exportable PDF trip summaries.
- **Live-event smart defaults** — Adding an expense to a group with one ongoing event pre-selects that event and its members automatically, with quick switching or unlinking.
- **Home Quick Access** — The Home dashboard pairs the green **Total Balance** summary card with a 3-cell **Quick Access** strip featuring your ongoing (or next upcoming) event, most-used group, and top 2 friends (tap to open, long-press for quick expense).

### Home Screen Widgets & Deep Links

- **Add Expense widget** — Shows live get/owe/net totals and shortcuts to **Add Expense**, **Scan Receipt**, or an active live event.
- **Quick Friends widget** — Pin up to 4 friends with their live net balance and tap any friend to launch their quick expense modal straight from the home screen.
- **Deep link routing** — Supports `shaire://add-expense`, `shaire://quick-expense`, `shaire://configure-widgets`, and `shaire://group/<id>/event/<id>`.

### AI Receipt Scanning & Analytics

- **Receipt OCR & itemization** — Snap or upload a receipt photo to extract merchant name, date, total, individual line items, taxes/fees, and discounts via the `scan-receipt` Supabase Edge Function (`gemini-3.5-flash-lite`), then assign items to individual people.
- **Spending charts & forecasting** — View category breakdowns, weekly spending trends, and paid-breakdown charts, alongside daily/weekly/monthly spending forecasts.

### Group Debt Simplification

- **Minimum-cash-flow simplification** — Reduces circular or multi-hop group debts to the fewest transfers needed, computed independently per currency so different currencies are never mixed.
- **Interactive debt graph** — Visualizes who owes whom as a directed graph with tap-to-highlight per member and pinch-to-zoom for larger groups.

### Reliability, Sync & Exports

- **Offline mutation queue** — Expense creates, edits, and deletes queue locally when offline and replay idempotently on reconnect, with a visible retry/discard list for server-rejected writes.
- **Memory cache + Supabase Realtime** — Per-key TTL caching keeps tab switches instant while a shared `postgres_changes` channel syncs cross-device updates.
- **PDF & CSV exports** — Generate formatted split-bill PDF statements (with optional receipt image) and export full expense and settlement history to CSV.
- **Multi-currency & adaptive UI** — Supports INR (default), USD, EUR, GBP, JPY, AUD, and CAD; adapts from a bottom navigation bar on phones to a `NavigationRail` on wider screens (`>= 720 dp`) with system/light/dark themes.
- **Android split-ABI OTA updates** — Checks GitHub Releases for newer releases and automatically downloads the APK matching the device's supported CPU ABI (`arm64-v8a`, `armeabi-v7a`, `x86_64`, or universal fallback).

## Tech Stack

| Layer | Technology |
| --- | --- |
| Client | Flutter, Dart (`^3.5.4`), Provider, `fl_chart`, `pdf` / `printing`, `home_widget`, `ota_update` |
| Native Widgets | Android `AppWidgetProvider` (Kotlin) & iOS WidgetKit extension (Swift) |
| Backend | Supabase (Auth, PostgreSQL with RLS & RPCs, Realtime, Storage, Edge Functions) |
| Receipt OCR | Google Gemini (`gemini-3.5-flash-lite`) via `supabase/functions/scan-receipt` |
| Spending Forecast | Python prediction service (`PredictionService`) |

## Project Structure

```text
shaire/
├── lib/
│   ├── database/          # Supabase table/RPC models & DAOs (expenses, groups, group_events, payments, etc.)
│   ├── models/            # Expense categories and ledger row models
│   ├── providers/         # ChangeNotifier state (expenses, groups, events, friends, currency, analytics, predictions)
│   ├── screens/           # App screens (home, groups, event details, expenses, add expense, widget settings, profile, auth)
│   ├── services/          # Split calculator, debt simplification, offline queue, cache, realtime, deep links, widget sync, PDF/CSV export, OTA updates
│   ├── theme/             # Light/dark palettes and semantic color tokens
│   ├── widgets/           # Quick access strip, debt graph, receipt scanner, split & calculator controls, charts, notifications sheet
│   ├── main.dart
│   └── widgetbook.dart    # Component showcase
├── android/               # Android host + AddExpenseWidgetProvider & QuickFriendsWidgetProvider
├── ios/ShaireWidgets/     # iOS WidgetKit extension
├── database/
│   └── migrations/        # Ordered PostgreSQL migrations and RPC definitions
├── supabase/
│   └── functions/
│       └── scan-receipt/  # Deno Edge Function calling Gemini 3.5 Flash-Lite
├── website/               # Product landing page (deployed to GitHub Pages)
└── test/                  # Unit and widget tests
```

## Getting Started

### Prerequisites

- Flutter SDK (Dart `^3.5.4`)
- A Supabase project
- A Google AI Studio API key (for receipt scanning)
- Supabase CLI (to deploy the Edge Function)

### 1. Clone and install dependencies

```bash
git clone https://github.com/rishitdutta/shaire.git
cd shaire
flutter pub get
```

### 2. Configure public environment variables

Create `.env.public` at the project root using `.env.example` as a reference:

```env
SUPABASE_URL=https://your-project.supabase.co
SUPABASE_ANON_KEY=your-anon-key
```

`.env.public` is bundled as a Flutter asset so plain `flutter run` works out of the box. Put only public Supabase values here—never add `GEMINI_API_KEY` or service-role keys. You can also override these at build time with `--dart-define=SUPABASE_URL=... --dart-define=SUPABASE_ANON_KEY=...`.

### 3. Set up the Supabase database & auth

Run the SQL migrations in `database/migrations/` in chronological order in your Supabase SQL Editor:

1. `20261205_baseline_rpcs.sql`
2. `20261206_group_expenses_rpc.sql`
3. `20261207_atomic_expense_save.sql`
4. `20261208_safe_reset_and_write_rules.sql`
5. `20261209_settlement_kind_and_balances.sql`
6. `20261210_client_id_and_quick_tags.sql`
7. `20261211_group_events.sql`

Under **Authentication → URL Configuration**, add the mobile deep-link redirects:

- `io.supabase.shaire://login-callback/`
- `io.supabase.shaire://reset-password/`

*(Optional, for instant cross-device sync)* Under **Database → Replication**, add the app tables (`expenses`, `expense_participants`, `payments`, `balances`, `groups`, `group_members`, `group_events`, `group_event_members`, `friendships`, `custom_friends`, `notifications`, `profiles`) to the `supabase_realtime` publication.

### 4. Deploy the receipt-scanning Edge Function

The Gemini API key stays server-side in Supabase secrets and is never shipped in the app binary:

```bash
supabase secrets set GEMINI_API_KEY=your-gemini-api-key
supabase functions deploy scan-receipt
```

### 5. Run the app

```bash
flutter run
```

## Development & Testing

```bash
# Run unit and widget tests
flutter test

# Static analysis
flutter analyze

# Launch the Widgetbook component catalog
flutter run -t lib/widgetbook.dart

# Build split-per-ABI release APKs for Android distribution / GitHub Releases
flutter build apk --release --split-per-abi
```

## Contributing

Issues and pull requests are welcome. If you're changing split math, balance logic, or offline sync, please add or update tests in `test/` and make sure `flutter test` and `flutter analyze` pass before opening a PR.

## License

Licensed under the GNU General Public License v3.0.

---

Built by Team **VCRAM**
