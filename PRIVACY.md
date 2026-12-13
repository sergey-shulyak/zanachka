# Privacy Policy

Zanachka does not collect any data. This policy applies to the Zanachka app for iPhone.

## What the developer receives

Nothing. The app has no account, no server, no analytics, no advertising and no tracking. The developer cannot see your payments, balances, categories, notes or bank token.

## Where your data is stored

- On your device, in the app's own database. iOS protects it with file protection (the app adds no encryption of its own), and it is excluded from backups.
- If you turn on iCloud sync, in your own private iCloud database. Amounts, descriptions and names are stored as encrypted fields. If you turn on Advanced Data Protection, only your devices hold the keys; without it, Apple holds them, as for most iCloud data. Record identifiers, record types and counts are not encrypted, so Apple can see how many items of each kind you have, but not what they say.
- Your monobank token is stored in the Keychain on this device only. It is never synced to iCloud, exported or logged. It is not in iCloud Backup, but a backup of this device that you encrypt on a computer includes it, and it can be restored only to the same device.
- Files you export (JSON or CSV) go only where you save or share them; you can protect a JSON export with a password.

## Network connections

The app connects only to:

- monobank's API (`api.monobank.ua`), with your token, to read your accounts and statements;
- the National Bank of Ukraine (`bank.gov.ua`), for exchange rates. The requests carry no name, account or amounts, but they show currency codes and dates (with a display currency, month-end dates of your history);
- Binance's public market-data API (`data-api.binance.vision`), for coin prices if you hold crypto. The requests carry no name, account or amounts, but they show the coin codes you hold;
- Apple iCloud, if you turn on sync.

## On-device features

Category suggestions from Apple Intelligence run on your device. Widgets show no amounts unless you turn them on, and the lock screen never shows them. The Live Activity and reminders carry no amounts or names.

## Deleting your data

Delete the app to remove its database from the device. iOS may keep the monobank token in the Keychain after the app is deleted, so first tap Disconnect monobank in the app's Settings, or revoke the token at api.monobank.ua. To remove synced data, delete it in Settings > [your name] > iCloud > Manage Storage.

## Children

The app is not directed at children and collects no data from anyone.

## Changes

Changes to this policy are published in this file in the public repository.

## Contact

Open an issue at [https://github.com/sergey-shulyak/zanachka/issues](https://github.com/sergey-shulyak/zanachka/issues), or report security problems as described in [SECURITY.md](SECURITY.md).
