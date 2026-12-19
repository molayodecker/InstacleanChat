# Instaclean Chat

A native SwiftUI inbox for Instaclean staff. It uses the same WhatsApp threads, messages, and Twilio send flow as Instaclean Direct through Mithril.

## Run on a Mac

Requires macOS 14 or newer and Xcode 15 or newer. Start the local Mithril server only when you want the fallback host. Then:

```bash
./run-local.sh
```

The app uses `https://api.tryinstaclean.com`. When that host does not answer, it uses `http://127.0.0.1:4000`. Set `MITHRIL_BASE_URL` before the script to pin one host. Sign in with a staff account for the server shown on the sign-in screen.

`open` does not pass shell variables into an app, so launching with Twilio credentials goes through `run-local.sh`. A release bundle uses the same host choice:

```bash
./build-app.sh
open "dist/Instaclean Chat.app"
```

The build script creates a locally ad hoc signed app. Developer ID signing and notarization for team distribution are separate release steps.

## Live inbox

The app connects with the staff account's bearer token. It keeps session tokens and unsent drafts in memory until sign-out or app exit. It refreshes the inbox every ten seconds while the inbox is open. Press Command-R to refresh or Command-Return to send the current reply. Mithril chooses the sender line and handles the WhatsApp session window and follow-up template. A template send depends on production template availability.

This version supports text replies to existing conversations. It inherits Mithril's current limits of 200 threads and up to 500 messages per thread. A successful send means Twilio accepted the reply. Recipient delivery receipts are outside this version.

## Verify on macOS

1. Run `./run-local.sh` and confirm the sign-in screen shows `https://api.tryinstaclean.com`, or `http://127.0.0.1:4000` when production does not answer.
2. Sign in with an authorized staff account and compare the inbox with Instaclean Direct.
3. Use an internal test WhatsApp contact to confirm incoming updates and send a reply. Verify it appears in Direct and on the test phone.
4. Sign out and confirm that the app returns to the staff sign-in screen.
