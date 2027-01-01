# SpendSplit

A minimalist, **offline-first** expense tracker for iOS and Android, built with Flutter.
It splits your bank balance into **Available** (spendable) and **Savings**, with
a biometric lock and a separate USD spending tracker.

> No cloud and no accounts. All data lives on the device (SQLite), and sensitive
> settings are kept in the platform keystore. The one thing that sends data out is
> the optional [Home sync](#home-sync-iphone) to your own computer. The home-screen widget is Android-only
> for now.

---

## Screens

| Home | History | New entry |
|---|---|---|
| ![Home: Available and Savings split](public/01-home.png) | ![History timeline](public/02-history.png) | ![New entry sheet](public/03-add-entry.png) |

| Monthly | Graphs | Goals |
|---|---|---|
| ![Monthly summary and budget](public/04-monthly.png) | ![Spending charts and daily heatmap](public/05-graphs.png) | ![Savings goals](public/06-goals.png) |

| Dollar Tracker | Settings | Lock |
|---|---|---|
| ![USD tracker](public/07-dollar-tracker.png) | ![Settings](public/08-settings.png) | ![Biometric lock](public/09-lock.png) |

<sub>All figures, names and the card number in the screenshots are dummy data.</sub>

---

## Features

- **Split balance**: one bank balance, tracked as Available + Savings. Every figure
  (Total, Available, Savings, Dollar Remaining) is derived from the entries, never stored.
- **Home**: the Available hero figure with a split bar against Savings, this month's
  income / spending / savings, the top goal and the USD allowance.
- **History**: entries as ticket-style coupons grouped by day, with search and
  income / expense / savings filters. Future-dated entries show dashed and stay out
  of balances until their date.
- **Monthly**: income, spending and savings against last month, a monthly budget with a
  pace marker, and a per-category breakdown with optional category budgets.
- **Graphs**: this month's running spend against last month, 12-month spending with an
  income overlay, a 13-week daily-spending heatmap and a 6-month balance trend.
- **Savings goals**: contributions post a linked savings deposit; each goal shows its
  history and a completion forecast from your saving pace.
- **Templates**: save any entry as a template. The three most used appear as quick
  chips, and templates marked *Expected monthly* that haven't been logged yet show on Home.
- **Dollar Tracker**: a fully separate USD ledger with an annual allowance and a
  year-end pace projection. No currency conversion and no effect on BDT figures.
- **Month-end recap**: a dismissible Home card (days 1 to 5) summarising last month.
- **Categories**: six locked defaults plus your own, which you can rename, re-icon and recolour.
- **Backup**: CSV / PDF export, CSV import, and a full JSON backup with a
  hold-to-confirm restore.
- **Bank accounts**: several accounts, each with its own balance, plus the combined one.
  One is **Current**, for daily spending; the others are savings, and their money counts
  as Savings rather than Available. Goal deposits count as part of that money first, so
  nothing is counted twice. Swipe or tap on Home to switch accounts.
  - A message goes to the account whose last digits it prints; a message format can name
    its own account; anything else goes to Current.
  - Money moved between your accounts can be marked so it isn't counted as spending or
    income.
- **Bank emails from Gmail** (iPhone): Trust Bank alert emails become entries too, and
  a payment that sent both a text and an email is added once.
  A payment at a shop you've categorised before gets that category. Only your
  phone and Google are involved. Setup is below.
- **Bank message import**: debit and credit alerts become entries flagged for review,
  with a bank-balance check on Home.
  - Trust Bank alerts are read as they are. For another bank, or new wording, add a
    format under Settings → Message formats: paste a message and tap the amount,
    balance and account number.
  - Android reads Trust Bank SMS directly, on open and in the background. Texts from
    other senders aren't read.
  - iOS has no SMS access, so a Shortcuts automation saves each alert into the app's
    `SMS Inbox` folder, and the app imports it the next time it opens. The automation
    only catches messages containing its trigger words, so add one per wording.
- **Privacy**: biometric lock (Face ID / fingerprint), and balances are hidden in the
  app switcher.

---

## Siri, Shortcuts and on-device AI (iOS 17+)

Say "Add an expense in SpendSplit", "Quick add in SpendSplit", "Check my balance
in SpendSplit" or "Month summary in SpendSplit". The rest (goals, budgets,
templates, editing and deleting entries) is in the Shortcuts app under
SpendSplit.

