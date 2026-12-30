# Tom Secrets Manager — mobile app user guide

This guide is for the person who uses the Tom Secrets Manager on an iPhone,
an iPad or an Android phone or tablet: to look up and copy logins, edit
entries and generate passwords, with the vaults the desktop app keeps on
GitHub or a tsm server. It goes task by task; the labels in quotes are the
ones the app shows. Most pictures show an Android phone with demo vaults;
an iPhone looks the same, with Face ID in place of the fingerprint. The
Face ID and reinstall pictures show an iPhone, the tablet pictures a
tablet.

## Contents

- [What the phone keeps](#what-the-phone-keeps)
- [Installing](#installing)
- [Setting the phone up](#setting-the-phone-up)
- [Unlocking and locking](#unlocking-and-locking)
- [Realms](#realms)
- [Finding and copying a login](#finding-and-copying-a-login)
- [Editing](#editing)
- [Vaults in Files](#vaults-in-files)
- [Staying current](#staying-current)
- [Autofill on Android](#autofill-on-android)
- [Passkeys on Android](#passkeys-on-android)
- [Health](#health)
- [Shares](#shares)
- [Settings](#settings)
- [Language](#language)
- [The token reminder and setting up again](#the-token-reminder-and-setting-up-again)
- [Troubleshooting](#troubleshooting)

## What the phone keeps

The vaults stay on GitHub. When you unlock, the phone fetches them into its
memory; when it locks, they are gone from it. The phone keeps only what
opens them: the key files, the repository keys and a GitHub token of its
own, in the iOS keychain or the Android keystore, and — once you unlocked
with the master password — the vault's key behind Face ID, Touch ID or your
fingerprint (the Settings switch calls it "the master password"). The
password as typed is never stored.

So the phone needs a connection to unlock (a vault you keep in Files, such
as iCloud Drive, is read from there instead). A vault your desktop keeps on
a tsm server, a realm of your team, is fetched from that server the same
way, with the realm key and the server's key the primary holds for it; it is
created or moved there on the desktop ("New vault…", "Move to another
backend…"). System vaults (the ones the
fleet reads) are shown but read-only here. iOS fills nothing into other
apps: you copy a login from this app and paste it. Every setting and what
the phone keeps where is in the
[configuration reference](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/configuration.md#the-mobile-app).

## Installing

On Android the app comes from Google Play's internal test, or is installed
from the release's APK; both carry the same signature, so either updates the
other. On an iPhone or iPad it comes from TestFlight, or is built from
Xcode.

**To install from Google Play** (while the app is in development, for the
testers the project invites): open the opt-in link on the phone in Chrome,
choose "Become a tester", then "Download it on Google Play", and install it
in the Play Store app, signed in with the invited Google account.

**To install from TestFlight** (iPhone or iPad, iOS 15 or later; while the
app is in development, for the testers the project invites):

1. Accept the invitation e-mail, or the invitation in App Store Connect,
   and install Apple's TestFlight app.
2. In TestFlight, choose "Tom Secrets Manager" › Install. TestFlight
   updates it when a new build comes; a build starts for 90 days.

**To install on Android** (Android 7 or later; the Autofill service needs
Android 8, passkeys Android 14):

1. Download `tom_secrets_mobile-<version>-android.apk` from the release
   (the release's `SHA256SUMS` holds its checksum).
2. Open the file on the phone. Android asks whether the app that opened it
   (the browser or Files) may install apps: allow it for that app.
3. Choose "Install". Play Protect may ask once about an unknown developer:
   choose to install anyway.

**To build it from Xcode onto an iPhone or iPad** (iOS 15 or later; a Mac
with Xcode and Flutter):

1. In a clone of the `tom_app_secrets_manager` repository, run
   `flutter pub get` in `tom_secrets_mobile`, then open
   `tom_secrets_mobile/ios/Runner.xcworkspace` in Xcode.
2. Under the Runner target › Signing & Capabilities, choose your Apple ID's
   "Personal Team". If Xcode says the bundle identifier is not available,
   change it to one of your own.
3. Connect the device, choose it as the destination and choose Run (or run
   `flutter run --profile` in `tom_secrets_mobile`; the Release
   configuration signs for the App Store with the project's team and
   profile).
4. On the device, the first time: switch on Settings › Privacy & Security ›
   Developer Mode (iOS 16 and later; the device restarts), then trust your
   developer app under Settings › General › VPN & Device Management.

A build from Xcode under the free personal team starts for 7 days (a
TestFlight build never shows this). Two days before,
the app shows "This build stops starting on *date*: install it again from
Xcode": connect the device and choose Run again. The vaults and the keys
stay as they were.

![The reinstall banner](images/vaults-reinstall-light.png)

## Setting the phone up

The first screen is "Set up Tom Secrets Manager". At its top,
**Language** chooses the app's language, the phone's preselected when it
is English, German, French or Spanish (see [Language](#language)). The
usual way is
**"Pair with a desktop"**: the desktop app sends the phone the vaults' keys
and a GitHub token made for the phone (never the desktop's own token). The
flows document draws
[a phone scanning the QR code](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/flows.md#a-phone-scanning-the-qr-code)
and the other routes.

![Pair with a desktop](images/setup-pair-light.png)

**To try the demo vault** without a desktop or an account: tap **"Try the
demo vault"** at the bottom of the first screen. The phone gets a demo vault of
its own in the public repository `al-the-bear/tom_tsm_demo_vault` (folder
`demos`), with demo entries (logins, a one-time code, an SSH key, notes,
attachments), and unlocks it with its master password, `tom-secrets-demo`,
filled in by the button. While it is open, a red banner says **"Demo vault:
anything you store here is public."** Anyone can read and change it: never
store a real secret there. **"Reset the demo vault"** in the banner puts the
demo entries back. To use your own vault instead: Settings › **"Set this
device up again"**.

**To pair by scanning the desktop's QR code:**

1. On the desktop app, open **Pairing** and choose **"Pair a device"**. It
   shows a code, the addresses it listens on and a QR code.
2. On the phone, type "This device's name" (e.g. `iphone`).
3. Choose **"Scan the desktop's code"** and point the camera at the QR
   code. The first time, the system asks whether the app may use the
   camera: allow it. The phone fills the address (the one in its network)
   and the code: "Read from the desktop's code: tap Pair."
4. Choose **"Pair"**. iOS asks once whether the app may find devices on
   the local network: allow it.
5. On the desktop, tick the vaults the phone gets — the primary must be
   among them. Under "A GitHub token for this device (optional)", paste
   into "Token for *owner/repo*" a separate fine-grained token with read
   and write access to that repository, so you can revoke the phone alone.
   The phone needs a token for the primary's repository. "Pair *name*"
   sends them.

**To pair by the code on the same network:** steps 1 and 2 as above, type
the "Code" the desktop shows, leave "Address (not needed on the same
network)" and "Relay (optional)" empty and choose "Pair": the phone finds
the desktop by the code. Then step 5.

**To pair over the VPN:** as by the code, and type the address too: one of
the desktop's, with its port (e.g. `10.8.0.2:47900`).

**To pair through a relay**, when the phone is neither on the desktop's
network nor on the VPN:

1. On the desktop, choose the relay under "Also through a relay" before
   "Pair a device". Its QR code then names the relay.
2. On the phone, scan the QR code (it fills the "Relay (optional)" field),
   or type the relay and the code.
3. Choose "Pair", then finish on the desktop (step 5 above).

![Pairing through a relay](images/setup-relay-light.png)

The relays:

- **A relay server** (`tsm:https://…`): no token is needed for the pairing
  itself; the desktop includes the GitHub token the phone uses for the
  vaults.
- **A magic-wormhole server** (`wormhole:ws://…`, for example the public
  `wormhole:ws://relay.magic-wormhole.io:4000/v1`) works the same way; the
  public one is run by volunteers and is not always up, so when it does not
  answer, pair through a relay server instead.
- **One of your vault repositories on GitHub** (`github:<owner>/<repo>`):
  paste **"This device's GitHub token for that repository"** — the phone
  needs one anyway. The phone keeps that token for the repository, so the
  desktop need not paste one there; the pairing takes some seconds longer
  than over the network.

With an address too, the address is tried first.

**To set up by hand** (a primary without a key file or outer encryption,
or a new one made on the phone, without a desktop):

1. Choose **"By hand"**.
2. Type "This device's name", the "Primary vault"
   (`github:owner/repository/primary.kdbx`) and a "GitHub token": a
   fine-grained token for that repository with read and write access to
   its contents.
3. Choose **"Set up"**. The phone looks at that place on GitHub first:
   - **A vault is there:** the phone is set up, and the unlock screen asks
     for its master password, once.
   - **Nothing is there yet:** the screen says "There is no vault at … yet"
     and offers a new one. Type its "Master password" (at least 10
     characters) and "The master password again", then choose **"Create a
     new vault here"**. The phone writes the new vault to the repository
     and unlocks it at once. The master password opens it on every device
     and nobody can recover it: keep it safe.
   - **The place cannot be used:** the screen says why, and nothing is set
     up. GitHub knows no such repository the token can see (check the name,
     and that the token is granted it); GitHub refused the token (mistyped,
     expired or revoked); the repository has no commit yet (create it with
     a README on GitHub first); the file there is not a vault (name another
     file); or GitHub could not be reached (check the network).

![Setting up by hand](images/setup-hand-light.png)

A primary with a key file or an outer encryption needs the pairing. A new
vault made on the phone has neither: a desktop paired with the phone later
can add them.

## Unlocking and locking

**To unlock the first time:** type the master password and choose "Unlock".
The screen also offers "Remember the master password with Face ID or Touch
ID" (Android: "with your fingerprint"), with the warning that you may forget
the password and that it is kept "On this device only".

![The first unlock](images/unlock-password-light.png)

After it, the phone keeps the vault's key behind Face ID, Touch ID or your
fingerprint.

**To unlock later:** open the app; the system's Face ID, Touch ID or
fingerprint prompt appears at once on the unlock screen. Confirm it. If you
dismissed it, choose "Unlock with Face ID or Touch ID" (Android: "Unlock
with your fingerprint"), or type the master password below it.

![The unlock with the fingerprint](images/unlock-fingerprint-light.png)

![The unlock with Face ID on an iPhone](images/unlock-faceid-light.png)

A changed fingerprint or face enrolment, or a master password changed on
another device, makes the phone ask for the password again.

**With a PIN:** under Settings › Unlock, "Set a PIN" (at least 6
characters, letters allowed), or tick "Use a PIN next time" when you unlock
with the master password. The Unlock screen then asks for the PIN when the
fingerprint or face is not at hand; "Use the master password" switches. The
PIN lives in the app's memory only: closing the app, 5 wrong PINs and 7
days after the last master-password unlock end it; the lock button and the
lock in the background keep it. The next unlock with the master password
then asks for "Your PIN" once more (or Settings › Unlock › "Type the PIN").

**To lock:** choose the lock button at the top. The phone also locks:

- after it was in the background longer than the lock timeout (30 seconds
  by default, Settings › "Lock in the background after");
- when the app is closed.

While the app is in the app switcher, iOS shows a cover instead of its
screen, and Android shows none of it (and no screenshot of it can be
taken).

**Without a connection** the unlock says "No connection: the vaults are only
on GitHub. The unlock is tried again by itself when the network is back." —
leave the screen open; it opens once the phone is online (for ten minutes).

![The unlock without a connection](images/unlock-offline-light.png)

If the unlock says a vault "needs N MiB of memory to open (its Argon2
setting), more than this device can spare", its key derivation asks more
than a quarter of the phone's memory: open it in the desktop app and lower
its key derivation memory.

![A vault too heavy for the phone](images/unlock-memory-light.png)

If GitHub refused this phone's token (it expired, or you revoked it), see
[setting up again](#the-token-reminder-and-setting-up-again).

## Realms

A realm is a primary vault with its own vaults, devices and master
password, beside the one the phone was set up with (the default realm):
your own, your team's, a client's on a tsm server. Nothing of one realm
reaches another.

**Adding a realm.** The button left of the sync button in the top bar
(a person with a plus while the phone has one realm) opens "Add a realm":
pair with a desktop, join a company's server by invitation (below), or make
a realm on a server the phone is a client admin of. To pair, on the
desktop open Pairing in the realm to give and paste the link of its
QR code here (or its code and address). The desktop's name for the realm is
proposed; type the realm's master password and choose "Pair". The phone
gets that realm's vaults and keys only, and works in it afterwards.

**Joining a company's server.** The server's owner sends you an
invitation: a link (`tsm-invite:…`, also as a QR code) and, by another
channel, a code. Tap the link (the app opens "Add a realm" with it filled
in), or in "Add a realm" choose **I have an invitation** and paste the link
or **Scan its QR code**. Fill in "Reach the server at another address"
only when the owner names one (on the VPN, say). Press **Check the
server**: the app shows the server's words; compare them with the words
the owner gave you. Only after **The words are the same** does it ask for
the code, which you type (it is never taken from the link or the
clipboard). Choose where the first realm lives (as the invitation says, on
the server, or in a GitHub repository with a token for it alone; **Make a
token on GitHub…** opens GitHub's page for it), set the realm's master
password and add it: the phone is admitted, the realm is made, its primary
written under that password, and the realm unlocked; its emergency sheet
is offered. A wrong code says how many tries are left; an invitation that
expired, was used, was revoked or was burnt by five wrong codes says so:
ask the owner for a new one.

![Joining a company's server: the server's words, then the
code](images/realms-invitation-light.png)

**A further realm on a tsm server.** Where the phone is one of a client's
admins on a tsm server (paired into a realm of that client with "Also a
client admin" on the desktop), "Add a realm" also offers "On *server*
(*client*)": the client's policy is shown first ("1 of 3 realms used"),
then the realm's name, where it lives (on the server, or in a GitHub
repository with its token; **Make a token on GitHub…** as above) and its
master password; the realm is made
there with an empty primary and added to the phone, unlocked, and its
emergency sheet offered. A refusal of the server (its policy reached) is
shown with its words, and nothing is added.

**Switching.** With more than one realm, the same button shows the realm
the phone works in (its colour and first letter). It opens the realms:
each with its lock state; tap one to work in it. On a tablet the realms
also stand at the top of the rail. **"All realms"** shows every unlocked
realm's entries at once, searched together, and their health findings,
each row with its realm; tap a row to open it in its realm.

![The realms' list](images/realms-sheet-light.png)

![All realms: every unlocked realm's entries, the realm on every row](images/realms-all-light.png)

**Unlocking.** Each realm unlocks with its own master password, PIN, Face
ID, Touch ID or fingerprint. The unlock screen names the realm and lists the
others to choose instead. "Lock" locks every realm.

**Removing or leaving.** A realm's menu (the three dots in the realms list)
offers **"Remove from this device…"** and **"Leave this realm…"**, each
after the realm's master password: its keys and settings on the phone are
deleted, its vaults stay where they are. A phone holds no approver key, so
after leaving, revoke the phone on a desktop of that realm (Pairing,
Revoke).

## Finding and copying a login

On a phone, **Vaults** lists the vaults, each with what it is ("read-only on
this device: a system vault"), when it was fetched and how big the fetch
was (on mobile data every unlock fetches the vaults again), and the changes
not yet written. The bottom bar switches between Vaults, Search, Generator
and Settings.

![The vaults on a phone](images/vaults-phone-unlocked-light.png)

**To find a login:**

1. Tap a vault for its entries (or choose **Search**, which looks in every
   vault by title, user name, URL and key).
2. Tap the entry to open it.

![A vault's entries](images/entries-list-light.png)

![Search](images/search-query-light.png)

What the app keeps for itself in the vaults (the groups `.tom-secrets`,
`tsm.grants` and `tsm.sharing`, each vault's `.tom-secrets` entry) is in
no list and no search, unless [Settings](#settings) › "Show the app's own
groups" is on.

**To copy a password:** in the open entry, choose the copy button beside
the password (or the user name, or the one-time code).

![A login](images/entry-login-light.png)

The value goes on the clipboard. It does not go to your other Apple
devices, and it is cleared after the clipboard timeout (30 seconds by
default). Android 13 and later hide it from the clipboard preview.

**To paste a password into an entry:** while editing, long-press the
password field and choose "Paste"; it stays hidden. The menu of a hidden
field offers no Copy or Cut: the copy button is the only way out.

**To make a password for something outside the vaults:** choose
**Generator**, then "Generate", then "Copy".

![The generator](images/generator-made-light.png)

**On a tablet** the layout follows the width: below 600 points it is the
phone's; from 600 to 900 a navigation rail, a list searching every vault
("Search every vault") and the entry stand side by side: the open entry is
marked in the list, and "Pick an entry" shows until you choose one. Above
900 (an iPad upright, a tablet in landscape) the desktop's tree, list and
entry are shown.

![Two panes on a smaller tablet](images/vaults-smalltablet-unlocked-light.png)

![Three panes on a tablet](images/vaults-tablet-unlocked-light.png)

In the dark theme:

![The vaults on a phone, dark theme](images/vaults-phone-unlocked-dark.png)

![Three panes on a tablet, dark theme](images/vaults-tablet-unlocked-dark.png)

## Editing

Entries of your personal and shared vaults are edited as on the desktop:
the fields, the password generator, the one-time code, tags and notes.
System vaults are read-only on the phone: change them on a desktop.
Auto-type is the desktop's: the phone types into no other app, so its
entries show no Auto-type section (the setting stays in the entry for your
desktops).

**To add an entry:**

1. Open the vault's entry list.
2. Choose the **+** ("New entry") and give its title.
3. Fill in the fields and choose "Save". The dice button beside the
   password opens the password generator.

On a tablet from 600 to 900 points there is no **+**: turn the tablet to
landscape (three panes) to add an entry.

![The password generator](images/generator-dialog-light.png)

**To change an entry:** open it, change the fields and choose "Save".

Each save is written to GitHub at once. When another device changed the
vault meanwhile, both changes are merged; a change both made to the same
field shows as "*N* conflicts to settle" at the top of the Vaults list (on
a phone). Tap it, choose "Resolve…" on a conflict, keep one side's value or
write the value, and confirm.

![Conflicts to settle](images/vaults-conflicts-light.png)

![The conflicts](images/conflicts-list-light.png)

**To add a one-time code (TOTP):**

1. Switch on two-factor sign-in at the service; it shows a QR code or a
   secret.
2. In the entry's "One-time code (TOTP)" section, choose **"Scan a QR
   code"** and point the camera at it, or paste the `otpauth://` URI or the
   secret
   (the setup key: base32, or hex with `hex:` before it).
3. Choose "Save". The entry shows the current code with a copy button.

A code exported from Google Authenticator (`otpauth-migration://`) is read
when it holds one account; export the accounts one at a time. On the
desktop the same code is read from the screen, the clipboard or an image
file:
[setting up a one-time code](../../tom_secrets_app/doc/user_guide.md#setting-up-a-one-time-code).

![The one-time code](images/entry-totp-light.png)

**To attach a file:** in the entry's Attachments section, choose "Attach a
file", pick it in Files (iOS) or the system's file picker (Android), and
save.

**To hand an attachment to another app:** choose the share button beside
it; the system's share sheet opens, to open or save it there. The shared
copy is removed when you close the share sheet (iOS) or at the next share
(Android).

**To look at an attachment:** choose "Show" beside it (the first 2 MiB are
shown).

![Attachments](images/entry-attachments-light.png)

**Environment profiles.** An entry of the type "Environment profile" holds
what `tsm env` runs a command with on a desktop or server: its variables
(name, a reference picked from the open vaults, and the delivery:
environment, file, pipe or "As the device decides"), its dimensions
(allowed values, default, required), the profiles it includes and a
description. The phone shows and edits these fields like the desktop; a
row that does not read is marked at its field. **Check** resolves the
saved profile under the dimension values you choose and shows each
variable's delivery and reference, never a value. On a phone the **+**
makes a login; in the three-pane layout its menu also offers "New
environment profile".

**A change not written yet.** Without a connection a save is kept in the
app's memory: the editor says "Saved on this device; GitHub cannot be
reached. It is written there when GitHub answers.", a bar at the top names
the vault and since when, and the vault shows "1 change not written to
GitHub". The next time the app reaches GitHub it writes it, merged with
what other devices changed meanwhile, and a message says when it was
written. Until then the change exists only in the running
app: the lock button asks ("Not written to GitHub"): "Write now" tries
again, "Discard" drops it (the phone keeps no copy). The lock in the
background asks nothing: a change not written when the app locks there (or
is closed) is lost.

![A change not written yet](images/vaults-unwritten-light.png)

![Locking with a change not written](images/lock-unwritten-light.png)

## Vaults in Files

A KDBX file of your own — in iCloud Drive, On My iPhone, or Google Drive and
the like on Android (the Storage Access Framework) — can be a vault on the
phone.

**To add a vault from a file:**

1. Open **Settings** and choose **"Add a vault from a file"**.
2. Pick the file in Files (iOS) or the system's file picker (Android).
3. Give the vault a name and type its password; choose "Add".

![Adding a vault from a file](images/settings-add-file-vault-light.png)

The phone reads the file into its memory when you unlock and writes it back
when you save; when it changed meanwhile (edited on the Mac, say), both
changes are merged. No copy is kept on the phone.

The vault is listed in your primary vault with its password, as every vault
is, under a name of this phone (`file:/tsm-document/<phone>/<file name>`):
your desktops and other phones list it, but cannot reach the file. Settings
lists every vault with where it is.

## Staying current

While the app is open and unlocked it looks on GitHub for changes:

- every 30 seconds by default, Settings › "While this app is open, check
  for changes every": an entry saved on another device shows here within
  that time;
- when you come back to it;
- **to refresh by hand:** pull a list down, or choose the sync button at
  the top (its tooltip says when the vaults were fetched last).

An entry you save or add shows at once; writing it to GitHub takes a few
seconds, and meanwhile the top bar shows "Saving…".

In the background, until the app locks, it goes on looking every few minutes
(15 by default, Settings › "In the background, look for changes every"),
read-only: a change made on another device comes into the vaults the app
holds, so they are current when you come back. It writes nothing then: an
edit that could not reach GitHub is written when you return. Android lets
the app go on while it keeps it running; iOS pauses it within seconds, so on
an iPhone the look happens when you return. Nothing happens while the app is
closed or locked. The flows document draws
[the phone's refresh](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/flows.md#the-phones-refresh).

**New keys of your own vaults.** When the desktop app runs a guided rotation
of a vault's keys, the phone takes the new key the next time it unlocks or
refreshes, and the desktop's Keys screen stops listing it as missing.

**To take up a rotated key:** while the desktop says the rotation is
prepared, open and unlock the app once. After the desktop switched, the
phone opens the vaults with the new key by itself. A phone that never took
it opens no vault re-keyed under it: set it up again by pairing.

**Per-device keys.** Pairing gives the phone a device key of its own, kept
in the keychain. The phone opens and writes the vaults the desktop gave
per-device keys with it; nothing is asked. A phone that made its primary
itself has a device key of its own too, named in the primary, so a desktop
paired later gives it per-device keys. A phone set up by hand with an
existing vault has no device key: pair it to open such vaults.

**New keys of a shared vault.** Shared vaults (vaults you share with other
people) open on the phone like your own. When a member is removed from one
and the vault gets a new key, the phone takes up the new key at its next
unlock by itself, with your member key, and writes it into your primary
vault; nothing is asked. Creating a shared vault, opening someone
else's and adding or removing members happen in the desktop app.

## Autofill on Android

Android shows the app by its short name, "Tom Secrets".

**To turn it on:**

1. Open **Settings** › "Autofill service" and choose "Turn on".
2. The system's choice of the autofill service opens: pick "Tom Secrets".

![The Autofill service setting](images/settings-autofill-light.png)

**To fill a login in an app or a browser:**

1. Tap the login field. Android offers "Unlock Tom Secrets Manager" below
   the field (on Android 11 and later also in the keyboard's suggestions).
2. Choose it:
   - with the app open and unlocked, your fingerprint (or the screen lock)
     confirms;
   - otherwise the app's unlock opens, fetches your vaults from GitHub, and
     nothing is kept once it closes. Without a connection it says so and
     fills nothing.
3. Choose the login of that app or site; Android fills it.

![The Autofill service's own unlock](images/autofill-unlock-light.png)

With the app open and more than one realm unlocked, the logins of every
unlocked realm are offered, each with its realm after its name
(`Mail (alice) · work`); a realm you lock drops out. The app's own unlock
(the app closed) opens the phone's own realm.

Only logins of your personal and shared vaults are offered, never a system
vault's. In a browser, a site's login is offered only in a browser Google
lists for password managers (Chrome, Firefox, Edge, ...), and only for the
site of the field you are in. In an app, a login is offered only when the
site the login belongs to names that app (its Digital Asset Links); an app
it does not name gets nothing, whatever site it claims to show.

When nothing matches, or the app is not set up yet, the service says so
instead of a list.

![No login for the site](images/autofill-nologin-light.png)

![The app is not set up yet](images/autofill-notsetup-light.png)

**To save a new login:** when you sign in with a login the vaults do not
hold, Android asks whether to save it in Tom Secrets. The app opens with
the banner "A login to save": choose "Review"; on "Proposals" choose "Save
as a new login" (pick the vault), "Update the password" of a login it
matches, or "Drop".

![A login to save](images/vaults-proposal-light.png)

![Reviewing it](images/proposals-review-light.png)

## Passkeys on Android

On Android 14 and later Tom Secrets keeps and uses passkeys.

**To turn it on:** in the phone's Settings › Passwords, passkeys & accounts,
add "Tom Secrets" as a service for passkeys.

**To sign in with a passkey:** a site or app that asks for one lists yours
from Tom Secrets. Pick one, and your fingerprint (or the screen lock)
confirms. When the app is not open and unlocked, its unlock opens first. A
passkey made on another device since this phone was last unlocked shows as
"Unlock Tom Secrets" first.

**To create a passkey:** when a site creates one, choose "Tom Secrets". The
passkey goes into the login of that site in your vaults, or into a new
login in the vault that holds a login of the site. When no vault does and
more than one personal or shared vault may take it, Tom Secrets asks "Save
the passkey for *site*" with the vaults: choose one and Save ("Not now"
creates no passkey). With one such vault it goes there unasked. It is saved
to GitHub at once, so every device has it. Settings › "New passkeys"
says this rule.

With more than one realm unlocked, the passkeys of every unlocked realm
are listed, each with its realm after its name; a new passkey is kept in
the phone's own realm.

Only passkeys of your personal and shared vaults are used, never a system
vault's. An app may use a site's passkeys only when the site names that
app; otherwise the app says which site does not name it.

![A passkey refused for an app the site does not name](images/passkey-refused-light.png)

The flows document draws
[passkeys on Android](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/flows.md#on-android).

## Health

**To see what needs attention:** open Settings › **"Health"**. It lists, as
on the desktop (its user guide has the details), weak, reused, old (one
year by default, "Old after" above the list), expiring and breached
passwords, and short SSH keys. A line opens its entry.

![Health](images/health-report-light.png)

The **breach check** is on unless you turn it off: it asks Have I Been Pwned
with only the first five characters of each password's SHA-1 hash, so the
password never leaves the phone. It checks new and changed passwords at
once and all of them once a week, while the app is open and unlocked (a
phone runs no check in the background). Each run shows its result at the
bottom of the screen with **"Turn off breach check"**. "Exclude" next to a
breached login keeps it out of the check.

At the top of Health, the **"Breach check"** card switches the check on or
off, runs it at once with "Check now", and says when all passwords were
last checked ("All passwords checked on *date*.") or why the last check
failed. With several vaults, "All vaults" picks one.

## Shares

Someone can share entries with you as an encrypted package (shares are sent
from the desktop app; its user guide has the details).

**To import a share you were given:**

1. Open Settings › **"Shares"** › **"Import a share…"**.
2. Paste the text and choose "Open", choose "Open file…", or **"Scan QR
   code"** with the camera; a share under a passphrase asks for it. The
   dialog says who sent it.
3. Choose **"Import into…"** and the vault and group.

![Importing a share](images/shares-import-light.png)

Shares put into your inbox in a shared vault, or into your mailbox on the
relay server a shared vault names as its mailbox, are found when the phone
unlocks or refreshes: a banner names them ("1 entry from Bob") with
**"Open"**, and the Shares page lists them.

![A share in the inbox](images/vaults-inbox-light.png)

**To take a share from the inbox:**

1. Choose "Open" on the banner, or Settings › "Shares".
2. Choose **"Open…"** on the package, then **"Import into…"** and the vault
   and group. The package is deleted from the inbox or the relay.

**"Decline"** deletes a package unimported. Packages older than 30 days are
deleted on their own.

![The Shares page](images/shares-page-light.png)

## Settings

![Settings](images/settings-top-light.png)

**To find a setting:** type into "Search settings" at the top: only the
matching settings stay, and the matches are listed above them. "Search"
on the keyboard goes to the first match; the cross clears the search. When
nothing matches, "Search the user guide" searches this guide.

- **"Language"** (This app): the app's language, see
  [Language](#language).
- **"Set up Tom Secrets Manager"** (This app): the setup assistant of the
  desktop app, read-only: a few questions lead to the setup that fits
  (your own devices, a server for others, servers, a cluster, serverless
  functions), with its trade-offs and alternatives, its steps with the
  device that runs each, a check and what to do when it fails, and its
  configuration files filled with your values. On the phone the commands
  and files are copied, not saved, and a step names the app's screen
  instead of opening it. The setups are kept on the phone (never a
  secret). The desktop app's user guide, "The setup assistant", has the
  whole walk-through.
- **"Unlock with Face ID or Touch ID"** (Android: "Unlock with your
  fingerprint"): on by default; disabled with "… is not set up on this
  device." when none is enrolled. It keeps the master password's key
  behind the check, so it unlocks after the app was closed too; you then
  seldom type the master password and may forget it, so the switch warns
  you to type it now and then. Turned off,
  the key kept behind it is forgotten and every unlock asks for the master
  password (or the PIN, after a lock).
- **"While this app is open, check for changes every"**: 15 or 30 seconds
  (the default), 1, 2 or 5 minutes, or off.
- **"In the background, look for changes every"**: 5, 15, 30 or 60
  minutes.
- **"Lock in the background after"**: at once, 30 s, 1 min or 5 min.
- **"Clear the clipboard after"**: 15 s, 30 s, 1 min or 2 min.
- **"Health"**: the [Health](#health) screen.
- **"Check passwords against known breaches"**: the breach check, on by
  default.
- **"Shares"**: importing a share, and your inbox ([Shares](#shares)).
- **"Autofill service"** (Android): "Turn on" while Tom Secrets is not the
  autofill service; a check mark once it is.
- **"Vaults"**: every vault with where it is (`github:…` or a file; "not
  reachable on this device" for another phone's file), and "Add a vault from
  a file".
- **"Show the app's own groups"**: off by default. On, the vaults' lists
  and the search also show what the app keeps for itself (`.tom-secrets`,
  `tsm.grants`, `tsm.sharing`), each with a lock and read-only. A lock
  turns it off again.
- **"This device"**: its name and the primary vault.
- **"Device key"**: the phone's key for its slot in the vaults with
  per-device keys, by its id; "Copy" puts it on the clipboard. When a
  desktop's Pairing screen lists the phone with "no device key yet", paste
  it there ("Set its device key…").
- **"Kept on this device"**: what stays on the phone (the keys and the
  GitHub token, in the keychain).
- **"Set this device up again"**: locks and goes back to the setup screen.
- **"Unlock"**: the PIN ("Set a PIN", "Change the PIN", "Type the PIN"
  after the app was closed, "Remove the PIN", the attempts left) and what
  it survives.

![Settings, further down](images/settings-bottom-light.png)

Where each setting is kept and its default are in the
[configuration reference](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/configuration.md#the-mobile-app).

## Language

The app is written in English, German, French and Spanish. It starts in
the phone's language when that is one of the four, else in English. To
choose another, use **Language** at the top of the setup screen or in
Settings (This app). The choice applies at once, without a restart, and is
kept on the phone (`mobile.language`).

What the system shows follows the phone's language, since it cannot read
the app's choice: the Autofill suggestion "Unlock Tom Secrets Manager",
the fingerprint and Face ID prompts, the permission questions (camera,
local network) and the passkey prompts. The German, French and Spanish
texts are machine-made translations and may still read awkwardly in
places.

## The token reminder and setting up again

The phone's GitHub token comes from the pairing and expires on the date the
desktop gave it. Two weeks before, the Vaults list shows "A key is due"
with the token: "Snooze" puts it off; "Settings" opens Settings.

![The token reminder](images/vaults-token-reminder-light.png)

**To give the phone a new token** (before it expires, or after GitHub
refused it):

1. On the desktop, make a new fine-grained token for this phone.
2. On the phone, choose Settings › **"Set this device up again"** and
   confirm "Set up again" (or, on the unlock screen, **"Set this device up
   again"** below the unlock form). The vaults stay on GitHub.
3. Pair again with the desktop, which gives the phone the new token.

When GitHub refused the token, the unlock says so and a vault shows
"GitHub refused this device's token: Settings › Set this device up again".

![GitHub refused the token](images/unlock-token-refused-light.png)

Setting up again is also the way after the keys were rotated on the desktop
while this phone did not take them.

## Troubleshooting

- **"An older file was put back"**: the vault's file is older than the
  version this phone has seen (a phone set up by pairing starts with the
  desktop's), so someone who can write its repository put an earlier file
  back. The phone serves what it holds and writes nothing to the vault
  until you choose ("Choose…" on the vault): keep this phone's copy
  (written back over it, when the phone holds a newer one) or take the
  older file. If you did not restore it, check who can write the
  repository and renew its tokens.
- **"The server showed devices different versions: nothing is written"**:
  a vault on a tsm server whose head log does not agree with what the phone
  verified before (the phone checks the server's log; it has no approval
  link to compare with your desktops). Nothing is written to that vault and
  its last verified copy is shown. In the three-pane layout the vault's
  menu offers "The versions the server showed…" to keep one; otherwise
  settle it on a desktop.
- **"No connection: the vaults are only on GitHub"**: connect to the
  internet; the phone has no copy to open, and the unlock is tried again by
  itself.
- **"GitHub refused this device's token"**: set the phone up again
  ([above](#the-token-reminder-and-setting-up-again)).
- **"Wrong code: the desktop closed its pairing window"**: open a new pairing
  window on the desktop and type its new code.
- **"The desktop declined"**: nothing was received; pair again and choose the
  vaults on the desktop.
- **"The camera is not allowed"**: allow it in the system's settings for
  the app, or type the code instead.
- **The master password is asked although Face ID is on**: the enrolment
  changed or the password was changed elsewhere; type it once and Face ID is
  used again.
- **The app does not start on an iPhone**: the 7-day build expired; install
  it again from Xcode ([Installing](#installing)).
