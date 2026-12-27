# BetterBlue Troubleshooting

If none of the below fixes your issue, [open a GitHub issue](https://github.com/schmidtwmark/BetterBlue/issues).

## Resolving Login Issues

- Verify the credentials work in the official MyHyundai or Kia app.
- Make sure the region matches where your vehicle is registered.
- Hyundai commands need your 4-digit BlueLink PIN. Kia commands in Canada and Europe need your Kia Connect PIN.
- Kia may prompt for an MFA code — tap the red error banner to retry.
- An active BlueLink or Kia Connect subscription is required.

## Apple Watch Syncing

- Add accounts on the iPhone first — the Watch reads iCloud data, it can't sign in.
- Both devices must be signed into the same iCloud account.
- Initial sync can take a few minutes. Keep the phone nearby.
- Tap **Sync Info** on the Watch's empty state for a diagnostic dump.

## Widget Issues

- Widgets refresh on an interval you set in Settings; iOS caps how often they can update.
- Configure the widget (long-press → Edit Widget) to pick the vehicle and preset.
- Enable Live Activities in Settings if you want them during long-running commands.
- After adding or removing a vehicle, re-add the widget to pick it up.

## Supported Regions

| Brand / Region | Status |
|----------------|--------|
| Hyundai — USA | ✅ |
| Hyundai — Canada | ✅ |
| Hyundai — Europe | ✅ |
| Hyundai — India | ✅ beta (petrol/diesel cars; CCS2 cars not supported) |
| Hyundai — Australia | ✅ beta (not yet tested on a real car) |
| Hyundai — Japan | ✅ beta (not yet tested on a real car) |
| Hyundai — China | ✅ beta (petrol/diesel/electric cars on the older protocol; CCS2 cars and SMS/WeChat sign-in not supported; not yet tested on a real car) |
| Hyundai — Brazil | ✅ beta (status only, no remote commands; not yet tested on a real car) |
| Kia — USA | ✅ |
| Kia — Canada | ✅ beta (not yet tested on a real car) |
| Kia — Europe | ✅ |
| Kia — India | ✅ beta (petrol/diesel cars; CCS2 cars not supported; not yet tested on a real car) |
| Kia — Australia | ✅ beta (not yet tested on a real car) |
| Kia — New Zealand | ✅ beta (not yet tested on a real car) |
| Kia — China | ✅ beta (older-protocol cars only; CCS2 cars and SMS/WeChat sign-in not supported; not yet tested on a real car) |
| Genesis — USA | ✅ beta |
| Genesis — Canada | ✅ beta |
| Genesis — Australia | ✅ beta (not yet tested on a real car) |
| Genesis — Europe | ✅ beta (not yet tested on a real car) |
| Genesis — China | ❌ |

Unsupported regions are open for contributions on [BetterBlueKit](https://github.com/schmidtwmark/BetterBlueKit).
