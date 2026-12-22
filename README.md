<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
  <img src="docs/images/icon-default.png" width="128" height="128" alt="Zanachka app icon">
</picture>

# Zanachka

**A private, local-first expense tracker for iPhone and iPad.**

Zanachka (Ukrainian for a stash put aside) shows where your money went this month and how much you have put aside, without sending your data anywhere.

[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-blue.svg)](LICENSE)
![Platform: iOS and iPadOS 26+](https://img.shields.io/badge/platform-iOS%20%7C%20iPadOS%2026%2B-lightgrey.svg)
![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)
![Status: TestFlight beta](https://img.shields.io/badge/status-TestFlight%20beta-green.svg)

</div>

<p align="center">
  <img src="docs/images/overview-3.png" width="260" alt="Overview: the month's spending as a rosette, with insights">
  &nbsp;
  <img src="docs/images/upcoming-3.png" width="260" alt="Upcoming: regular payments, debts and installments">
  &nbsp;
  <img src="docs/images/savings-3.png" width="260" alt="Savings: jars, cards and cash in one number">
</p>

<p align="center">
  <img src="docs/images/ipad-overview.png" width="400" alt="iPad: sidebar, the month beside its payments, and a receipt">
  &nbsp;
  <img src="docs/images/ipad-upcoming.png" width="400" alt="iPad: Upcoming with a debt open beside the timeline">
</p>

## Features

- **monobank sync** with your personal read-only token, or skip the bank and track by hand
- **One number for the month**: categories ranked by spending, and a rosette drawn from your month; pull the rosette to sync
- **Add entry** from any tab, right above the tab bar; amount fields do sums, so `120+45` works
- **Review cards** suggest a category; swipe to sort, and say "Always put X in Y" once and it is remembered
- **Upcoming**: regular payments, installments, ФОП taxes and debts on one timeline, with reminders; regular payments can be in ₴, $, €, zł or £
- **Debts**: money you lent or borrowed, in any currency, created straight from a payment
- **Savings**: synced and manual cards, jars, cash, crypto and investments in one number, at NBU rates
- **Investments**: mark a payment as money put into one, and see every payment behind it
- **Totals in ₴, $, €, zł or £**, switched from any tab; each payment keeps its own currency
- **Budgets** per category and for the month, and your own categories with 116 icons
- **Only what you need**: switch Upcoming, debts, ФОП taxes, Savings and investments on or off; hiding one deletes nothing
- **iPad**: a sidebar with every section and the month's categories, each list beside the page it opens, and receipts in a side panel
- **Light and dark palettes**, each picked separately
- **ФОП taxes** (sole proprietor), optional
- **Widgets**, a Control Center button and a Live Activity while syncing
- **Apple Intelligence** insights on supported devices, computed on device only
- **Export** to JSON or CSV, with an optional password
- **English and Ukrainian**

## Privacy

- **Local-first**: the database lives on your device. There is no account and no server.
- **Optional iCloud sync** goes to your own private iCloud database; amounts and descriptions are stored as encrypted fields. Record identifiers and counts are not encrypted, and some identifiers are random rather than hashes.
- **No analytics, ads or tracking**, and no third-party SDKs that phone home.
- **The monobank token** stays in the Keychain on this device only, is never synced or exported, and is never logged. Encrypted device backups include it; disconnect monobank in Settings before deleting the app, because iOS may keep it.
- **Face ID** locks the app; the app switcher shows a cover; widgets and the Live Activity hide amounts by default.
- **Network hosts**: monobank (your statements), the National Bank of Ukraine (exchange rates), Binance's public market-data API (coin prices, only if you hold crypto) and iCloud. The rate and price requests carry no name, account or amounts, but show currency or coin codes and dates.

See [PRIVACY.md](PRIVACY.md) for the full policy.

## Connecting monobank

The app walks you through getting your personal monobank token on the Connect step. The token is read-only: the app can read statements but cannot move money.

Zanachka is a free, open-source app made independently. It is not made by, affiliated with or endorsed by monobank, Universal Bank or Fintech-IT Group. monobank is named only as the service Zanachka connects to through its public API.

Not financial or tax advice.

## Building from source

Requirements: Xcode 27.2 or later, iOS 27 SDK; runs on iOS 26 and later.

1. Clone the repo and open `Zanachka.xcodeproj`.
2. In Signing & Capabilities for the `Zanachka` and `ZanachkaWidgetsExtension` targets, pick your own team and change the bundle id and iCloud container to ones you own.
3. Run the `Zanachka` scheme. The `Zanachka Internal` scheme adds an import screen for TestFlight builds.

Launch with the `-fixtures` argument to run on sample data without a bank.

Tests for the shared package:

```sh
cd Packages/ZanachkaKit
swift test
```

## Tech stack

- Swift 6, SwiftUI and Observation; Swift Testing for tests
- [SQLiteData](https://github.com/pointfreeco/sqlite-data) (GRDB + CloudKit sync) for storage
- Foundation Models for on-device insights
- WidgetKit, ActivityKit and App Intents

The app target is thin; everything lives in the `ZanachkaKit` package, split into feature modules (`MonthFeature`, `UpcomingFeature`, `SavingsFeature`, …) on top of `Domain`, `Store`, `BankSync` and `DesignSystem`.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for the contributor grant, and [SECURITY.md](SECURITY.md) to report a vulnerability privately.

## License

[GPL-3.0](LICENSE)
