# Privacy Policy

Zanachka does not collect any data. This policy applies to the Zanachka app for iPhone, iPad and Mac.

## What the developer receives

Nothing. The app has no account, no server, no analytics, no advertising and no tracking. The developer cannot see your payments, balances, categories, notes or bank token.

## Where your data is stored

- On your device, in the app's own database, protected by iOS file protection and excluded from iCloud Backup.
- If you turn on iCloud sync, in your own private iCloud database. Amounts, descriptions and names are stored as encrypted fields; with Advanced Data Protection they are end-to-end encrypted. Only your Apple Account can read them.
- Your monobank token is stored in the Keychain on this device only. It is never synced, backed up, exported or logged.
- Files you export (JSON or CSV) go only where you save or share them; you can protect a JSON export with a password.

## Network connections

The app connects only to:

- monobank's API (`api.monobank.ua`), with your token, to read your accounts and statements;
- the National Bank of Ukraine (`bank.gov.ua`), for exchange rates, without any personal data;
- Binance's public market-data API (`data-api.binance.vision`), for coin prices if you hold crypto, without any personal data;
- Apple iCloud, if you turn on sync.

## On-device features

Category suggestions from Apple Intelligence run on your device. Widgets show no amounts unless you turn them on, and the lock screen never shows them. The Live Activity and reminders carry no amounts or names.

## Deleting your data

Delete the app to remove its data from the device. To remove synced data, delete it in Settings > [your name] > iCloud > Manage Storage. Revoke the monobank token at api.monobank.ua.

## Children

The app is not directed at children and collects no data from anyone.

## Changes

Changes to this policy are published in this file in the public repository.

## Contact

Open an issue at [https://github.com/sergey-shulyak/zanachka/issues](https://github.com/sergey-shulyak/zanachka/issues), or report security problems as described in [SECURITY.md](SECURITY.md).
