# ![Shaire App](assets/images/logo-full.png?text=Shaire+App+Logo)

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

- **Flexible splits** — Split equally, by exact amounts, or by percentage, with single or multiple payers. All split math runs in integer cents so shares always add up to the exact bill total.
- **Per-member group splits** — Selecting a group expands its members so you can include or exclude specific people while keeping the expense tagged to the group.
- **Friends & custom contacts** — Add registered users by username, email, or `io.supabase.shaire://add-friend` deep link, or track balances with custom (unlinked) friends and link them later.
- **Explicit settlements** — Record full or partial settlements in either direction with optional notes and full history.
- **Drafts & quick tags** — Unfinished expenses auto-save locally; reusable quick tags speed up repeat entries.

### AI Receipt Scanning & Analytics

- **Receipt OCR & itemization** — Snap or upload a receipt photo to extract merchant name, date, total, individual line items, taxes/fees, and discounts via the `scan-receipt` Supabase Edge Function (`gemini-2.5-flash`), then assign items to individual people.
- **Spending charts & forecasting** — View category breakdowns, weekly spending trends, and paid-breakdown charts, alongside daily/weekly/monthly spending forecasts.

### Group Debt Simplification

- **Minimum-cash-flow simplification** — Reduces circular or multi-hop group debts to the fewest transfers needed, computed independently per currency so different currencies are never mixed.
- **Interactive debt graph** — Visualizes who owes whom as a directed graph with tap-to-highlight per member and pinch-to-zoom for larger groups.

### Reliability, Sync & Exports

- **Offline mutation queue** — Expense creates, edits, and deletes queue locally when offline and replay idempotently on reconnect, with a visible retry/discard list for server-rejected writes.
- **Memory cache + Supabase Realtime** — Per-key TTL caching keeps tab switches instant while a shared `postgres_changes` channel syncs cross-device updates.
- **PDF & CSV exports** — Generate formatted split-bill PDF statements (with optional receipt image) and export full expense and settlement history to CSV.
- **Multi-currency & adaptive UI** — Supports INR (default), USD, EUR, GBP, JPY, AUD, and CAD; adapts from a bottom navigation bar on phones to a `NavigationRail` on wider screens (`>= 720 dp`) with system/light/dark themes.
- **Android OTA updates** — Checks GitHub Releases for newer APKs and prompts in-app updates.

## Tech Stack

| Layer | Technology |
| --- | --- |
| Client | Flutter, Dart (`^3.5.4`), Provider, `fl_chart`, `pdf` / `printing`, `ota_update` |
| Backend | Supabase (Auth, PostgreSQL with RLS & RPCs, Realtime, Storage, Edge Functions) |
| Receipt OCR | Google Gemini (`gemini-2.5-flash`) via `supabase/functions/scan-receipt` |
| Spending Forecast | Python prediction service (`PredictionService`) |

## Project Structure

```text
shaire/
├── lib/
│   ├── database/          # Supabase table/RPC models & DAOs (expenses, groups, payments, etc.)
│   ├── models/            # Expense categories and ledger row models
│   ├── providers/         # ChangeNotifier state (expenses, groups, friends, currency, analytics, predictions)
│   ├── screens/           # App screens (home, groups, expenses, add expense, activity, profile, auth)
│   ├── services/          # Split calculator, debt simplification, offline queue, cache, realtime, PDF/CSV export, OTA updates
│   ├── theme/             # Light/dark palettes and semantic color tokens
│   ├── widgets/           # Debt graph, receipt scanner, split controls, charts, notifications sheet
│   ├── main.dart
│   └── widgetbook.dart    # Component showcase
├── database/
│   └── migrations/        # Ordered PostgreSQL migrations and RPC definitions
├── supabase/
│   └── functions/
│       └── scan-receipt/  # Deno Edge Function calling Gemini 2.5 Flash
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

Under **Authentication → URL Configuration**, add the mobile deep-link redirects:

- `io.supabase.shaire://login-callback/`
- `io.supabase.shaire://reset-password/`

*(Optional, for instant cross-device sync)* Under **Database → Replication**, add the app tables (`expenses`, `expense_participants`, `payments`, `balances`, `groups`, `group_members`, `friendships`, `custom_friends`, `notifications`, `profiles`) to the `supabase_realtime` publication.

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
```

## Contributing

Issues and pull requests are welcome. If you're changing split math, balance logic, or offline sync, please add or update tests in `test/` and make sure `flutter test` and `flutter analyze` pass before opening a PR.

## License

Licensed under the GNU General Public License v3.0.

---

Built by Team **VCRAM**
