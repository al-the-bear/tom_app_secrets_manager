# Tom Secrets Manager — Privacy Policy

Tom Secrets Manager is a password manager and a store for system secrets
(API keys, tokens, SSH keys). It is published by Peter Kyaw. This policy
covers the apps for Android, iOS/iPadOS, macOS, Windows and Linux, the
background service and the command line tool `tsm`.

## What we collect

**Nothing.** The publisher runs no server for the product and receives no
data from it: no account, no analytics, no crash reports, no advertising,
no tracking.

## Where your data is kept

- Your vaults are KDBX files, encrypted with your master password (and a key
  file, if you use one) before they leave the app.
- They are kept on your device and, if you choose, in a private GitHub
  repository of your own. GitHub only ever receives the encrypted files; the
  key to open them never leaves your devices.
- The app keeps its settings on your device, and an encrypted offline copy
  of your vaults only if you turn that setting on (off by default).

## Which services the app contacts

Only the following, and only for the features you use:

| Service | When | What is sent |
| --- | --- | --- |
| GitHub (`github.com`, `api.github.com`) | when you sign in to GitHub and sync a vault kept there | your GitHub sign-in and the encrypted vault files, to your own repository |
| Have I Been Pwned (`api.pwnedpasswords.com`) | when you run the password health report | the first 5 characters of a password's SHA-1 hash (k-anonymity); never the password or the full hash |
| A relay server | only if you set one up to reach your other devices | encrypted messages between your own devices; the relay cannot read them |
| GitHub, the public demo repository `al-the-bear/tom_tsm_demo_vault` | only when you choose "Try the demo vault" | the demo vault the app writes for you there and your changes to it, under a published password: **anything stored in the demo vault is public**; the device name you give is recorded in it |
| Amazon Web Services STS (`sts.amazonaws.com`) | only if you use the AWS credential helper | the AWS credentials you stored for that purpose, to obtain temporary credentials |

All connections use TLS.

## Sharing

The app shares nothing with the publisher or with third parties. When you
share a vault or an entry with another person, it goes to the people and
devices you choose, encrypted for them.

## Your control

Everything the app stores is under your control: delete an entry, a vault,
or the app's data on the device, and the GitHub repository is yours to
delete. Since the publisher holds no data about you, there is nothing to
request or delete on our side.

## Children

The app is not directed at children under 13.

## Changes

Changes to this policy are published at this address, with the date below.

## Contact

Questions about this policy: <tsm@kyaw.de>

Last updated: 2026-12-09.
