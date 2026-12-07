# Zanachka

Zanachka (Ukrainian for a stash put aside) is a personal expense tracker for iPhone, built around monobank. It shows where your money went this month and how much you have put aside, without sending your data anywhere. iPad and Mac versions are in progress.

## Privacy model

- Local-first: the database lives on your device. There is no account and no server.
- Optional iCloud sync goes to your own private iCloud database; amounts and descriptions are stored as encrypted fields, and record names are hashes.
- No analytics, no ads, no tracking, no third-party SDKs that phone home.
- The monobank token stays in the Keychain on this device only, is never synced or exported, and is never logged.
- Face ID locks the app; the app switcher shows a cover; widgets and the Live Activity hide amounts by default.
- The only network hosts are monobank (your statements), the National Bank of Ukraine (exchange rates), Binance's public market-data API (coin prices, only if you hold crypto) and iCloud.

See [PRIVACY.md](PRIVACY.md) for the full policy.

## Features

- Connect monobank with your personal token, or skip it and track by hand
- One total for the month, categories ranked by spending, and a rosette drawn from your month
- Review cards suggest a category; say "Always put X in Y" once and it is remembered
- Upcoming: regular payments, installments and debts on one timeline, with reminders
- Savings: cards, jars, cash, crypto and investments in one number, at NBU rates
- Budgets per category and for the month
- Optional ФОП (sole proprietor) taxes
- Widgets, a Control Center button and a Live Activity while syncing
- Suggestions from Apple Intelligence on supported devices, on device only
- Export to JSON or CSV, with an optional password
- English and Ukrainian

## Build

Requirements: Xcode 27.2 or later, iOS 27 SDK.

1. Clone the repo and open `Zanachka.xcodeproj`.
2. In Signing & Capabilities for the `Zanachka` and `ZanachkaWidgetsExtension` targets, pick your own team and change the bundle id and iCloud container to ones you own.
3. Run the `Zanachka` scheme. The `Zanachka Internal` scheme adds an import screen for TestFlight builds.

Tests for the shared package:

```sh
cd Packages/ZanachkaKit
swift test
```

Launch with the `-fixtures` argument to run on sample data without a bank.

## Getting a monobank token

1. Open [api.monobank.ua](https://api.monobank.ua/) and sign in by scanning the QR code with the monobank app.
2. Activate your personal token and copy it.
3. Paste it into Zanachka on the Connect step. The token is read-only: the app can read statements but cannot move money.

Zanachka is not affiliated with monobank.

## License

[GPL-3.0](LICENSE). See [CONTRIBUTING.md](CONTRIBUTING.md) for the contributor grant and [SECURITY.md](SECURITY.md) for reporting vulnerabilities.