To let Apple's on-device model add entries, make a shortcut: **Ask for Input**,
then **Use Model** (On-Device) with a prompt such as "Rewrite this as one line
with the amount in taka and the category: (input)", then **Quick Add** with the
model's response. Use Model needs an Apple Intelligence iPhone.

With the app lock on, Siri adds entries but does not read amounts back. Siri
does not touch the app lock, card number, starting balance, SMS import
settings, or backup and restore.

## Home sync (iPhone)

Settings > **Home sync** sends a copy of your data to a small receiver on your
own computer, so a local AI can report on it. It is off until you enter the
receiver's address and code. It sends when the app is opened, after changes and
when you leave it, so the computer has the data as of the last successful send.
Changes made through Siri while the app is closed go with the next send.

The receiver takes `POST /spendsplit` with the code in the `x-sync-code` header.
Plain `http` is accepted only for home-network and Tailscale addresses. The copy leaves out the card number and the stored SMS text, and Restore
refuses it.

## Install

Download the latest build from [Releases](https://github.com/Abrar118/spendsplit/releases).

- **Android**: install the `.apk` (allow installs from unknown sources).
- **iOS**: the `.ipa` is unsigned. Sideload it with a tool that signs it with your own
  Apple ID, such as [AltStore](https://altstore.io) or
  [Sideloadly](https://sideloadly.io). With a free Apple ID the app has to be
  re-signed every 7 days. Or build from source (below).

---

## Gmail setup (once)

1. In the [Google Cloud console](https://console.cloud.google.com), create a project and
   enable the **Gmail API** in it.
2. Set up the OAuth consent screen (**External**), then press **Publish app**. While it
   stays in testing, Google ends the sign-in after 7 days.
3. Create an OAuth client of type **iOS** with bundle ID `com.abrar.spendsplit`, and
   copy its client ID.
4. In the app: Settings → Bank emails from Gmail → paste the ID → **Connect**. Google
   warns that the app is unverified; continue, and leave Gmail access ticked.

---

## Tech stack

| Concern | Choice |
|---|---|
| State | Riverpod |
| Database | Drift (SQLite), schema v10, additive migrations |
| Navigation | GoRouter (ShellRoute + pushed routes) |
| Charts | fl_chart |
| Typography | Platform sans (SF Pro / Roboto) with tabular figures; Doto dot-grid numerals for hero figures |
| Auth | local_auth |
| Secure storage | flutter_secure_storage |
| Files | file_selector, share_plus, path_provider, pdf |
| Widget | home_widget (Android) |
| Design | "Grid Numerals": near-black ground, square modules, one colour per meaning (see `DESIGN.md`) |

Architecture is feature-first MVVM: pure-Dart calculators (unit-tested), exposed
through Riverpod providers and consumed by thin widgets.

```
lib/
├── core/        theme, constants, utils, shared widgets
├── data/        database (tables, daos), models, repositories
├── features/    auth · dashboard · transactions · monthly · graphs · goals · dollar_tracker · export · settings · sms_import · widget
└── providers/   global Riverpod providers
```

---

## Build & run

```bash
flutter pub get
dart run build_runner build --delete-conflicting-outputs   # Drift codegen
flutter run
```

Tests: `flutter test` covers calculator regressions, schema migrations, the backup
round trip, SMS parsing and import, graph series maths, and widget layout guards.

iOS builds need macOS with Xcode. To update an installed app without losing its data,
install over it (`flutter run --release` or `xcrun devicectl device install app`).
Don't uninstall first.
