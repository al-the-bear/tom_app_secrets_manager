# Tom Secrets Manager — desktop app user guide

This guide is for the person who uses the Tom Secrets Manager desktop app on
macOS, Windows or Linux: to keep passwords, tokens and notes, and to hand
secrets to the programs on their machines without writing them into files.
It goes task by task; the labels in quotes are the ones the app shows.

## Contents

- [The idea in one page](#the-idea-in-one-page)
- [Installing and first start](#installing-and-first-start)
- [Which service the app uses](#which-service-the-app-uses)
- [The First run wizard](#the-first-run-wizard)
- [The setup assistant](#the-setup-assistant)
- [Unlocking and locking](#unlocking-and-locking)
- [The main window](#the-main-window)
- [Realms](#realms)
- [The vault browser](#the-vault-browser)
- [System secrets](#system-secrets)
- [Approvals](#approvals)
- [Importing](#importing)
- [Exporting](#exporting)
- [Keys](#keys)
- [Pairing another device](#pairing-another-device)
- [Servers you own](#servers-you-own)
- [Sharing](#sharing)
- [Conflicts](#conflicts)
- [Proposals](#proposals)
- [Health](#health)
- [Quick access and auto-type](#quick-access-and-auto-type)
- [Settings](#settings)
- [Language](#language)
- [Status](#status)
- [Changing the look (advanced)](#changing-the-look-advanced)
- [Troubleshooting](#troubleshooting)

## The idea in one page

- **Vaults** are KeePass (KDBX) files. They live on this computer or in a
  private GitHub repository, and any KeePass app can open them with their
  keys. A vault may carry an **outer encryption** (`.kdbx.tsmx`), so the
  repository holds nothing GitHub or anyone else can read.
- The **primary vault** holds your own secrets and the keys of every other
  vault: unlocking it with your **master password** opens them all.
- The **secrets service** holds the unlocked vaults; the app unlocks and
  locks it and edits the vaults through it. By default the app runs a
  service of its own, which ends with the app and which only the app
  reaches. A service running on its own (Settings › This machine › "Run
  the service on its own") also answers the programs on your machine
  (through the command line `tsm`, the client libraries, ssh and git) and
  keeps running when the app quits. See [Which service the app
  uses](#which-service-the-app-uses).
- A program that asks for a secret for the first time waits for your
  **approval**: you allow it once, always, for a folder, or never.
- **Overlays** give one secret different values per host, platform or
  environment (for example a different database password in `prod`).

## Installing and first start

Download the archive for your platform from the release and unpack it (the
repository README's [Installing](../../README.md#installing) lists the
archives). Check it against the release's `SHA256SUMS` first.

**To install on macOS** (Apple silicon, macOS 12 or later), either:

- with Homebrew:

  ```sh
  brew tap al-the-bear/tom
  brew trust al-the-bear/tom
  brew install --cask al-the-bear/tom/tom-secrets-manager
  ```

  (`brew trust` once: Homebrew loads a tap's casks only once you trust
  it; `brew upgrade --cask tom-secrets-manager` takes a new version); or
- from the release's `tom_secrets_manager-<version>-macos-arm64.dmg`:
  open it and drag `Tom Secrets Manager.app` onto `Applications`.

The app is signed with the project's Developer ID and notarised by Apple,
so it opens like any downloaded app. The release is a pre-release (version
`0.x`): the product is in development.

**A Mac without the app** (a server or a build machine) takes the tools
alone: `brew install --cask al-the-bear/tom/tom-secrets-tsm` (the tap
trusted as above; the installer asks for an administrator's password), or
the
release's `tom_secrets_tsm-<version>-macos-arm64.pkg`. It installs `tsm`,
the service and the browser host into `/usr/local/tom-secrets-manager/bin`,
on the `PATH` of new login shells, and runs nothing; `tsm install` then
runs the service on its own. `brew uninstall --cask tom-secrets-tsm`
removes it.

**To install on Windows from the Microsoft Store** (while the app is in
development, for the testers the project invites): open the Store link of
the invitation, choose Get, and start "Tom Secrets Manager" from the Start
menu. The Store keeps it up to date; it carries the passkey plugin like the
MSIX package below, without a certificate to trust.

**To install on Windows from the archive:**

1. Unzip it into a folder of your choice.
2. Start `tom_secrets_app.exe`. If SmartScreen says "Windows protected your
   PC", choose More info › Run anyway.

**To install on Windows from the MSIX package** (needed for
[Windows passkeys](#settings)):

1. Once per machine, an administrator trusts the project's signing
   certificate. The release holds it beside the package, as
   `tom_secrets_manager-<version>-signing.cer` (the public certificate
   alone, listed in `SHA256SUMS` like the package). Either:
   - double-click the `.cer` file › Install Certificate…, choose "Local
     Machine", then "Place all certificates in the following store" and
     the store "Trusted People"; or
   - in an administrator PowerShell, in the folder of the download:

     ```powershell
     Import-Certificate -FilePath (Get-Item *-signing.cer) `
       -CertStoreLocation Cert:\LocalMachine\TrustedPeople
     ```

   Without the `.cer` file, the package's own signature carries the same
   certificate: right-click the `.msix` file › Properties › Digital
   Signatures, select the signature › Details › View Certificate › Install
   Certificate…, with the same choices.
2. Double-click `tom_secrets_manager-<version>-windows-x64.msix`. Windows'
   App Installer names the app and its publisher; choose Install.
3. Start "Tom Secrets Manager" from the Start menu.

Without the certificate step, App Installer refuses the package as
untrusted.

**To install on Ubuntu or Debian** (amd64 or arm64), from the project's
APT repository:

1. Add its key and the repository:

   ```sh
   sudo curl -fsSL \
     https://al-the-bear.github.io/tom_apt_repository/tom-secrets-manager.gpg \
     -o /usr/share/keyrings/tom-secrets-manager.gpg
   echo "deb [signed-by=/usr/share/keyrings/tom-secrets-manager.gpg]" \
     "https://al-the-bear.github.io/tom_apt_repository stable main" \
     | sudo tee /etc/apt/sources.list.d/tom-secrets-manager.list
   ```

   `testing` in place of `stable` takes the test releases.
2. `sudo apt update && sudo apt install tom-secrets-manager`.
3. Start "Tom Secrets Manager" from the applications menu, or
   `tom-secrets-manager` in a shell. `tsm` is on the `PATH` (the package
   `tom-secrets-service`, which the app's package installs with it).

Updates come with `sudo apt upgrade`. On a server without a desktop,
`sudo apt install tom-secrets-service` installs `tsm` and the service
alone; `systemctl --user enable --now tom-secrets-manager.service` starts
the service at login (the `tsm` user guide says more).

**To install on Linux from the archive:**

1. Unpack the archive into a folder of your choice.
2. Start `tom_secrets_app`. The tray icon needs a desktop with an
   AppIndicator (StatusNotifierItem) host; without one, closing the window
   minimises it.

The app runs once per user: starting it a second time brings the open window
to the front. It registers itself to start at login (in the tray, without a
window) on its first start; switch that off under
[Settings](#settings) if you prefer.

Closing the window keeps the app in the tray (the menu bar on macOS). The
tray menu has "Open", "Quick access" (while unlocked), "Lock" or "Unlock…",
"Lock completely (the master password next)" while a PIN or the OS unlock
would undo the lock,
the number of approvals waiting, and "Quit the app": with the app's own
service "Quit the app (its service ends with it)", with a service running
on its own "Quit the app (the service keeps running)" and "Stop the
service".

The command line `tsm` comes inside the app (on macOS in
`Tom Secrets Manager.app/Contents/Resources/tsm/bin`, elsewhere in the app
folder's `tsm/bin`). Link it onto your `PATH` to use it from a shell.

### How a release is signed

- **macOS**: the app, `tsm`, the service and the browser host are signed
  with the project's Developer ID Application identity (Apple team
  76GL2352WM) under the hardened runtime, notarised by Apple and stapled;
  the DMG too. The tools' `.pkg` is signed with the team's Developer ID
  Installer identity and notarised. `spctl --assess` accepts all three.
  The signature stays the same from one version to the next, so the
  keychain items the app, `tsm` and the service keep trust the update
  without asking again.
- **Windows**: the MSIX package is signed with the project's own
  certificate (`CN=Tom Secrets Manager`), which each machine trusts once
  (above), and timestamped, so its signature stays valid after the
  certificate expires. The Microsoft Store signs its package itself. The
  plain archive is not signed (hence SmartScreen's question).
- **Linux**: the APT repository signs its index with the project's key
  (`tom-secrets-manager.gpg`, above); `apt` checks every package against
  it. The archives are checked against `SHA256SUMS`.
- **Android**: the APK and the Play bundle are signed with the project's
  release key; **iOS** builds come through TestFlight, signed by Apple's
  distribution.

The build tool's maintainer's guide (`tom_secrets_build/doc/user_guide.md`,
Signing) says how a maintainer signs a release, and
`buildkit :pipeline ci -- :signing` checks a build machine's identities.

## Which service the app uses

![The start-up question: which secrets service](images/servicechoice-ask-light.png)

At its start the app asks **"Which secrets service?"**:

- **"Run the service in this app"** (the default): the app starts the
  service as part of itself. It opens no port and no socket; only the app
  talks to it, over a channel only the app that started it holds, and it
  ends when the app quits. Programs on this machine (`tsm get`, `tsm run`,
  ssh, git, the browser) cannot reach it, and `tsm` says that the service
  runs inside the manager app.
- **"This machine's running service"**: a service running on this machine
  on its own that you used before, with its identity words and the date
  it was last used.
- **"Connect to another running service…"**: a service running on this
  machine on its own (`tsm install`, `tsm start`) that you have not used
  from this app yet. The first time, the app shows its identity as eight
  words for you to compare with what `tsm status` prints, and sends it
  nothing before you say they are the same (see ["Is this your secrets
  service?"](#is-this-your-secrets-service)). If none runs, the app offers
  to start one.
- **The services on other machines** you paired with, as *name (address)*
  with their words, last used first; see [A service on another
  machine](#a-service-on-another-machine).

**To choose the service:**

1. Pick one of the services.
2. Leave **"Remember my choice"** ticked (the default) to skip the question
   from then on, or clear it to be asked at every start.
3. Choose **"Continue"**.

To be asked again although a choice is remembered:

- hold **Shift** (on Windows **Alt**) while the app starts;
- start the app with `--choose-service`, for example from a terminal or a
  shortcut; or
- use Settings › This machine › "The service this app uses": "Change…"
  asks now, "Ask at every start" forgets the remembered choice. Opened
  from there, the question also offers "Keep the service in use"; or
- choose **"Use another service…"** on any screen before the vaults are
  open (below), without restarting the app.

A remembered service that does not come up (it cannot be started, or its
identity changed) brings the question back, with the reason in red above
the services: "The service chosen before did not answer: …".

The app's own service and a service running on its own may run at the
same time. They are the same device: the same vaults, settings,
approvals and identity words. The service running on its own serves the
programs and keeps the links to your paired devices; see ["Run the service
on its own"](#run-the-service-on-its-own).

A machine that is not set up yet goes straight to the First run wizard,
which sets it up with the app's own service.

### A service on another machine

The app can manage the secrets service of another machine, a server
without a desktop for example: unlock and lock it, change its settings,
edit its vaults. That service must run on its own there and listen for the
app.

![Pair with a service: the address and the code](images/servicechoice-pair-light.png)

**To pair the app with a service on another machine:**

1. On that machine, with its service unlocked, run `tsm remote enable
   --listen <address:port>` (an address of it your desktop reaches) and
   open that port in its firewall for your desktop.
2. Still there, run `tsm remote pair`. It prints the address and a code
   such as `7-guitar-orbit`, valid 5 minutes for one device.
3. In the app's start-up question choose **"Pair with a service…"**. The
   dialog "Pair with a service" asks for the **"Address"** and the
   **"Code"**; choose **"Pair"**.
4. The dialog then says "Paired with *name*" and shows the service's eight
   words. Compare them with what `tsm status` prints there (`identity`).
   - **"The same"**: the service is now selected in the question:
     "Continue" uses it.
   - **"Not the same"**: it is not the service you meant (a wrong
     address). The app forgets it at once and revokes this device there;
     check the address and pair again on the right machine.

![A service paired: its words to compare](images/servicechoice-pairwords-light.png)

From then on the service is offered by its name and address. The app asks
for its master password when it is locked.

What protects you here:

- The code is used once, within 5 minutes, and a wrong guess ends the
  pairing: someone on the network cannot try codes.
- After the pairing, only this device opens the link to that service, and
  only that service answers it. The link is encrypted with a key exchange
  that also resists a future quantum computer.
- The master password crosses the network only inside that encryption.
  The service never serves secrets to programs over the network: programs
  on that machine are still served by its own service only.
- A paired app administers the service but cannot take it over.
- The service limits the connections per address and blocks an address
  for an hour after five failed handshakes.

**To forget a service on another machine:** choose the icon beside it
("Forget this service"), then "Forget". The app no longer offers it, and
this device is revoked there when it can be reached now; otherwise revoke
it there with `tsm remote revoke <device>` (`tsm remote list` names the
devices). A remembered service on another machine that does not answer
brings the start-up question back with the reason.

## The First run wizard

On a machine that is not set up yet, the app opens "Set up Tom Secrets
Manager". Its steps are "The vault", "Protection", "This machine" and "Done".
At the top of the first step you choose:

- **"Set up the vault here"**: create your primary vault, or open one you
  already have; or
- **"Pair with another desktop"**: this machine gets its vaults and keys
  from a desktop that is already set up (see
  [Setting up by pairing](#setting-up-by-pairing)).

Above them, **"Try the demo vault"** opens the public demo vault instead
(below). Above everything, **Language** chooses the app's language: the
system's is preselected when it is English, German, French or Spanish
(see [Language](#language)).

### Trying the demo vault

"Try the demo vault" sets this machine up with a demo vault of your own in
one click, nothing to type. It is written into the public repository
`al-the-bear/tom_tsm_demo_vault` (folder `demos`) with demo entries: logins,
a one-time code, an SSH key, notes and attachments. The button fills in its
place and its master password, `tom-secrets-demo`, sets the machine up with
the defaults of step 3 and opens the vault.

While it is open, a red banner says **"Demo vault: anything you store here
is public."** The master password is public, and the repository's GitHub
token is in its shared demo vault, so anyone can read and change your demo
vault. Browse, add, edit and delete entries as in your own vault: every
change is saved to the demo repository. Never store a real secret there.
**"Reset the demo vault"** in the banner puts the demo entries back (it
asks first).

### Leaving the demo vault

The demo is this machine's primary vault. To set up your own vault instead,
choose **"Leave the demo vault"**: in the demo banner at the top of the
window, or in Settings › This machine. After you confirm:

1. the service stops (a service running on its own too: the question says
   so);
2. this machine's demo setup is moved aside, into a folder next to the
   app's data folder named after the date (for example
   `TomSecretsManager.demo-20261209`); nothing is deleted, and the app keeps
   its own preferences;
3. the service's keychain items of that setup are removed;
4. the First run wizard opens: set up your own vault.

The demo vault stays on GitHub. Once your own vault is set up, you may
delete the folder the demo setup was moved to; the message after leaving
names it.

### Step 1: the vault

![First run: the vault](images/first-run-vault-light.png)

Choose **"Create a new vault"** or **"Open an existing one"**, and where it
is: **"On this computer"** or **"In a GitHub repository"**.

- **On this computer:** give the "Vault file" (or "Choose…" one; a new vault
  is suggested as `primary.kdbx`).
- **In a GitHub repository:** give the "Owner", the "Repository" and the
  "File in the repository". The repository must be private and have a first
  commit (create it with a README). Then "Enter a token…": a **fine-grained
  personal access token** for that one repository with Contents: Read and
  write. The app keeps it in this machine's keychain. "Check the repository"
  confirms the token sees the repository and shows when the token expires;
  when GitHub reports no expiry, "Set its expiry…" so the app can remind you
  before it runs out.

Then the **master password**, twice for a new vault ("Master password",
"The same again"; at least 10 characters). Nobody can recover it for you:
keep it where you keep your other recovery codes. When you open an existing
vault that has a key file, give the key file with the password.

Opening a vault with an outer encryption asks for its "Repository key
(base64)", typed or "From a file…".

### Step 2: protection

![First run: protection](images/first-run-protection-light.png)

Both layers are optional, and each adds a key you must not lose: without it
the vault cannot be opened on another machine.

- **"Key file"**: a KeePass key file joins the master password; the vault
  opens only with both. It never goes to GitHub. "Save a copy…" puts a copy
  (`primary.keyx`) where you keep your recovery codes.
- **"Outer encryption"**: the file is encrypted once more under a repository
  key (`primary.kdbx.tsmx`). Choose the "Cipher": "XChaCha20-Poly1305
  (recommended)" or "AES-256-GCM". "Save a copy…" saves the repository key.
- **"Emergency sheet"**: "Print the emergency sheet…" or "Save it as a
  PDF…". The sheet lists your vaults, their repositories and formats, and
  every key file and repository key as a QR code; the master password line
  is left blank for you to write in. Keep it offline; if you save the PDF,
  print it and delete the file.

The app reminds you when these keys are due for rotation.

### Step 3: this machine

![First run: this machine](images/first-run-machine-light.png)

- **"This machine's name"**: how this machine appears to your other devices
  and in approvals (for example `laptop1`).
- **"Default environment (optional, e.g. prod)"**: the environment programs
  on this machine get when they name none.
- **"Serve only the primary vault"**: off, the machine serves every vault the
  primary lists.
- **"Lock"**: "When idle" after a number of "Minutes", or "Never on its
  own".
- **"After a lock"**: "Unlock with Touch ID after a lock" (macOS and
  Windows) and "Use a PIN after a lock"; the PIN is asked when the vaults
  open.
- **"Advanced"**: "Where the device settings' key is kept" (the keychain
  where there is one, else the vault; the keychain; the primary vault; a key
  file beside the settings).

"Set up this machine" writes the setup, starts the service and unlocks it.

### Step 4: done

![First run: done](images/first-run-done-light.png)

The last step says what was set up and when its keys and GitHub token are
due, and offers the next things to do: "Import from 1Password or Enpass" and
"Pair another desktop". "Open my vaults" takes you to the main window.

### Setting up by pairing

![First run: set up by pairing](images/first-run-pairing-light.png)

On a desktop that is already set up, open **Pairing** and choose "Pair a
device": it shows an address and a code (see
[Pairing another device](#pairing-another-device)). On the new machine, in
the wizard's first step, choose "Pair with another desktop" and give:

- **"Its address"** as the other machine shows it, for example
  `192.168.1.20:47900`. On the same network leave it empty: the app finds the
  other machine by the code. Over a VPN, type the address.
- **"The code"**, for example `7-guitar-orbit`, or through a relay one
  with three words, for example `7kqfm-guitar-orbit-maple`.
- **"This machine's approval link (optional)"**: a VPN or LAN address of
  this machine and a port, for example `10.8.0.6:47731`, never `0.0.0.0`.
  The other machine is told it and answers this one's approval prompts over
  the link at once. Left empty, this machine has no approval link.
- **"This machine's name"**.
- **"The relay it names (optional)"**: when the other machine's Pairing
  screen also names a relay and this machine is neither on its network nor
  on the VPN. The pairing then goes through that relay; with an address
  typed too, the address is tried first. A relay server
  (`tsm:https://…`) or a magic-wormhole server (`wormhole:ws(s)://…`) needs
  nothing more. A GitHub repository
  (`github:<owner>/<repo>`) needs **"This machine's GitHub token for that
  repository"**, a fine-grained token with contents read and write: the
  repository must be reachable before the pairing starts. The same token
  opens the primary when the primary lives in that repository; through a
  relay server the other machine must include the primary's token in what
  it gives, when the primary is on GitHub.

Choose "Pair". While it says "Waiting for the other machine…", confirm on the
other machine what this one gets. The wizard then lists what it was given
(the vaults, the shared configuration, GitHub tokens); nothing is stored yet.
Type the "Master password of the primary vault", go on to "This machine",
and choose "Set up this machine". The Protection step is left out: the keys
come from the other machine.

## The setup assistant

**Help** (the question mark in the top bar) › **"Set up Tom Secrets
Manager…"** opens the setup assistant: every way to set the product up,
also the setups the app itself takes no part in (a server that only runs
programs, a Kubernetes cluster, serverless functions). The First run's last
page offers it ("Set up more"), and so does an empty Pairing screen. It
reads the scenario catalogue built into the app, so it needs no network.

**Your setups.** Give a setup a name and choose "Start". Each setup keeps
its answers, your values and the steps you ticked on this device, so you
come back to it; keep several side by side, and forget one with its
delete button. Nothing secret is kept: a value that looks like a token or a
key is refused ("looks like a secret and is not kept").

1. **Questions, one at a time.** Each question has a short explanation and
   "Why do we ask?". The answers lead to one setup: what you keep secrets
   for (people, or programs and servers), where the vaults live, where the
   programs run, and for some setups a little more (a confidential VM,
   Nitro Enclaves, how pods or functions get their secrets). Once the setup
   is known, it may ask what refines its steps and files: whether devices
   reach the server, which cloud it runs in (AWS, Google Cloud or Azure:
   for a confidential VM, a server in a company's cloud, a server group
   and serverless functions, whose commands, identities, KMS keys and
   files are that cloud's), how strict the machines are (the security
   profile of an isolated server, or of a server group's members).
   "Change" beside an answer takes it back
   with every answer after it; the path changes with it.
2. **The recommendation.** The setup that fits, why it is recommended (the
   safest that stays usable), and beside it its alternatives in a table:
   security (the identity-key protection of its unattended machines and
   what root there gets), effort and what you need. "Choose this instead"
   takes an alternative. Below: what a compromise exposes (a rebuilt binary
   run by an ordinary user, root or an administrator), what it chooses
   (setup, reach, storage, backups, owner key, enrollment, delivery), its
   recommendations, and **"Updating this setup"**: what a new image or
   release, a new service version and a new program version take, what
   survives, and the trade-off. A setup marked "Specified, not built yet"
   is described in the protocol but not built.
3. **The steps.** "Your values" (names, addresses, regions, groups) fill
   the steps and files; each field shows an example. Each step says which
   device runs it (your desktop, the server, an administrator's machine,
   kubectl and helm, the cloud's console, the deployment pipeline), what it
   does, the commands to copy, the check that shows it worked (with its
   command, such as `tsm status`) and, under "When it fails", what to do.
   A step the app itself does opens its screen with your values filled
   in:
   - **Pairing**: the device to pair is named beside "Open the pairing
     window" (opening it stays your click); a step choosing a paired
     server's security profile opens "Security profile…" with the profile
     of your answer chosen;
   - **Pairing › Server groups**: "New server group…" with the group's
     name and its vaults ticked, "Enrollment policy…" with the step's rule
     and member limit (a step that creates the group and sets its policy
     opens one after the other), and the group's "Security profile…" with
     the profile of your answer chosen;
   - **Servers**: "New invitation…" for your client when the server has
     it, else "New client…" with its id (once an owner key and a server are
     there);
   - **Keys**: the emergency sheet to print or save;
   - **Add a realm** and **First run** as they are.

   Each dialog takes the values once; closing it leaves nothing behind.
   Tick a step when it is done; the count shows how far you are.
4. **The configuration files.** Docker Compose files, Helm values, systemd
   units, Lambda settings, enrollment policies (as `tsm groups policy`
   commands), IAM policies, filled with your values from the catalogue's
   templates: copy one, or "Save…" it where you choose. A file never holds a
   secret: each `<...>` says where the secret comes from (an instance token,
   a recipient, an approver list).

**On the phone** the assistant is the same (Settings › "Set up Tom Secrets
Manager"), read-only: the commands and files are copied, not saved, and a
step names the app's screen instead of opening it.

## Unlocking and locking

![The Unlock screen](images/unlock-locked-light.png)

**To unlock:**

1. Open the app: it shows **"Unlock"** while the service is locked.
2. Give the master password (and the key file, if the primary has one), or
   the PIN, or use Touch ID or Windows Hello (below).
3. Choose "Unlock".

After a restart of the service the master password is asked **once**: that
keeps it in your memory. From then on the PIN and Touch ID or Windows Hello
undo every lock, until "Lock completely", 5 wrong PINs or 7 days after the
last unlock with the master password.

When a program is waiting for the secrets, the screen says "A program on
this machine waits for the unlock", and a notification "Unlock the secrets"
appears while the window is closed.

**To lock:** choose the lock button in the top bar, press Cmd+L (Ctrl+L on
Windows and Linux), or choose "Lock" in the tray menu. The service also locks
by itself as [Settings](#settings) say (when idle, after a longest unlocked
time, or never). Locking drops every open vault from the app's memory.

**To refresh:** choose the refresh button in the top bar, beside the lock,
or press Cmd+R (Ctrl+R on Windows and Linux). The app fetches every vault
from GitHub at once; a vault that did not change costs one quick request.
Beside the button "fetched 21:30:15" says when the vaults were fetched last
(by the button, the check while the app is open, or the service's own
timer). When the last fetch did not get through it says why: "GitHub
cannot be reached", "GitHub refused the token", or "fetch failed" with the
reason in the button's tooltip.

While the app is open, it also looks for changes by itself every 30
seconds (Settings › "While this app is open, check for changes every"), so
an entry saved on another device shows here within that time. On a desktop
this goes on while the window is minimised, covered by other windows (a
full-screen remote session too) or closed to the menu bar; on the phone it
runs while the app is in front. The service's own timer ("Minutes between
pulls of the GitHub vaults", 5 by default) goes on when the app is not
running. On macOS the app is kept out of App Nap, which would otherwise
hold up its checks and approval prompts for up to minutes while its window
is hidden.

**A save that waits for GitHub.** When GitHub cannot be reached (or refused
the token), a save is kept on this device: the editor says "Saved on this
device; GitHub cannot be reached. It is written there when GitHub
answers.", a bar under the top bar names each vault with such a change and
since when, and Status counts it with the time of the save. The service
writes it at its next fetch that reaches GitHub, merged when another device
wrote meanwhile; the bar then goes and a message says when it was written.
Until then keep the device unlocked: the change is kept in memory only, and
a lock or a stop of the service loses it.

**Saving.** An entry you save or add shows in the list at once. Writing it
to GitHub takes a few seconds (a commit of the vault's file): meanwhile the
top bar shows "Saving…" with a small spinner, and its tooltip names the
vault. When it is gone, the change is on GitHub and the other devices
fetch it at their next look.

Other screens you may meet before unlocking:

- **"The service is not running"**: "Start the service".
- **"Service stopped"**: the service ended; start it again to go on.
- **"The service cannot be started"** or **"The service did not start"**:
  the screen says why; "Look again" once it is fixed.
- **"Take over the service"**: a service runs that this app holds no key
  for (it was started from the command line, or another admin took it
  over). Taking it over sends your master password to it. The app shows
  this screen only after it checked that what answers is your service
  (below). A locked service is unlocked with the same password: you type
  it once. Where the unlock needs more (the repository key from the
  emergency sheet, a new GitHub token), the Unlock screen asks for it.
- **"This is not your secrets service"**: something answers where your
  service would be that is not it. The app sends it nothing and asks for no
  password; the screen says what is wrong and what to do. See
  ["This is not your secrets service"](#this-is-not-your-secrets-service).
- **"Is this your secrets service?"**: a running service the app has not
  met; compare its eight words (see ["Is this your secrets
  service?"](#is-this-your-secrets-service)).
- **"The service's identity changed"**: see ["The service's identity
  changed"](#the-services-identity-changed).

Each of these screens, and the Unlock screen, has a way back at the
bottom:

- **"Use another service…"** closes the connection to the service found,
  sending it nothing more (no password, no take-over), and shows "Which
  secrets service?" again.
- **"Use the app's own service"** (where the service found is another
  one) starts the app's own service at once. When the remembered choice
  led to this screen, **"Stop starting with … (it was remembered)"** below
  it is ticked: the app asks again at the next start. Untick it to keep the
  remembered choice.

![The service is not running](images/connect-noservice-light.png)

![Take over the service](images/claim-needed-light.png)

A vault with a password of its own shows "has a password of its own" in the
vault browser; "Open…" asks for it.

### Unlocking with a PIN

A PIN undoes an idle or screen lock without the master password, on macOS,
Windows and Linux.

**To set a PIN when you unlock:**

1. On the Unlock screen, type the master password and tick **"Use a PIN
   next time"** ("After this unlock: a PIN undoes the next idle or screen
   lock.").
2. Choose "Unlock". The screen **"Choose a PIN"** follows.
3. Type the PIN under "PIN" and again under "The PIN again": at least 6
   characters; letters are allowed.
4. Choose **"Save the PIN"**, or "Not now" to go on without one.

![Choose a PIN after the unlock](images/pin-choose-light.png)

You can also set it later: Settings › Unlock › "Set a PIN".

**To unlock with it:** the Unlock screen asks for the "PIN" (below "Unlock
with Touch ID", when that is kept) and "Unlock". "Use the master password"
switches to the password, and "Use the PIN" back. After a wrong PIN the
screen says how many attempts are left before the master password is
needed.

![The Unlock screen asking for the PIN](images/unlock-pin-light.png)

What the PIN survives:

- **Survives:** every idle and screen lock, and "Lock" in the tray.
- **Ends:** a restart of the service (a reboot, an update), "Lock
  completely" in the tray, 5 wrong PINs in a row, a master password changed
  on another device, and 7 days after the last unlock with the master
  password. Then the master password is asked once.

**After a restart:** right after the master password the app shows **"Your
PIN"**: "Your PIN, to unlock with it again. No PIN is kept anywhere, so
after a restart it is typed once after the master password." Type it and
choose "Unlock with the PIN again". "Not now" leaves it for later:
Settings › Unlock › "Type the PIN".

![Your PIN, once more after a restart](images/pin-rearm-light.png)

What protects you: the PIN and the keys it opens live in the service's
memory only, sealed under a key made from the PIN. Nothing of the PIN is
written to the disk, so a stolen or copied disk offers nothing to try PINs
against, and someone at the locked machine gets 5 tries before only the
master password opens it. Only the app may send a PIN to the service; the
command line `tsm` always takes the master password. The device settings
keep only the switch that the PIN is on.

**To change or remove the PIN:** Settings › Unlock, "Change the PIN" or
"Remove the PIN".

### Unlocking with Touch ID or Windows Hello

On macOS and Windows, Touch ID or Windows Hello (face, fingerprint or the
Hello PIN) can undo a lock the same way:

- **After a lock:** **"Unlock with Touch ID after a lock"** (or "Windows
  Hello") is on by default; the Unlock screen and the First run offer it,
  Settings › Unlock switches it. After the first unlock with the master
  password, "Unlock with Touch ID" opens every later lock, whatever the lock
  mode. It lasts as long as the PIN: a restart, "Lock completely", 5 wrong
  PINs or the 7-day limit end it. The app keeps only a token for the
  service behind Touch ID, never a key.
- **Saved:** tick "Remember the master password with Touch ID" when you
  unlock, or switch it on in Settings. The unlock then survives restarts of
  the service and the app. **It skips the one master-password unlock after
  a restart** that keeps the password in your memory, so you may forget it;
  both the checkbox and the switch say so. A saved unlock also opens the
  vault when you have forgotten the password, so on this machine you could
  set a new one; switch it off where that is not wanted.

What a saved unlock keeps is the vault's composite key (the key the master
password and key file make) and its repository key, never the password
itself. When there is one, the app asks for the check as soon as the unlock
screen appears; cancel it to use the PIN or the master password instead.

The master password always works. The app asks for it once, and keeps the
unlock again afterwards, when:

- the vault's master password was changed (perhaps on another machine);
- a fingerprint or face was added or removed, or Windows Hello was set up
  again;
- the check is locked after too many attempts, or cannot be used (a remote
  session, a closed lid);
- the app now uses another service (its own, or one running on its own),
  or the service started anew: the Unlock screen says "Touch ID works again
  after one unlock with the master password". A saved unlock goes on
  working with either service, a taken-over one included.

**On macOS, in the ad-hoc signed app** (not signed by its developer team), Touch
ID is the weaker, gate-only form: it guards the unlock, but the unlock is
kept in the login keychain, where a program running as you can read it
without Touch ID. Settings say so. With Windows Hello the key exists only
after Hello has signed, so nothing without Hello opens it. **Linux has no
OS unlock**: the master password and the PIN unlock there.

## The main window

![The main window with the vaults](images/vaults-unlocked-light.png)

The app follows the system's light or dark appearance:

![The main window in the dark theme](images/vaults-unlocked-dark.png)

The rail on the left holds the [realms](#realms) at the top, then the
screens: **Vaults**, **Environments**,
**Conflicts** (with the number of conflicted entries), **Clients** (with the
number of approvals waiting), **Proposals** (with the number of logins
proposed), **Health**, **Keys** (with the number of keys due),
**Pairing**, **Servers** (with the number of proposals waiting for your
owner key), **Sharing**, **Import**, **Settings** and **Status**.

The top bar holds:

- **"Search every vault"** (Cmd/Ctrl+F);
- **"Tree"** and **"List"** (Cmd/Ctrl+1, Cmd/Ctrl+2);
- **"Vault-aware"** (system vaults show keys, overlays, bindings and
  readers; personal ones logins, URLs and TOTP) and **"Uniform"** (one
  column set for every vault);
- the sync state of the GitHub vaults, the approvals and keys-due badges, and
  the lock button.

Cmd/Ctrl+N makes a new entry, Cmd/Ctrl+S saves the entry being edited.

Every field where you type a secret (a master password, a passphrase, a
token, a PIN) is masked and has an eye button: "Show" shows what you typed
until you press it again ("Hide"); it is masked again when the app's window
loses the focus, and the next time the dialog opens. A masked field takes a
paste, but its text cannot be copied or cut out of it while masked.

**Copying what a screen says.** The text of every screen and dialog can be
selected with the mouse (drag, or double-click a word) and copied with
Cmd/Ctrl+C or the context menu; Cmd/Ctrl+A selects a whole screen. A
secret is never part of a selection (a password field, a value revealed in
Environments or the overlay editor, a one-time code, a generated password):
it is copied only with its own Copy button, which clears the clipboard. Error
messages have a Copy button beside them, and an error notice a "Copy"
action. "Copy details" copies a paired device's lines (Pairing), a Status
block, a section of Keys or Clients, an alert, and the audit records shown.

While a key is due, a banner names it: "Snooze" hides it until the next
reminder step, "Open Keys" goes to the [Keys](#keys) screen.

## Realms

A realm is a primary vault with its own vaults, devices, grants and master
password. A device may hold several, side by side, as several accounts in
one password manager: your own, your team's, a client's on a tsm server.
Nothing of one realm reaches another; the realm of this machine's own
primary is the default realm.

**The switcher.** Under the shield at the top of the rail, each realm has
an avatar in its colour with its first letter, a lock while it is locked;
its tooltip names it. Clicking it works in that realm: the vault browser,
search, Health, Keys, Clients, Pairing and Settings are that realm's, and
the top bar names it. A locked realm opens its Unlock screen, which names
the realm and lists the others to choose instead; each realm is unlocked
with its own master password, PIN, Touch ID or Windows Hello. "Lock" locks
every realm.

![The All realms view: every unlocked realm's entries, the realm on every row](images/vaults-allrealms-light.png)

**All realms.** With more than one realm, the avatar with the loop shows
every unlocked realm at once, each row with its realm's chip; the locked
realms are named above the list. Its tabs, which the rail's Vaults,
Health, Keys, Clients and Pairing open too (they stay in the All realms
view):

- **Entries** and **Health**: their entries, searched together, and their
  health findings. Clicking a row works in its realm and shows the entry.
- **Keys**: the keys and secrets due of every realm, soonest first.
  "Renew…" renews a GitHub token in its realm; "Open in its realm" works
  in the realm and shows its Keys screen, where the key is rotated.
- **Clients**: the open alerts on unusual use ("Revoke this grant",
  "Expected"), the grants ("Revoke") and the audit records of the last
  7 days, each acted on in its realm.
- **Pairing**: the paired devices of every realm; "Revoke" revokes a device
  in its realm (another device there approves it, or, without one, that
  realm's master password).

![All realms: the keys due of every realm](images/keys-allrealms-light.png)

![All realms: the grants and audit of every realm](images/clients-allrealms-light.png)

![All realms: the devices of every realm](images/pairing-allrealms-light.png)

**Add a realm** (the person button under the realms):

- **A new primary**: its name on this device, where it is kept
  (`github:owner/repository/primary.kdbx` with the repository's token, or
  `file:` and a path), and its master password typed twice;
- **An existing primary**: the same, with its master password and, where
  this device holds none, its key file;
- **Pair with another device**: on the other device, open Pairing in the
  realm to give; type the link of its QR code (or its code and address)
  here. The other device's name for the realm is proposed. A realm on a tsm
  server names its server and client;
- **An invitation of a tsm server** (joining a company's server): the
  server's owner sends you a link (`tsm-invite:…`) and, by another channel,
  a code. Paste the link and press "Check the server": the app reads the
  server's identity key, checks it against the link and shows its words.
  Compare them with the words the owner gave you; only after "The words
  are the same" does the app ask for the code (typed by you, never taken
  from the link or the clipboard). Choose where the first realm lives ("As
  the invitation says", "On the server", or "In a GitHub repository" with
  the repository and a fine-grained token for it alone, which the server
  checks and keeps), set the realm's master password and add it. The
  emergency sheet of the new realm is offered at once. A wrong code says
  how many tries are left; an invitation that expired, was used, was
  revoked or was burnt by five wrong codes says so: ask the owner for a new
  one. Without a connection to the server, the invitation file does it in
  two steps: the request file is written for the owner, and its answer
  file imported later. For a first realm in a GitHub repository, **Make a
  token on GitHub…** opens GitHub's page for a new fine-grained token,
  filled in for that repository's owner with contents read and write:
  choose the repository under Repository access, make the token and paste
  it (GitHub makes such tokens only on its own page, also when this device
  is signed in with the GitHub App).

![Joining by invitation: the server's words compared before the code](images/realms-invitation-light.png)

**Invitation links.** A `tsm-invite:` link clicked in a mail, a chat or a
browser opens the app: it starts, or comes to the front when it runs, and
opens "Add a realm" at the invitation with the link filled in (once the app
is unlocked). The app registers the scheme on every platform: on macOS
with its bundle, on Windows with the MSIX package (a plain install
registers it for the user at its start, `HKCU\Software\Classes\tsm-invite`),
on Linux with the package's `.desktop` file (a plain install writes a
handler entry of its own and makes it the default with `xdg-mime`).

- **On *server* (*client*)**, one for each tsm server and client a realm
  of this device lives on, where this device is one of the client's admins
  (the device that redeemed the invitation, or one paired in with "Also a
  client admin"): a further realm of that client on that server. The app
  first reads the client's policy and shows it ("1 of 3 realms used by
  acme", and whether realms may be on the server or in a GitHub
  repository); a client that uses all its realms has nothing to fill. Give
  the realm its name on this device and, optionally, its id on the server
  (by default the same), choose where it lives ("On the server", or "In a
  GitHub repository" with the repository and a fine-grained token for it
  alone, which the server checks and keeps), and set its master password
  twice. The realm is made with an empty primary and added at once,
  unlocked; its emergency sheet is offered. When the server refuses (the
  policy reached meanwhile, a storage kind it does not allow), the dialog
  says so with the server's words and nothing is added.

![A further realm on the client's server, its policy shown first](images/realms-onserver-light.png)

**A realm's menu** (hold or right-click its avatar): **Rename…** (it is
locked afterwards), **Make it the default realm…** (every realm is locked,
their states move with a backup and the service starts again), **Serve
through a tsm server…** (below), **Remove from this device…** (its keys,
data and cache deleted after its master password; its primary stays) and
**Leave this realm…** (below).

**Moving a realm to a tsm server.** A realm whose vaults are in GitHub
repositories can be served by a tsm server this device is a client admin
of, without copying anything: "Serve through a tsm server…" in the realm's
menu lists its repositories.

1. **Adopt a repository:** choose it and the server, optionally the
   realm id it gets there (by default the repository's name), and give the
   server a fine-grained GitHub token of its own for that repository alone
   (contents read and write); the server checks and keeps it. The vaults
   stay where they are, and every device still reaches them directly.
2. **Switch the devices one by one:** "Use the server on this device"
   on each device of the realm ("Reach it directly again" goes back).
   The dialog shows each device's state, as its own record says: through
   the server, directly on GitHub, or not reported yet.
3. **Parallel access:** while any device still writes the repository
   directly, the dialog says so in red. The server's guarantees (each
   device's access, the audit of fetches, signed writes, the head log)
   hold only on its own path; a device writing directly uses a token the
   server checks nothing about.
4. **Server only:** once this device uses the server, "Server only…"
   (confirmed) ends direct access: every device reaches the repository
   through the server, and its tokens are removed from the realm's primary
   and this device. The dialog then lists the devices whose own GitHub
   access you revoke on GitHub (a GitHub App sign-in or a fine-grained
   token with its expiry): the server cannot do it for them. "Allow direct
   access again" undoes it.
5. **Move to another storage kind…:** the server keeps the realm's vaults
   in the GitHub repository or on the server itself. Choose the other
   kind (for GitHub, a repository and its token) and "What is left
   behind?": the dialog states it first (the GitHub history of N commits
   stays in the repository but is no longer used, or the older versions
   kept on the server are set aside). "Move it" then moves the newest
   version of each vault; the devices' paths do not change.

![A repository adopted by a tsm server: this device through it, another
still direct](images/realms-serve-light.png)

![Server only: the GitHub access to revoke on
GitHub](images/realms-serveronly-light.png)

Every approval prompt, device change and notification of a further realm
names it; Clients shows the waiting prompts of every realm, each with its
realm, the grants and audit of the realm worked in, and the alerts of every
unlocked realm, each with its realm's chip (answered in its realm).

**Fills from every realm.** The browser extension, Password AutoFill on
macOS and Windows' passkey dialog offer the logins and passkeys of every
unlocked realm, whichever realm you work in: each names its realm once more
than one realm is unlocked (a chip after the title in the browser, after
the site in the AutoFill list, after the title in Windows' list). A system
vault of any realm never fills. Locking a realm on its own takes its logins
out at once; a browser's grant and its prompt belong to the realm of the
login it asks for.

### Pairing into a realm and leaving one

The Pairing screen gives from the realm worked in: the other device gets
that realm's vaults and keys only and is listed among its devices. For a
realm on a tsm server, **"Also a client admin"** (off by default) lets the
new device create realms on the server within the client's policy; either
way this device lists the new device's own keys in the realm on the server,
so the server knows it as the same client. A device in realms of two
clients is two unrelated keys to the server.

**"Join another realm…"** pairs this device into another device's realm, as
"Pair with another device" above. **"Leave this realm…"** (a further
realm) writes this device's revocation into the realm for its approvers,
takes it off the realm's device lists on a tsm server and removes the realm
here. A device that left shows on the approvers' Pairing screen with
**"It left: revoke …"**, which confirms the revocation.

Revoking a device, or declaring it compromised, acts in the realm worked in.
Where the device is paired in your other unlocked realms too, the app
offers **"Also in your other realms"**: each realm's change is its own,
approved there (or with that realm's master password).

## The vault browser

### Tree and list

![The vault browser as a tree](images/vaults-tree-light.png)

- **Tree** shows the groups of each vault, the entries of the chosen group
  and the chosen entry's details.
- **List** shows every entry, filtered by "Vault", "Type" and "Tag".

**To make a pane wider or narrower,** drag the divider between the tree
(or the filters) and the entries, or between the entries and the details.
A double-click on a divider gives the pane its default width back. With the
keyboard: click the divider (or reach it with Tab) and move it with the
left and right arrow keys, Shift for bigger steps, Home for the default.
Each pane keeps a minimum width; the tree view and the list view remember
their widths separately, also after a restart, and on a smaller window the
panes are narrowed for the moment only.

**On a narrow window** (the window can be made as small as 960 x 600) the
browser shows two panes: the entries beside the details. "Groups" (in the
list view "Filters") above the entries puts the tree in their place;
choosing a vault or group shows its entries again, and "Entries" goes back
by hand. Below a 1200 px window the top bar's search reads "Search" and the
time of the last fetch is in the Refresh button's tooltip. The rail on the
left scrolls when the window is too low for all its destinations.

The vault's menu has "New group", "Confirm every SSH signature" (see
[The ssh-agent](#the-ssh-agent)), "Export…", "Remove the vault…" (every
vault but the primary; below), "Show the app's own groups" (below), and
"The rewritten branch…" while its branch on GitHub was rewritten, "The
older file…" while an older file of it was put back, "The versions the
server showed…" while a tsm server showed devices different versions
(below); a group's
menu "New group in it", "Rename",
"Move…", "Export…" and "Delete…"; the recycle bin's menu "Empty the
recycle bin…".

**To delete a group** (an imported category, for example): its menu,
"Delete…". The question says whether the group is empty; when it is not,
it says how many entries it holds, in it and in the groups below it, and
"Delete the group and its N entries" deletes them with it. The entries go
to the recycle bin, where they can be restored; a group already in the
recycle bin is deleted for good. "Empty the recycle bin…" deletes
everything in it for good.

**To remove a vault:** its menu, "Remove the vault…". The vault leaves the
primary's list, and no device serves it any more. The dialog asks:

- **"Also delete its file"** from GitHub (in one commit) or from this disk.
  Off, the file stays and the vault can be added again.
- **"Also remove its history"** (a GitHub vault whose file is deleted):
  the repository's history is cut to its current state, so no commit keeps
  the file. Git cannot drop one file from the history alone, so every vault
  in that repository keeps only its current state, as a compaction that
  retains nothing does; other devices follow the new history by themselves.
- **"Forget its keys"**: off by default. Its password, key file and
  repository key then stay in the primary (in `.tom-secrets/removed-vaults`),
  so adding the vault again asks for none of them.

**To add an entry:**

1. Choose the vault and group in the tree.
2. Choose "New entry" (the + above the entries) and the type: "Login",
   "API token", "Secure note" or "SSH key" (Cmd/Ctrl+N makes a login);
   give its title.
3. Fill in the editor (below) and choose "Save".

Overlay groups (named `@host:…`, `@env:…`) are not shown as folders: their
entries appear as the entry's overlays and are edited in its overlay editor
(below). A group you create or rename to such a name leaves the tree; a
notice says so and offers "Show overlay groups". That switch (a vault's
menu; in the list view, the box of the same name under the filters) shows
them in the tree, marked with layers, so a mistaken one can be found: its
menu has Rename and Delete only, and nothing new is created in it. Choose
it again to hide them; a lock hides them too.

**The app's own groups** are hidden: `.tom-secrets` (the further vaults'
keys, the devices, the rotations), `tsm.grants` (the signed grants),
`tsm.sharing` (your member key and the members) and each vault's
`.tom-secrets` entry (its kind and settings). The tree, the lists, the
search and the places to move or import into leave them out. You change
what they hold in Keys, Clients, Pairing and Sharing.

**To look at them:** a vault's menu, "Show the app's own groups" (in the
list view, the box of the same name under the filters). They are then
shown with a lock and are read-only: a group has no menu, an entry cannot
be ticked, edited, shared or given overlays, nothing can be created in or
moved into them. Choose it again to hide them; a lock hides them too.

![The app's own groups, shown read-only](images/vaults-owngroups-light.png)

Tick entries to act on several at once: "Move…", "Share…" (see
[Sharing](#sharing)), "Tag…", "Move to the recycle bin", "Clear the
marks".

![The vault browser as a list, a login in the editor](images/vaults-list-light.png)

A vault GitHub cannot serve now is marked with the reason and its age.
By default the vaults are kept in memory only: the vault is marked
"offline, changes wait in memory", and a change is kept in memory and
written when GitHub answers (the Status screen counts it; it is lost if the
service stops or locks first). With the offline cache on, it is marked
"offline copy" and opens read-only.

### A new vault

![The New vault dialog](images/newvault-dialog-light.png)

"New vault…" (under the vaults in the tree; also on the Environments and
Import screens) creates a further vault beside the primary:

- its **name** (the store name: lower-case letters, digits, `-` and `_`),
  its **kind** ("Personal: your own passwords", "System: secrets for the
  processes" or "Development: relaxed checks"; shared vaults are made under
  [Sharing](#sharing)), an optional "Purpose" shown in the app and, for a
  system vault, **the environment it serves in** (`env`; every entry of
  the vault is bound in it; left empty, it serves in every environment);
- for a development vault, **the checks relaxed for its secrets** (see
  [Development vaults](#development-vaults));
- **where it lives**: "Beside the primary" (its GitHub repository or its
  folder), "Another GitHub repository" (`owner/name`, an optional folder,
  and its token when this machine's keychain has none, kept with the vault's
  entry in the primary), "A file on this machine" (an absolute folder) or
  "On a tsm server" (below); the vault's place is shown below;
- its **keys**: "Generate the master password" (kept in the primary only,
  so the vault opens wherever the primary does) or one you type; a "Key
  file": "None", "The primary's key file" or "A new key file";
- "Outer encryption (.kdbx.tsmx)": under "A new repository key" or the key
  the repository's other vaults use, with its cipher.

"Create" has the service write the new file where it lives and list the
vault with its keys in the primary; every machine that opens the primary
serves it from then on. Save copies of a new key file and repository key,
and replace your emergency sheet.

### A vault on a tsm server

A tsm server keeps vaults for a team in realms (protocol.md 6.16). Its
owner gives you the server's address, the client and realm names and the
server's words, and makes this device's service the client's admin (by an
invitation, `tsm invite`, or on the server). In "New vault…" choose "On a
tsm server (a realm of your team)":

- "The server's address": `https://tsm.example.org` (through the server's
  tunnel, `tunnel+https://<relay>/<server>`, and then paste "Its identity
  key", which its owner shows with `tom_secrets_relay owner show`);
- "Client" and "Realm" (3 to 32 of `a-z`, `0-9` and `-`) and an optional
  folder;
- "Show the server's words": the app reads the server's key and computes
  its words itself. Compare them with the words the owner gave you, and
  tick "They are the words the server's owner gave me" only when they are
  the same.

"Create" pins the server's key in the primary, creates the realm when the
client has none of that name, writes the vault there and lists it with a
realm key every device of yours opens it with. From then on the vault is
fetched at the unlock and refreshed like a vault on GitHub: in memory only
unless the offline cache is on, merged when another device wrote meanwhile,
refused when the server's key ever changes ("the server's identity
changed").

### Moving a vault to another backend

A further vault's menu in the tree has **"Move to another backend…"**: to
"A GitHub repository", "A file on this machine" or "A realm on a tsm
server", in any direction. The service writes the file it holds at the new
place first, then the primary names the new place; your other devices
follow at their next sync. The vault keeps its keys and its outer
encryption (adding or removing it is the [Keys](#keys) screen's). The
dialog then says where the old copy is: "Remove the old copy" once you
checked the move, or "Keep it for now" (it holds the vault as it was; `tsm
vaults drop-copy <location>` removes it later). A shared vault takes its
recipients file and the shares waiting in its inbox along; on a tsm server
it gets a new key of its own there, which its recipients file carries to
the members. The primary is not moved this way. The Keys screen and the
Environments columns name where each vault lives: file, GitHub or tsm
server.

### Development vaults

A development vault holds the secrets of a development setup: a local
database's password, a test account's token. On a developer's machine some
of the app's checks get in the way: every edit in a project folder asks
again, and a test runner starts programs with `PYTHONPATH` or
`NODE_OPTIONS`. A development vault relaxes the checks you choose, for its
own secrets only:

- "Serve programs started with injection variables (LD_PRELOAD,
  PYTHONPATH, NODE_OPTIONS, ...)" (on by default);
- "Pin the program file only, not the other files of its folder" (on by
  default);
- "Do not pin lasting answers unless you pin them";
- "Do not pin the command tsm run starts";
- "Let prompts wait 10 minutes, without rate limits";
- "Preselect "Always for this folder" in the prompt".

Choose them when you create the vault, and later with **"Development
checks…"** in the vault's menu in the tree. A program asking for a
development secret together with any other secret is checked strictly, and
the prompt says which checks are relaxed ("Development secrets, checked
less strictly: …"). A machine without a desktop session (a server) serves a
development vault only when Settings › This machine names it among the
served vaults. Keep in a development vault only what a development machine
may lose: another program of yours can reach it more easily.

The relaxed checks apply only on a device whose **security profile** allows
them: `dev-workstation` (a developer's desktop or laptop) or `dev-server`
(a development or test server). On a `production` device, the default, a
development vault gets every check. Set a device's profile on the
[Pairing](#pairing-another-device) screen ("Security profile…").

**To add an existing vault:** "New vault…", then "Add an existing vault".
The dialog lists the vault files it finds in the repositories and folders
of your vaults that no vault is listed at, and the vaults removed with their
keys kept; or type the location: `owner/repository/path/vault.kdbx` on
GitHub, or the path of a file on this disk. Give the name, and for a vault
whose keys were not kept its master password (and its key file, and for a
`.kdbx.tsmx` file its repository key); for a repository other than the
primary's, a GitHub token unless this machine's keychain has one. "Add"
opens the file with the keys before it is listed: wrong keys are said, and
nothing changes.

### The entry editor

An entry is a "Login", an "API token", a "Secure note", an "SSH key", a
"Certificate", a "PGP key", an "Environment profile" (see
[Environment profiles](#environment-profiles)) or a "Configuration" (see
[Configuration entries](#configuration-entries)); the type list at the
top of the editor changes it. The editor holds:

- "Title", then the section "Sign-in" ("User name", "Password"); "Token"
  for an API token, "Secret" for a secure note, "Passphrase" for a key or
  certificate;
- the password generator (the dice button, "Generate a password"): the
  length, "Lower case (a–z)", "Upper case (A–Z)", "Digits (0–9)",
  "Symbols", "Leave out look-alikes", and the strength in bits; "Use" puts
  it in the field;
- "URLs" ("Add a URL");
- "One-time code (TOTP)": an `otpauth://` URI, a base32 or a hex secret,
  or "Read a QR code…" (see
  [Setting up a one-time code](#setting-up-a-one-time-code));
  the current code is shown with its countdown, with "Copy the code";
- "Notes";
- "Custom fields" ("Add a field"; each field can be protected);
- "Tags and expiry": tags separated by commas, and "Expires" with a date;
- "Attachments": each with its name and size. A picture or a text file
  opens with "Show" or a click on its row (see [Looking at an
  attachment](#looking-at-an-attachment)); "Save as…" writes a copy where
  you choose; "Remove" takes it out. "Attach a file" and "Remove" are saved
  at once, without "Save". A save over 1 MiB (a vault with large
  attachments) shows a bar below "Save" with how much of the vault's file
  has been sent ("Saving primary: 12.0 of 53.4 MB sent"), then "Sent 53.4
  MB; the service is writing primary…";
- "How clients name it": the "Path" and the "Key (tsm.key)", the name a
  program asks for (lower-case dotted names, for example
  `telegram.bot_token`, unique in the vault);
- "Derive short-lived credentials" (an API token or a login; see
  [Short-lived credentials](#short-lived-credentials));
- "Overlays…" (see [System secrets](#system-secrets));
- "History": earlier versions, each with "Restore".

![The password generator](images/generator-dialog-light.png)

#### Short-lived credentials

A long-lived cloud key can stay in the vault while programs get only
credentials made from it that expire by themselves. In an **API token**
entry, the section "Derive short-lived credentials" chooses:

- **"AWS: temporary keys from STS"**: "User name" is the access key id,
  "Token" the secret access key. "Role ARN" names the role programs get
  (without one, a session token of the same user), with "External id",
  "Lifetime in seconds" (900 to 43200, one hour when empty) and "STS
  region". `tsm aws-credentials` then prints the temporary keys.
- **"GitHub App: installation tokens"**: "App id", "Installation id", and
  the App's private key ("Choose the private key…", the `.pem` file GitHub
  gave you; kept as the attachment `github-app.pem`). "Repositories" and
  "Permissions" (`contents:read, metadata:read`) narrow the token.

**"Test"** saves the entry, has the service make one credential now and
says how long it is valid, or why it failed; the credential itself is
never shown. For git, a **login** for github.com names the App entry in
its "Source" field; git then gets an App token with the user name
`x-access-token`.

"Development only: serve the key itself…" lets a development device read
the stored key from a development vault when a program names a field; on
every other device and vault the key is never served.

#### Setting up a one-time code

When you switch on two-factor sign-in at a site, it shows a QR code and,
usually beside it, the secret as text (the "setup key"). The entry takes
either.

**To set up a one-time code from the QR code:**

1. In the entry's "One-time code (TOTP)" section, choose **"Read a QR
   code…"**.
2. Choose where the code is:
   - **"From the screen…"**: the system's own picker opens; pick the
     browser window (or the display) that shows the code, and allow the
     system's question whether to share it. macOS 14 or later (move the
     pointer over the windows; the one to share is highlighted); Windows
     10 1903 or later (a list of windows and displays); on Linux the
     desktop's screenshot dialog.
   - **"From the clipboard"**: a screenshot of the code you copied (on
     macOS Shift-Control-Command-4, on Windows Windows-Shift-S). On Linux
     it needs `wl-paste` (Wayland) or `xclip` (X11) installed.
   - **"From an image file…"**: a PNG or JPEG of the code.
3. The field fills with the code's `otpauth://` URI and the current code
   shows. Choose "Save".

![Read a QR code](images/entry-readqr-light.png)

The capture is read in memory and overwritten once read; the app writes it
nowhere. On Linux the screenshot dialog writes the picture to a file of its
own, which the app deletes once read. A code exported from Google
Authenticator (`otpauth-migration://`) is read when it holds one account;
export the accounts one at a time.

**To set it up from the setup key:** paste it into the field. A base32
key (letters A–Z and digits 2–7) and a hex key (0–9 and a–f, as some
hardware tokens give it) are both taken; a key that could be either is read
as base32 unless you write `hex:` before it. The secret is saved as base32,
which KeePass, KeePassXC and the phone read.

**With the phone:** the mobile app reads the code with the camera
([mobile user guide](../../tom_secrets_mobile/doc/user_guide.md)), and the
entry is the same on every device.

Entries made in KeePass with its secret in hex, as text or in base64
(`TimeOtp-Secret-Hex`, `TimeOtp-Secret`, `TimeOtp-Secret-Base64`) show
their codes too; saving one writes the base32 form.

"Save" (Cmd/Ctrl+S) writes the entry; "Discard" drops your edits.

Protected values are masked. "Reveal for 30 seconds" shows one; "Copy"
copies it to the clipboard, which is cleared after 30 seconds. On macOS
and Windows the copy is marked so that clipboard managers, the Windows
clipboard history (Win+V) and the cloud clipboard leave it out; on Linux
a clipboard manager may record it.

A masked field takes a paste (Cmd/Ctrl+V, or Paste in its context menu)
and stays masked; select all first to replace what is there. Its value
cannot be copied or cut out of it while masked: only "Copy" takes it, so
the clipboard is always cleared. Revealed, the field copies like any
text field.

When the entry changed elsewhere while you edit, the editor says so; your
unsaved edits are saved over it field by field, or "Discard my edits".

#### Looking at an attachment

![An attachment shown in the app](images/entry-attachment-light.png)

An attachment that is a picture or a text file is shown in the app: choose
"Show" (the eye) on its row, or click the row. The icon on the row tells
the kind: a picture, a text page, or a clip for anything else.

- **Pictures:** PNG, JPEG, GIF, WebP and BMP. The kind is read from the
  file's bytes, not its name, so a renamed picture is still shown. Scroll or
  pinch to zoom (up to eight times) and drag to move. A picture that cannot
  be decoded says "This picture cannot be shown."
- **Text:** any UTF-8 text without control characters: `.txt`, `.csv`,
  `.md`, a PEM or OpenSSH key, an `.ovpn` profile, a configuration file. It
  is shown in a monospaced font and can be selected and copied. Only the
  first 2 MiB are shown; a longer file says so ("save the file to see it
  all").
- **Anything else** (a PDF, an archive, a `.p12` bundle) has no "Show":
  use "Save as…".

The viewer shows the attachment from memory only. It never writes a file:
nothing goes to the downloads folder, a temporary folder or anywhere else
on the disk, and the decoded picture is dropped when the viewer closes.
"Close" (the ×) or Escape closes it. A private key shown this way is on the
screen in plain text; Settings › This app › "Keep the window out of
screenshots and screen sharing" keeps it out of captures (not on Linux).
The viewer also opens in read-only entries, the app's own included.

### SSH keys

![An SSH key entry](images/entry-sshkey-light.png)

An "SSH key" entry holds a private key as its attachment, with a
`KeeAgent.settings` attachment beside it, so KeePassXC's SSH agent finds the
key in the same file. Its "SSH key" section shows the key's type and bits,
the attachment's name, the fingerprint (`SHA256:…`) and the public key
(the `authorized_keys` line, with "Copy the public key"). The section offers:

- "Generate an Ed25519 key": the key to use by default, written as
  `id_ed25519` and commented with the entry's title;
- "RSA 4096 (for a tool that needs RSA)": an RSA key of 4096 bits, written
  as `id_rsa`;
- "Choose a key file…": a private key file you have (OpenSSH, PEM or
  PKCS#8); a file without a private key is refused.

A key already there is replaced only after you confirm; the old key stays in
the entry's history. The "Passphrase" field holds the key's passphrase,
needed only when the key file is encrypted. An encrypted OpenSSH key still
shows its public key; an encrypted PEM key hides it (`ssh-keygen -y -f
<file>` prints it with the passphrase).

Vaults from before SSH keys had their own type kept such keys as secure
notes. When the app loads a vault it can write, it turns every note (or
KeePassXC entry) whose attachment is a private key into an "SSH key" entry
and saves the vault; the note as it was stays in the entry's history.

### Certificates and PGP keys

![A certificate entry](images/entry-certificate-light.png)

A "Certificate" entry holds an X.509 certificate: the certificate (with its
chain) as the attachment `certificate.pem`, its private key as
`private-key.pem`, or both together as a PKCS#12 bundle
`certificate.p12`; the "Passphrase" field holds the key's passphrase when
it has one. Its "Certificate" section shows the subject, the key (e.g.
`ECDSA P-384`), the issuer or "self-signed", the validity (red within 30
days of its end), the other names and the SHA-256 fingerprint, and offers:

- "Generate a certificate…": a common name (the entry's title to start
  with), other names, the days it is valid, and "RSA 4096 (for a tool that
  needs RSA)"; otherwise the key is ECDSA on P-384. The certificate is
  self-signed; "Copy the request for a CA" then copies its certificate
  signing request, for a CA to sign.
- "Choose a certificate file…": a PEM file (certificate, chain and private
  key), or a PKCS#12 bundle, whose passphrase you are asked for. A file
  without a certificate is refused. A bundle's validity is not read: set
  its expiry by hand.
- "Copy the certificate": the public certificate, to hand on.

![A PGP key entry](images/entry-pgpkey-light.png)

A "PGP key" entry holds an OpenPGP key: the secret key as
`private-key.asc`, the public key as `public-key.asc`, the secret key's
passphrase in "Passphrase of the secret key". Its "PGP key" section shows
the user ids, the key, whether it is a secret key or someone's public key,
when it was made and when it expires, and the fingerprint, and offers:

- "Generate a key…": the user id (`Name <mail>`; the title and a mail
  address in the user name to start with), the years until it expires (0:
  never) and "RSA 4096 (for a tool that needs RSA)"; otherwise ECDSA on
  P-384 with an ECDH subkey. The secret key is locked with a generated
  passphrase, kept in the entry.
- "Choose a key file…": an armoured secret key (its passphrase asked) or
  someone's public key.
- "Copy the public key".

For both, a key there is replaced only after you confirm; the old one stays
in the entry's history. Generating again is how such a key is rotated. The
entry's expiry is set from the certificate's end or the PGP key's own
expiry, and the key appears on the Keys screen with a reminder from 30 days
before. A short key (RSA below 3072 bits, a curve below 256 bits) is kept
and served, and Health lists it.

A program gets the key material as a file: `tsm run --file
TLS_KEY=vault/Certs/Web -- ./server` writes the certificate's private key
(a PGP key's secret key) to a temporary file only you can read, puts its
path in `TLS_KEY`, and deletes it when the command ends (the `tsm` user
guide has the details).

### The ssh-agent

The secrets service is an ssh-agent: `ssh`, `git`, `scp` and `rsync` sign
with the vaults' SSH keys through it, and no private key file is needed on
the machine. Switch on "ssh uses the ssh-agent" under Settings ›
Integrations (or run `tsm integrations install ssh`): it writes
`IdentityAgent` with the agent's socket into `~/.ssh/config`, for every host
(`Host *`) or the host patterns you give. By hand, `tsm status` names the
socket (`agent`; on Linux and macOS `agent.sock` in the service's runtime
directory, on Windows the pipe `\\.\pipe\tsm-ssh-agent`):
`export SSH_AUTH_SOCK=<the agent socket>`, or `IdentityAgent` in
`~/.ssh/config`, where on Windows every backslash is doubled
(`IdentityAgent \\\\.\\pipe\\tsm-ssh-agent`): ssh's config reader takes a
backslash as an escape.

The "SSH key" section says whether the agent serves the key ("Served by the
ssh-agent."), and if not, why: for example the key is encrypted and its
passphrase is empty, or KeePassXC's agent settings do not allow it. "Confirm
every signature the agent makes with it" asks you each time the key signs
(KeePassXC's "require confirmation", which it reads too). A vault's menu in
the tree has "Confirm every SSH signature" for all its keys.

The first time a program signs with a key, the approval prompt asks you
(see [Approvals](#approvals)). While the service is locked, a signature waits
for you to unlock it.

### git's credentials

With "git asks Tom Secrets Manager for credentials" switched on under
Settings › Integrations (or `tsm integrations install git`), git asks the
vaults for the password or token of the host it talks to: the login whose
URL has that host. The first time, **"A tool asks for a login"** lists the
logins of the host: pick one, then "This time", "Always this login" (git
gets it from then on without asking), "Always, confirm each use" (git gets
that login, but every use asks you with one click) or "None". "Always" holds
for git as the program that started it started it: git run from your
terminal, not git run by an editor or a script, which asks on its own. When
git saw a new
password work, it is offered to the app as a proposal (see
[Proposals](#proposals)); a password the vaults hold already is not.

### AWS, Docker and kubectl

- **AWS:** keep an AWS key in an API token entry: the access key id in
  User name, the secret access key in Password, for temporary credentials
  the session token in a field `SessionToken`, and the expiry in Expires.
  Under Settings › Integrations, name a profile (`default` for the default
  one) and the reference of its entry and choose "Add": the profile's
  `credential_process` in `~/.aws/config` runs `tsm aws-credentials`, and
  every AWS tool of that profile takes its keys from the vaults. The first
  read asks for an approval like any program's.
- **Docker:** name a registry (`ghcr.io`, `registry.example:5000`) and
  choose "Add", or tick "For every registry": Docker asks
  `docker-credential-tsm` for the registry's login, a login entry whose URL
  has the registry's host. The first time, "A tool asks for a login" lists
  them, as for git. `docker login` offers a new credential as a proposal.
- **kubectl:** a kubeconfig user runs `tsm kube-credential <reference>` as
  its exec plugin (the tsm user guide shows the lines): a token entry gives
  its Password, a certificate entry its certificate and key. The app does
  not write the kubeconfig.

## System secrets

System secrets are the secrets programs ask for: API tokens, database
passwords, keys. A program names one by its key (`tsm.key`) or its path.

### The vault-aware view

With "Vault-aware" on, an entry of a system vault shows its key, the
dimensions it is bound in (for example `bound env:prod`) and which clients
read it and when; an entry of a personal or shared vault shows its login,
URL and TOTP.

### The overlay editor

![The overlay editor](images/overlays-editor-light.png)

"Overlays…" in the entry editor opens **"Overlays of"** the entry: a matrix
with the shared entry on top, then for each dimension (host, platform,
environment) one row per value, each with the value it gets and where it
comes from. Choose the field to show with "Field".

- Click a row without a value of its own ("click to give it its own value")
  to create an overlay: a copy of the shared entry for that value, which you
  then edit in place.
- An overlay's menu has "Remove the overlay".
- "Clients name it" shows the reference to copy.

**"Which value does … get?"** answers what a program would receive: type the
qualifiers, for example `[env:prod,host:server1]` (dimensions you leave out
take their default), and choose "Resolve". It shows "1. The request",
"2. The candidates" (each kept with its rank, or dropped with the reason)
and "3. The answer": the shared entry, an overlay, another file, no entry,
or "Ambiguous" when two entries rank equal (the service then refuses the
request).

### Environments

![The Environments screen](images/environments-keys-light.png)

**Environments** puts the keys of every environment's file side by side, one
column per file this machine serves. "Filter keys" narrows the rows and
"Field" chooses the field shown. A cell is edited in place; an empty cell's
"add" creates the entry in that file. Values are masked, with "Reveal for 30
seconds" and "Copy". The divider beside "Key" makes the key column wider or
narrower, as in the vault browser (remembered; a double-click resets it).

Vaults the primary lists but this machine does not serve appear under "Not
served on this machine": "Open" one to edit it here; its saves are written
to its location, and "Close" puts it away again.

Each column names the file's environment and where it lives (file, GitHub
or tsm server).

A file the configuration names that the primary lists no keys for shows
"no keys"; click it to create it as a system vault in its environment. "New
vault…" creates another (see [A new vault](#a-new-vault)).

### Configuration entries

An entry of the type **"Configuration"** holds configuration that is
shared like a secret but is not secret, such as a publisher profile: its
name, reverse-DNS prefix, package scopes, contacts. Create one with the
list's **+** › "New configuration" and add its fields as custom fields;
their values are plain text. Programs read it with no prompt, under their
grant of the vault (`tsm config <entry>`, protocol.md 5.13), so it must
hold no secret: the editor offers no password, one-time code, protected
field or attachment for it, and refuses to save an entry as a
configuration while it still holds one ("A configuration entry holds no
secret: …"). A program never reads any other entry this way.

### Environment profiles

An entry of the type **"Environment profile"** names the environment
variables a command gets, each read from a secret, so one command gives a
program everything it needs: `tsm env <profile> -- <command>`. Create one
with "New environment profile" in the vault browser's "New entry" menu, or
change an entry's type. The editor's section "Environment profile" holds:

- "Description": what the profile is for;
- "Variables": one row each, "Variable" (an environment variable name),
  "Reference" (the secret it is read from; the field suggests the entries
  of the open vaults) and how it reaches the command: "Environment (env)",
  "File (file)", "Pipe (pipe)" or "As the device decides" (a production
  device delivers a system vault's secret by pipe on Linux and macOS, else
  in the environment);
- "Dimensions": the qualifiers a run gives (`host`, `env`, ...), each with
  its "Allowed values" (separated by commas; empty: any), a "Default" and
  "Required" (a run must give it, or the default does);
- "Includes": other profiles whose variables come first; a variable named
  again here replaces theirs.

The red note says why the delivery matters: a value in the environment is
readable by your other programs while the command runs, and every child
inherits it; deliver sensitive values as a file or a pipe. A row that does
not read (a bad name, a name used twice, no reference, a default that is
not an allowed value) is marked at its field and nothing is saved. The
profile's overlays (see [The overlay editor](#the-overlay-editor)) are the
profile per dimension, for example another reference under `env:prod`.

**"Check"** resolves the saved profile under the values you type for its
dimensions, as `tsm env` would, and reads no value: each variable with its
delivery, its reference, the overlay that won (`@env:prod`) and the
included profile it comes from, or what would fail (a required dimension
not given, a value not allowed, includes in a cycle, a variable defined
twice, a reference that does not resolve). Save first: Check reads the
profile as it is saved.

A run with a profile is approved once for the whole profile: the prompt
names the profile, its dimensions and its variables (see [The
prompt](#the-prompt)). "Always" grants it for that profile as it is now,
in that folder, for that command; a changed profile asks again. Clients ›
Grants lists such a grant as "tsm env *profile* (*dimensions*) in
*folder*: *command*", under the kind "tsm env". `tsm env --check` lists
the same plan on the command line.

## Approvals

### The prompt

![A program asks for secrets](images/approval-prompt-light.png)

When a program asks for secrets for the first time, the prompt opens on top
of the window (and a notification "Approve a request" while the window is
closed). Its title names the secret: **"A program asks for
telegram.bot_token"** (with "and 2 more" when it asks for several). A
request of another machine you approve for, waiting there for your answer
over the approval link, names that machine first: **"bigbeast asks for
telegram.bot_token"**, with a line under the title saying your answer goes
to bigbeast. A request waits 3 minutes for an answer by default (Settings
› This machine, "Seconds a request waits for an approval"), time enough to
switch to the machine whose app answers, read and decide. It shows:

- **"Who asks"**: the executable (or the interpreter and script), its
  arguments, its folder, what started it, whether it connected from
  another machine, and **"Purpose"**: why the program says it reads, when
  it names one (`deploy shop to integration (release 1.2.0)`). The purpose
  is the program's own word: decide by the program and the secrets, not by
  it. A program that asks only for **fingerprints** (a keyed hash of each
  value, to tell whether a copy it pushed elsewhere is still the value) is
  named so, with the context ("It asks only for a fingerprint of each value
  in deploy:shop/prod: the value stays here."); answer it as you would the
  value, since whoever may read it may learn whether a copy equals it;
- **"Which secrets"**: the references and the entries they resolve to;
- **"Your answer"**: "Once", "Always", "Always, confirm each use" (the
  program is remembered, but every use asks you with one click: "Allow this
  use" or "Refuse it"), "Always for this folder" (with "Everything below
  this folder") or "Never". A lasting answer also
  "Covers" "This reference", "Store" or "All", and can be pinned: "Only
  while the program file is unchanged (pinned)".

For secrets of a [development vault](#development-vaults) alone, "Who
asks" ends with the checks relaxed ("Development secrets, checked less
strictly: injection variables allowed, …"), and the answer starts from
them: "Always for this folder" chosen, or no pin, when the vault says so.

![A program asks for development secrets](images/approval-development-light.png)

**When `tsm` asks.** `tsm run` and `tsm get` hand the values to another
program, and the prompt names it: **"Starts"** the program `tsm run`
starts, or **"Started by"** (and **"Which runs"**, its script) the program
that called `tsm get`. A lasting answer holds only for that program: `tsm
run` in that folder starting that command with those arguments, `tsm get`
called by that program as it was started. "Always for this folder" is not
offered. For `tsm get` the prompt shows the **"Chain"** that called it:
who started the caller, the caller, `tsm get`, for example `/usr/bin/bash
→ /home/demo/bot.py → tsm get`. The same script started another way is
another chain and so another grant: run directly over SSH, who started it
cannot be read and the chain begins with "(not readable)"; run inside
`bash -c "…"`, it begins with bash. So a second prompt for the same script
is expected when it is started another way; Clients › Grants shows each
grant under its chain ("tsm get: (not readable) → /home/demo/bot.py → tsm
get").

When `tsm env` runs an environment profile, the prompt also names the
**"Profile"** and its **"Dimensions"**, and lists the variables of the
profile among the secrets; a lasting answer holds for that profile as it
is now.

When `tsm` could not name the program, only "Once" and "Never" are
offered, and the prompt says why: over SSH (`ssh bigbeast tsm get …`),
`tsm`'s caller is the SSH server, which cannot be read, and a lasting answer
always names who receives the values. To approve it lastingly, call `tsm
get` from a script (the script is named) or start the program with `tsm
run` (the command is named).

**"A program asks to create the secret *entry*"** comes from a program
that has Tom Secrets Manager make a new secret (`tsm generate`, or a
deployment tool through its client library): a password, random bytes, a
key pair, an SSH, PGP or Android signing key, a self-signed certificate.
**"A new secret"** names the entry, its **"Kind"**, its **"Dimensions"**
(the overlay it becomes) and its **"Purpose"**; the value is made here and
the program gets only the reference and, for a key pair, its public half.
Answer **"Create it"** or **"Refuse it"**; nothing is remembered, so each
new secret asks again. **"A program asks to replace the value of
*entry*"** gives an existing entry a new value ("Replace it"): the old one
stays in the entry's history, but whatever uses it stops working until it
takes the new one. In a [development vault](#development-vaults), on a
device of a development security profile, a program's grant of the
reference creates it without asking.

**"A tool asks for a login"** comes from git's and Docker's credential
helpers (see [git's credentials](#gits-credentials)). "Who asks" names
the helper (`tsm`), "Started by" the tool that ran it (`git`), and
**"Which was started by"** the program that started that tool, for
example your shell. "Which login for *host*" lists
the logins of the host: pick one, then answer:

- **"This time"**: this request only;
- **"Always this login"**: the tool gets the login picked from then on,
  without asking;
- **"Always, confirm each use"**: the tool is remembered, but every use
  asks you with one click ("Allow this use" or "Refuse it");
- **"None"**: the tool gets nothing.

A lasting answer holds only for the tool as it was started this time. The
prompt says so: "This holds only when /usr/bin/git is started by /bin/zsh;
started by another program, it asks again." So git run from your terminal
does not cover git run by an editor or a script, which asks on its own.
The AWS and kubectl helpers ask with "A program asks for secrets"; it
names who started the tool the same way, and their lasting answers hold
the same way.

![git asks for a login, "Always, confirm each use" chosen](images/approval-helper-light.png)

**"The browser extension asks for logins"** the first time a browser's
extension looks up a site and nothing of yours allows it (the notification
reads "The browser extension on … asks for the logins of …"). "The logins
of *site*" names the "Page", the "Browser" that started the extension's
host, the "Extension" (its family and id) and the site's logins in your
personal and shared vaults. Answer "This time" (the extension may list
them and fill each once in the next ten minutes), "Always in this browser"
or "Never". A lasting answer "Covers" "These logins", "Their vaults" or
"All logins" (preset), and holds for that browser and that extension only:
another browser, or another extension in the same browser, asks on its
own. The preset is the widest answer: "All logins" gives every login of
your personal and shared vaults to that browser and extension with one
click, so you approve each browser once rather than each site. For a
browser you trust less, choose "These logins" before "Always in this
browser". System vaults are never given to a browser. Only the published
extension asks at all (see [Browsers and the browser
extension](#browsers-and-the-browser-extension)).

![The browser extension asks for the logins of a site](images/approval-browser-light.png)

The same prompt asks for a site's passkeys ("The browser extension asks
for passkeys"). **"Save a passkey for *site*?"** asks when a site creates
a passkey through the extension: it names the site, the user and the page.
"Save in Tom Secrets Manager" saves it, "Not now" lets the browser offer
its own. It says where the passkey goes: into the vault that holds a login
of the site; when none does and more than one vault may take it, the
prompt lists them and "Save in Tom Secrets Manager" waits until you choose
one (nothing is chosen for you); with one vault, it goes there.

**To answer a program:**

1. Read "Who asks" and "Which secrets".
2. Choose the answer: "Once", "Always", "Always for this folder" or "Never",
   and for a lasting one what it "Covers".
3. Choose "Allow" (or "Refuse" for Never); "Later" leaves the request
   waiting under Clients.

What protects you here: the service measures who asks from the operating
system (the program file, its arguments, its folder and the programs that
started it), not from what the program says about itself. A lasting answer
becomes a grant that the service signs (Ed25519 and ML-DSA-65) and keeps
in the primary vault, so a grant cannot be added by editing the vault
file. A grant unused for a year ends, and a grant you revoked stays
revoked on this machine whatever a vault file says. "Only while the
program file is unchanged (pinned)" also ties the grant to the program
file's content. For a program signed by a developer (on macOS a Developer
ID or another valid code signature, not one signed ad hoc; on Windows a
valid Authenticode signature whose chain Windows trusts), the prompt
also offers **"Any build signed by `<team>`"**: the grant then holds for
every build that signer signs, the signature checked by the service at
each request, and a build signed by anyone else asks again. For a program
in a Kubernetes pod whose image the node service found signed with
Sigstore, it offers **"Any image signed by `<identity>`"**: the grant
holds for every image that identity signs, and an image signed by anyone
else, or by no one, is refused without asking.

The flows document draws the
[whole exchange](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/flows.md#a-clients-get).
A program that asked for a client token gets one with an "Always" answer and
is known by it from then on. "Only when started by …" makes a lasting answer
hold only while the program is started by the same parent (for example the
`ssh` that `git` starts).

On Linux a program a systemd unit started shows its "systemd unit" (for
example `deploy.service`), and a lasting answer offers "Only when started
by deploy.service", ticked: the grant then holds only while the program runs
in that unit, and the same program started by hand or by another program is
refused without asking. Untick it for a program you also start yourself.
Root can move a process into a unit; your other programs cannot.

A program in a Kubernetes pod (a node service, see the secrets manager's
Kubernetes guide) shows its pod, its service account and its image instead
of a file to pin. A lasting answer names the pod's service account and
offers "Only for this image (sha256:…)", ticked: the grant then holds only
for that image digest, and the same service account running another image
is refused without asking. "Only for this program in the pod" narrows it
to the program measured.

![Save a passkey for a site?](images/approval-passkey-light.png)

**An SSH signature** (the ssh-agent) opens "A program wants to use an SSH
key": "Which SSH key, for what" names the key and its fingerprint, "For
host" the server (its names from your `known_hosts`, and its host key), and
the "Purpose": "to log in", "to sign a git commit or tag" or "to sign". A
lasting answer "Covers" "This key", "Its vault's keys" or "All keys", and
"Only for this host" (on by default) keeps it to that server.

**"Confirm an SSH signature"** asks about one signature only, answered
"Allow this signature" or "Refuse it": for a key (or vault) that confirms
every signature, and for a signature asked over a forwarded agent (`ssh -A`,
a program on another machine using your key). A forwarded agent gets a key
only with a grant that allows forwarding for that key and host, made under
Clients › Pre-approve; without one it is refused without asking.

### The Clients screen

![The Clients screen with an approval waiting](images/clients-approvals-light.png)

Its tabs:

- **"Approvals"**: the requests waiting; "Answer…" opens the prompt.
- **"Alerts"**: unusual use on your other devices (see
  [Alerts on unusual use](#alerts-on-unusual-use) below).
- **"Waiting on a server"**: the requests waiting on your servers, read
  through the vault (see below).
- **"Grants"**: every grant of every host, to review and take back
  approvals (see [Grants](#grants) below).
- **"Pre-approve"**: "Pre-approve a client for a host" before it asks:
  the "Host", "Who" (an executable, an executable started by a parent, a
  script with its interpreter, a folder or an interpreter, by path), the
  "Secret" (a reference such as `telegram.bot_token`, `store <name>`, or
  `all`), "Allow", "Allow, confirm each use" or "Never", and pinning;
  "Add the grant". It applies once
  that host reads the vault again. "For the ssh-agent (SSH keys)" makes it a
  grant for the agent: the "Keys" (a key entry's reference, `store <name>`
  or `all`), "Only for these hosts" (their host key fingerprints, as
  `ssh-keygen -lf` prints them) and "Also over a forwarded agent", which
  needs one key and its hosts; every forwarded signature is still
  confirmed.
- **"Approval code"**: see below.
- **"Audit log"**: who read what and with which outcome, filtered by time
  ("Last 1 h" to "Last 30 days"), host, outcome, client and reference. An
  SSH signature names its key, the host and whether it was forwarded; a
  read whose program named a purpose shows it after the outcome. The
  first list chooses whose audit: **"This device"**, or a device this one
  approves for, whose audit it shipped here (below). "Export as JSON"
  saves the records shown.

#### The audit of your other devices

Every device sends its audit to the devices that approve for it, so that
someone who breaks into it cannot erase what happened before: over the
approval link within a minute, or through the vault repository every five
minutes when no approver is connected. Each record is chained to the one
before and signed by the device, so a removed or changed record shows.

Choose the device in the Audit log's first list to see its records. The
line above them says which records are here and up to which one they are
signed. **"Verify the audit of …"** checks the whole chain again and says
whether it is whole, or where it was changed or cut.

A device whose audit has not come for more than 24 hours (7 days for a
device on a development profile), was changed or cut, or carries records
without a signature is shown red on the Pairing screen, with what is
wrong, and you get a notification. A device that is switched off for a
few days shows the same: look at it before you assume an attack.

#### The audit of your vaults on a tsm server

When your vaults are on a tsm server and this device is an admin of your
account there (the device that created the account is), the server sends
it the record of everything done with them: every time a device asked for
a vault's newest version, fetched it, wrote it, was added to a vault or
taken off it, or was refused, with the device, the vault, its version, the
time and the address it came from. The records are chained and signed by
the server, and this device checks each batch against the server's key
you compared when you added the server; a batch that does not check is
not taken and you are told ("The server's records do not check").

Choose the server's account in the Audit log's first list ("… (server
vaults)") to see them: the device as the client, the address, the vault
and version, and what happened. The line above them says how many records
came and when the last one did.

The account's tenant key service (keys a program of another product, Tom
UAM, uses with an identity you trust) records there too: each use and
refusal as `key_wrap`, `key_unwrap`, `key_status`, ..., `key_refused` with
the principal as the client, the key and version, and the program's
request id (`request …`), so you match it to that program's own log; each
change you made (`key_admin_…`) with your device. You trust identities,
grant operations, and disable, enable, rotate or delete keys on the
**Servers** screen ([Tenant keys](#tenant-keys)), or with `tsm
tenant-keys`.

The server also tells your devices of a change at once: another device's
save reaches this one within a second, and a device you take off a vault's
device list is cut off at once. A vault kept in a GitHub repository that
the server adopted, made server-only, that someone writes to directly
anyway (a device still holding a GitHub token) is reported to every admin
device of the account: you get a notification, and `tsm status` names it.
Revoke that device's GitHub access.

#### Alerts on unusual use

From the audit your other devices send it, the app watches for use that
may mean a device or a program was taken over, and tells you with a
notification and an entry under **Clients › Alerts**:

- **A secret served for the first time**: a device gave a secret to a
  program that never received it before under that grant, without you
  answering a prompt for it, for example "bigbeast served `fleet/Db/main`
  to `/usr/bin/python3 deploy.py` for the first time (store grant)." The
  first uses of one device within a minute come as one alert.
- **Unusually many secrets read**: a program read more than 20 different
  secrets in 10 minutes, or in an hour more than 3 times what it usually
  reads in an hour (at least 10).
- **A program refused again and again**: 5 refusals in 10 minutes.

For your vaults on a tsm server, from the records the server sends:

- **A revoked device tried again**: a device that was taken off the
  account's device lists (or that read the vaults before) is refused as
  not listed, for example after you declared it compromised.
- **A vault fetched by a device for the first time**: the first fetches of
  one minute come as one alert.
- **Unusually many vaults read**: a device fetched more than 20 different
  vaults in 10 minutes.
- **A device refused again and again**: 5 refusals in 10 minutes.

These have no "Revoke this grant" or "This device was compromised…": take
the device off the account's device lists to revoke it.

Each alert shows the audit records behind it ("The audit records behind
it") and three answers:

- **"Revoke this grant"**: the grant that served it is revoked; the
  program asks again at its next request.
- **"This device was compromised…"**: the same as on the Pairing screen
  (see [Pairing another device](#pairing-another-device)).
- **"Expected"**: it was you. The program's first use of that secret is
  not alerted again, and for 7 days it may read as many secrets as it did
  then.

With several realms, the app watches every unlocked realm: each alert
carries its realm's chip and is answered in that realm ("This device was
compromised…" declares it there). The answers of the default realm are
kept where `tsm alerts` reads them; a further realm's beside them.

"Show the alerts already answered" lists those too, with your answer. On a
device of a development profile, the secrets of your development vaults
raise no first-use alert and may be read 5 times as often; every other
secret keeps the normal rules. Settings › This machine › "Alerts on
unusual use" makes the rules stricter (a first-use alert for development
secrets too, lower limits), never looser. The alerts are computed here,
not on the other device, so a device someone broke into cannot hide them
without its audit falling behind, which shows on the Pairing screen. A
device you paired just now is watched from then on; what it recorded
before raises nothing.

### Grants

![The grants, filtered by kind, grouped by device, three picked](images/clients-grants-light.png)

**"Grants"** (under Clients) lists the grants of every host: what each
covers, the device it holds on, its kind, when it was last used and when it
ends. Over time many accumulate; this is where you find and take them back.

- **The filters** are chips above the list; every chip set must hold:
  **"Device"** (one or several), **"Label"** (the labels you gave your
  devices), **"Address range…"** (the devices with an address in a range
  such as `10.8.0.0/24`: a data centre, the VPN; each device writes its
  own addresses at every sync), **"Kind"** (tsm run, tsm env, tsm get,
  Helper, Browser, Program, Script, Folder, Interpreter, Client token,
  ssh-agent),
  **"Decision"**, **"Store"**, **"Program…"** (a path or the start of one),
  **"Unused for 6 months"**, **"Never used"**, **"Ending within 30
  days"**, **"Pinned"** and **"Pin no longer matches"** (the program
  changed since its pin). The search field finds a program, secret, host
  or id. "Clear filters" shows everything again.
- **"Group by"** groups the list by program, device, kind or store.
- **Pick** grants with their boxes, or all shown with the box at the top.
  Then:
  - **"Revoke *n* grants"** asks once, naming every grant, and revokes
    them in one change of the primary vault; each host takes it at once
    over its approval link, else at its next refresh;
  - **"Confirm each use"** keeps the program but asks you at every use;
  - **"Renew for a year"** and **"End in 30 days"** move when they end;
  - **"Approve the next version…"** (one pinned grant picked): type the
    next build's pinned state, as `tsm release sign` or `sha256sum`
    gives it, or a pod's next image digest. The first request of that
    version is served without asking you, and it becomes the grant's
    pin. A grant of this machine is kept here, a server's or a server
    group's in its key file; another machine keeps its own pins, so do it
    there;
  - **"Export JSON"** saves them as a file.

  A grant is changed (not revoked) only on this machine and the hosts this
  device approves for; the others stay as they are, and the notice says so.
- **"Revoke"** on a line revokes that grant alone, after the same question.

![Revoking three grants](images/clients-grants-revoke-light.png)

When grants have not been used for six months, a line above the tabs says
so ("3 grants unused for 6 months"): **"Review"** opens Grants with them
selected by the filter, **"Not now"** hides it until the app starts again.

![The reminder of grants unused for six months](images/clients-grants-stale-light.png)

The same list for one machine is that machine's **"Grants"** on the
[Pairing](#pairing-another-device) screen. On the command line, `tsm
grants` takes the same filters.

### Release keys

**"Release keys"** (under Clients) lets a program's new builds keep their
grants without asking you. The program's pipeline keeps a release key and
signs a statement for each build (`tsm release keygen`, `tsm release
sign`). You register the key here, and the hosts carry a pinned grant to
the build a statement names. An image release does the same for a pod's
grant pinned to an image digest.

- **"Add a release key…"**: the group (`group:web-api`) or the host
  (`bigbeast`) it counts for, the pipeline's public half (paste it, or
  **"Read it from a file…"**), the programs it may speak for (path
  patterns, or image repositories) and how many days it counts. A
  server's key goes into its key file, any other host's into the
  primary vault.
- **Remove** a key: its statements stop counting at the hosts' next
  refresh.
- Below: the statements published from this device and those the hosts
  took, from their audit, for the last 90 days. Publish a statement with
  `tsm release publish`.

A new build carried this way is a first use: Clients › Alerts names the
release that carried it. The records (`release`, `next_version`) are in
the audit log too.

### Approval codes

![Answering an approval code](images/approval-code-light.png)

A program waiting on a machine where no app is attached (a server, a
terminal session) shows a ten-character **approval code**. On your desktop,
under Clients › "Approval code": give the "Host that shows the code", the
"Approval code" and your answer, and "Make the token". Type the token on
that machine:

```text
tsm approve <token>
```

A lasting answer also needs who asks and the secret, as that machine shows
them (`tsm approvals`). The code is valid for a few minutes (see
[Settings](#settings)).

### Waiting on a server

![The requests waiting on a server](images/clients-watch-light.png)

A server your desktop cannot reach (another network, behind a firewall)
publishes the requests that wait on it beside the primary vault, signed
with its own key and readable only by the devices that approve for it.
Under Clients › "Waiting on a server", switch on "Watch my servers (every
15 seconds)": the app then lists each server's requests, grouped by
program, with its SHA-256, who started it, the secrets it asks for and
its code. A new
request adds to the Clients badge and, while the window is closed, shows a
notification. "Answer…" offers "Once", "Always", "Always, confirm each
use", "Always for a folder" (with the folder) and "Never"; a lasting answer
covers "This secret" unless you choose "Its whole vault" or "Every secret",
and is pinned to the program unless you switch that off. The server takes
the answer from the vault within 20 seconds and its program goes on;
nothing is typed there.

To approve a server's whole start this way, give its requests time first
on the server (`tsm settings set codeTimeoutSeconds=900`, 15 minutes),
switch the watch on, start the server's programs and answer each request
as it appears. The watch stays on across starts of the app until you
switch it off.

## Importing

Open **Import** (also offered at the end of the First run wizard). It reads:

- **1Password 8**: File › Export, as 1PUX (recommended) or CSV.
- **Enpass**: File › Export, as JSON (recommended) or CSV, one vault per
  file; name the Enpass vault the file holds.
- **Bitwarden**: Tools › Export vault, as JSON, or as "JSON (Encrypted)"
  with "Password protected", whose password the screen asks for ("The
  password this export was protected with", then "Open"). The
  "Account restricted" kind is encrypted with your Bitwarden account's key
  and only Bitwarden reads it: export again as one of the others. Folders
  become groups, cards go into `Credit Cards` and identities into
  `Identities` (their fields as custom fields), SSH keys become SSH key
  entries; passkeys are named as not imported.
- **Chrome, Edge, Firefox, Safari**: the browser's password manager ›
  Export passwords (CSV). Firefox has no titles, so the site is the title.
- **KeePass, KeePassXC** and every other tool writing KDBX: the KDBX file
  itself (see [A KeePass file](#a-keepass-file)).

![The Import screen with its preview](images/import-preview-light.png)

Keep an export outside every repository: it holds every password in
plaintext.

1. **"The export"**: "Choose the export…". The format comes from the file
   extension and, where several fit (a JSON, a CSV), from what the file
   holds; the chips show it and let you choose another.
2. **"Where each vault goes"**: for each vault of the export, the vault and
   the "Group (a/b/c)" it goes to; "Into a new vault…" creates the vault
   first (see [A new vault](#a-new-vault)). Tick "Import the archived items
   too (into an Archive group)" if you want them.
3. **"Preview"** shows, under "3. Preview (nothing written yet)", what
   would happen: the counts (added; updated; imported as conflicts;
   unchanged, skipped; no longer in the export, kept; left out (archived);
   not imported; passkeys kept in their logins), "What the format loses",
   the "Largest attachments" and every item. **"Import"** writes it and
   shows "3. Report". An import over 1 MiB shows a bar with how much of the
   vault's file has been sent to the service, then that the service is
   writing it.

Importing the same export again updates what changed and skips the rest; a
CSV row is recognised by its title, address and user name, whichever app
wrote the CSV. Afterwards, "Delete the export".

**How imported fields are labelled.** Each field of an item becomes a
custom field under the label it has in the export, without the section it
was under (1Password's and Enpass's section titles are only headings). A
label used twice in one item gets a number: `PIN`, `PIN (2)`. A field
whose label is one of KeePass's standard fields (`Title`, `UserName`,
`Password`, `URL`, `Notes`) gets the item's category after it, for example
`Password (Credit Cards)`, so it never replaces the entry's own field. A
field named like the app's own fields (`tsm.…`, `KPEX_PASSKEY_…`) gets
`(imported)` in front of it. An item's further addresses go into
`KP2A_URL_1`, `KP2A_URL_2`, …, which KeePassXC and KeePass2Android read as
more URLs. A passkey an Enpass export holds is kept in its login, as
KeePassXC keeps passkeys, and offered like the passkeys the app makes.

### A KeePass file

For a `.kdbx` file the screen asks for its master password (and "Key
file…" when it has one), and how to bring it in:

- **"As a group"**: its groups and entries are copied into a new group of
  the vault chosen (named after the file; another name can be typed), each
  entry with its history and attachments.
- **"Merged (a copy of this vault)"**: for a copy of the same vault edited
  elsewhere, for example in KeePassXC or an older backup. It is merged entry
  by entry like two machines' edits: what only one side holds is kept, an
  entry changed on both sides keeps the newer state with the other in its
  history and shows under [Conflicts](#conflicts). A file of another vault
  is refused: import it as a group.

## Exporting

![The Export dialog](images/export-dialog-light.png)

**To export a vault or a group:**

1. Open its menu (the three dots beside it in the tree).
2. Choose **"Export…"** and the format.
3. For KDBX, give "The copy's master password" (at least 8 characters)
   and "Again"; for CSV and Bitwarden JSON, confirm the plaintext warning.
4. Choose where the file goes.

The formats:

- **KDBX (KeePass)**: a copy under a new master password of its own, for
  KeePass and every tool reading KDBX. The only export that is encrypted.
- **CSV**: one row per entry (title, URL, user name, password, notes, the
  TOTP as an `otpauth://` URI, the group and the tags), for other tools.
- **Bitwarden (JSON)**: Bitwarden's own JSON, so a move to Bitwarden keeps
  the folders, the item types and the custom fields.

CSV and Bitwarden JSON are shown with a warning first: the file holds every
password in plaintext. Save it where nothing syncs or backs it up, and
delete it once imported. After the export the dialog names what the format
did not carry (for example attachments, expiry dates, tags other than the
favourite). The product's own groups (`.tom-secrets`, the grants) and the
recycle bin are never exported. To move to Enpass, export as CSV.

## Keys

![The Keys screen](images/keys-list-light.png)

**Keys** lists every key with a date, soonest first: the GitHub tokens, the
vaults' key files and repository keys, this device's approver and
approval-link key pairs, and the certificates and PGP keys stored in the
vaults, each with its use, date and time left (a certificate's or PGP
key's "Open the entry" shows it in the vault browser, where a new one is
generated or chosen). The app only
reminds; a key is never rotated by itself. Reminders start some days before
a key is due (see "Rotation ages and reminders" below), then 7 days and 1
day before, and once a day once it is due; a notification comes once a day
while the app runs.

### Signing in with GitHub

![Signing in with GitHub](images/github-signin-light.png)

"GitHub sign-in (this machine)", at the top of Keys, signs the machine in
with your own GitHub App instead of a token pasted per repository; the
service then renews the App's tokens itself (every 8 hours; a sign-in
unused for six months must be renewed with "Sign in again").

1. **Once, for all your devices:** register the App on GitHub ("Register on
   GitHub…" opens the page): "Repository permissions › Contents: Read and
   write", "Enable Device Flow" on, no webhook; install it on the vault
   repositories only. Add "Administration: Read and write" only if the app
   is to create servers' control repositories through the sign-in (it then
   may also rename or delete the repositories it is installed on). Enter
   its client id and "Save": it is kept in the primary vault, so every
   device knows it.
2. **On each device:** "Sign in with GitHub" shows a code (also put on the
   clipboard) and opens github.com/login/device; enter the code there, on
   any device. The section then says "Signed in with the GitHub App as …".
   A headless machine signs in with `tsm login`.

"Use a personal access token instead" signs the machine out; it uses the
tokens pasted for the repositories again. Keep a pasted token on a machine
you may want to cut off alone: revoking the App's authorization on GitHub
signs out every device at once, while a pasted token is deleted for one
device. The Pairing screen shows how each device reaches GitHub, and
"Revoke" says what to do on GitHub for it.

### Renewing a GitHub token

![Renewing a GitHub token](images/token-renewal-light.png)

"Renew…" on a token opens "Renew the GitHub token for" the repository:

1. Choose "Expires in" and "Open GitHub's new-token page": the page opens
   filled in (name, description, owner, expiry, Contents: Read and write).
   GitHub cannot preselect the repository: under Repository access choose
   "Only select repositories" and select it.
2. Paste "The new token" and "Check and save": the service checks that it
   sees the repository and may write to it, and keeps it where the old one
   was.
3. "Open GitHub's token list" and delete the old token.

### Rotating a vault's keys

![Rotating a vault's keys](images/rotate-dialog-light.png)

"Rotate…" (on a vault's key row, or under "Rotate a vault's keys") opens
"Rotate the keys of" the vault:

- "New master password", typed or generated;
- "Key file": "Keep it as it is", "A new key file (replaces the old one, or
  adds one)" or "Remove the key file";
- for a vault with an outer encryption, "New repository key" (every vault of
  the repository under the same key is re-encrypted) and the "Outer
  cipher";
- "Add outer encryption…" or "Remove outer encryption…" moves the vault
  between `.kdbx` and `.kdbx.tsmx` (only on a machine that serves it).

"Rotate" writes the new keys into the primary, then saves the vault under
them, and cuts the GitHub history so no commit keeps the file under the old
keys. Then save copies of the new key file and repository key, and replace
your emergency sheet ("Print the emergency sheet…", "Save it as a PDF…").
After rotating the primary's key file or repository key this way, your
other devices need them: pair them again or copy the keys by hand; until
then they serve the copy they hold, read-only. With several devices, use
the guided
rotation below instead.

If a re-keyed save failed, a banner says the rotation is not finished;
"Finish the rotation" completes it.

### The guided rotation

**"Guided rotation…"** (next to "Rotate…" under "Rotate a vault's keys";
not for a shared vault, whose key rotates with a migration period) rotates
a vault's key file or, for a vault with an outer encryption, its repository
key so that your other devices keep working in between. It runs in three
steps, and the vault's row shows where it is, since when, by which
device, and **which devices do not have the new key yet**:

1. **Prepare:** tick "A new key file" and/or "A new repository key" and
   "Prepare". The new key is written beside the old one into the primary
   vault; nothing is re-encrypted. Each of your devices takes it the next
   time it syncs (for the primary's own keys, into its keychain), and drops
   off the list.
2. **"Switch"** re-keys the vault under the new key. A device that has not
   taken the new key yet keeps reading its copy under the old key, read-only
   ("its key changed on another device"). A repository key rotated alone
   keeps the old key's slot in the file for the migration period, so such a
   device still reads the current file, but writes nothing.
3. **"Finish"** (after 14 days) or **"Finish now"** removes the old key,
   writes the file again under the new key alone and cuts the GitHub
   history. The result lists the devices that never took the new key (pair
   them again) and offers a new emergency sheet.

![A guided rotation prepared, one device still without the new key](images/keys-guided-light.png)

The vault's row reads, for example, "A guided rotation of its key file,
prepared on … by mbp: the devices take the new key at their next sync."
and "Still without the new key: bomber.", or "Every paired device holds
the new key." once all have it. Switch when the list is empty, unless a
device is lost or retired.

Before the switch, **"Cancel"** drops the new key. While a guided rotation
runs, "Rotate…" is not offered for that vault.

On a shared vault's key row, "Rotate…" rotates its key with a migration
period instead (see [Sharing](#sharing)). Your member key has a row too
("Your member key"); its "Rotate…" starts the member key's rotation.

"Due date…" sets when a vault's keys are due.

### This device's key pairs

"Rotate…" on this device's approver or approval-link key opens "Rotate this
device's key pairs": both pairs are replaced together, what the old approver
key signed is signed again, and every paired host is told. The old link key
keeps working for 14 days for the hosts not reached yet.

Some rows show their action as "Not available in this version yet".

### Per-device keys

A vault with outer encryption (`.kdbx.tsmx`) can give every device a key
of its own. "Use per-device keys…" on its row writes it again with a slot
for each of your devices and one for a new recovery key:

- a device you revoke (Pairing) opens nothing written afterwards, and
  your other devices need no new key;
- the recovery key is shown once, on the emergency sheet offered right
  away: print it or save it then, because it is kept nowhere else. On a
  new machine without any of your devices, it is typed where the repository
  key is asked for;
- a device that has no device key yet (one not updated) opens the vault
  once another device writes it after its update, or once you set its key
  by hand from another device
  ([Pairing](#pairing-another-device), "Set its device key…").

**To give a vault per-device keys:**

1. On Keys, under "Rotate a vault's keys", choose "Use per-device keys…"
   on the vault's row.
2. Read what it does in "Use per-device keys for *vault*?" and choose
   "Use per-device keys".
3. The dialog then says that the vault uses per-device keys and names its
   recovery key's id. Choose "Print the emergency sheet…" or "Save it as a
   PDF…" now, then "Close".

![A vault moved to per-device keys, the emergency sheet offered](images/perdevicekeys-done-light.png)

"Back to the shared key…" writes the vault under its repository key alone
again, which every device holds (a device revoked meanwhile holds it too:
rotate the repository key afterwards if one was), and cuts the history of
its GitHub repository.

To lock a lost device out of the primary vault's new versions as well, give
the primary per-device keys too.

### A server vault's mirror on GitHub

A vault on a tsm server can be kept on GitHub as well, so it survives the
server. Its row on the Keys screen has **"Mirror on GitHub…"**: give a
place as `github:owner/repository/path/vault.kdbx` (a repository the
device reaches with its token or its GitHub sign-in), or remove the
mirror. From then on the device that writes a version to the server
pushes the same encrypted file there, one commit without history, so the
repository holds only the newest version. A push GitHub does not take
waits and goes at the next refresh; it never holds up the save. The row
says "mirrored to …".

While the server cannot be reached and the mirror holds a newer version
than the one this device checked last, the vault is shown from the
mirror, read-only: saves wait until the server is back, and a mirror
older than what this device has seen is refused. Once the server answers
again, the vault comes from it as before.

When the server lost the vault, **"Restore the server from the mirror"**
offers two places:

- **Its own server** (a new or emptied server at the same address, under
  its old identity key, put back from its backup): the mirror's newest
  version is written to it as a new version. The server's head log begins
  again from that version, and the app says so: this device checks the
  server's log from there on.
- **Another server**, when the old one and its keys are lost for good:
  give its address, your client and the realm (or paste its key when it
  is reached through a tunnel), read its words and confirm they are the
  ones its owner gave you. The vault is created there with this device
  as your client's admin (the owner creates the client first), its entry
  in your primary names the new server, and its mirror stays. Your other
  devices take the new place at their next sync. A mirror older than the
  version this device has seen is refused, and a shared vault is not
  restored this way (its members' key is not in the mirror).

### The emergency sheet

The emergency sheet is what you need to open your vaults without any of
your devices: with it and your master password, KeePass or another KDBX
tool opens them. It lists your vaults, their repositories or folders,
their formats and outer ciphers, and every key file and repository key as
a QR code with its key id; a vault with per-device keys also has its
recovery key on it. The line for the master password is left blank, for
you to write it by hand: the password is never printed.

The app offers it where keys are made or change: in the First run
wizard's Protection step, after a rotation by hand, at the end of a guided
rotation, and when a vault moves to per-device keys. Each offer has
"Print the emergency sheet…" (where the system can print) and "Save it as
a PDF…".

**To keep it safe:**

1. Print it, or save it as a PDF and print that.
2. Write the master password on it by hand, or keep it apart.
3. Keep it offline, where you keep your other recovery codes, and delete
   a saved PDF once printed.
4. Make a new one after every rotation, since the old sheet's keys no
   longer open the vaults, and destroy the old one then.

A recovery key exists only on the sheet: lost with it, that vault opens
only through your devices.

### Rotation ages and reminders

"Rotation ages and reminders (this machine)" sets the days before a GitHub
token or any other key that reminders start, and the rotation ages of the
key pairs, your member key, the primary's keys and the other vaults' keys.
"Maximum age of a system secret on this machine" shortens the maximum age
of every system vault's secrets here (empty: each vault's own). "Save"
keeps them.

**System secrets past their age.** Every entry of a system vault has a
maximum age: 365 days from its secret's last change unless the vault (its
menu, "Maximum age of its secrets…") or the entry (the entry editor's
"Maximum age") says otherwise. From 30 days before it, the entry is listed
here with an hourglass ("Open the entry" opens it) and in Health, and a
notification "A secret is due for rotation" comes once a week. Change the
secret where it is issued, then in its entry: the age starts again. A
development vault's secrets are not reminded of unless this machine's
`security.ageReminders` is on; personal and shared vaults never are.

## Pairing another device

![The pairing window](images/pairing-window-light.png)

Pairing brings another of your machines in: it gets the vaults you choose
with their keys, and the two approve for each other.

**To pair another desktop:**

1. On the machine that is set up, open **Pairing** and choose **"Pair a
   device"**.
2. On the new machine, in the First run wizard, choose "Pair with another
   desktop" and type the code (and, over a VPN, the address).
3. Back on the first machine, tick what the new one gets and choose
   "Pair *name*".

The flows document draws
[every route](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/flows.md#pairing-a-new-device):
the same network, a VPN, a phone's QR code, `tsm pair` on a server and the
relays.

In more detail: "Pair a device" opens a pairing window for five minutes and
shows the code, the addresses it listens on, a QR code for a phone or tablet
to scan (it holds the addresses and the code) and the time left; the code
works once. On the same network it is announced, so the other machine needs
the code only; over a VPN it needs the address too. The first time, macOS or
Windows Defender Firewall asks whether the app may accept connections: allow
it.

**Through a relay.** "Also through a relay" above the button picks a relay
from the [Relays](#relays) list (the default for pairing is preselected; "None
(the LAN and the VPN)" pairs on the network and the VPN only; with no relay
known, the screen says "Add relays on the Sharing screen."). Through a relay
the code has three words, since anyone on the internet may reach the relay.
With a relay server as the relay, the pairing also waits there for a machine
that reaches the server and has the code: the server gives the code's number
and a join ticket, four letters after the number (`7kqfm-guitar-orbit-maple`),
lets only a machine that names both onto the pairing, and carries the
pairing's encrypted messages between the two machines over a WebSocket. A
magic-wormhole server does the same in a mailbox it keeps while both sides are
there: it gives the code's number, the pairing's messages are its mailbox
messages, and the pairing waits there 10 minutes. With a GitHub repository as
the relay, the pairing also waits there, for a machine that reaches neither
this network nor the VPN but reaches the repository with its own token. The
code's number is then the pairing's number in the repository, and the screen
and the QR code name the relay. The pairing's messages travel as files under
`relay/pair/<number>/` in the repository, polled every two seconds, through a
vault this machine serves from that repository; they hold nothing secret and
are deleted when both sides are done (an abandoned one after an hour).
Whichever comes first, the network or the relay, takes the code. A relay that
cannot carry the pairing is said in red ("The relay … cannot host: …"); the
window then waits on the network and the VPN only, and the app never switches
to another relay by itself.

**The approval link through the relay server.** When you pair through a
relay server, it is also offered for the approval link: later, when the
two machines do not reach each other on the network or the VPN, this
machine's prompts and answers to the other go through the relay, and the
other way round. The address is always tried first. A relay in token mode
needs its instance token on both machines (Sharing › Relays, the key
button; on a server, `tsm pair … --token-env`); Status › Approval links
says how each link goes.

On the other machine, use the First run wizard's "Pair with another desktop"
([Setting up by pairing](#setting-up-by-pairing)); a phone or tablet uses the
mobile app's "Pair with a desktop", scanning the QR code ([mobile user
guide](../../tom_secrets_mobile/doc/user_guide.md#setting-the-phone-up)).
Tick the primary for a phone: it is set up from it. A phone needs a GitHub
token of its own; it approves nothing and gets no approval link. A vault a
phone keeps in its Files (`file:/tsm-document/<phone>/…`) is listed in the
primary too; a desktop shows it as not reachable, as another machine's file
vault. When it has
proved the code, this machine shows "*name* proved the code. Choose what it
gets:":

- tick each vault it gets (the primary included or not), each with its key
  file and repository key;
- tick "The shared configuration (dimensions)";
- paste "A GitHub token for this device (optional)" per repository: make a
  separate fine-grained token for that device. This machine's own token is
  never sent.

"Pair *name*" sends it; "Decline" sends nothing. "Close the pairing window"
ends it early; leaving the screen or locking closes it too.

**"Paired devices"** lists each device with its platform, when and by
whom it was paired, the key ids it received, its key-pair dates and how it
reaches GitHub. A device whose audit is behind or was changed shows red,
with the reason (see
[The audit of your other devices](#the-audit-of-your-other-devices)). A
server that lacked protection at its last unlock shows it beside its line,
for example "Hardening: memory not locked (LimitMEMLOCK=infinity),
unencrypted swap" (the service guide says how to fix each).
The devices come from the primary vault: while the service is still
fetching it (just after an unlock, or when the app attaches to a service
that has not reached GitHub yet), the list fills by itself once the primary
arrives. The section's "Read again" has the service fetch its vaults first,
then reads the list.
A device this one approves for shows its key file (a server) and its
vaults as it last said over the approval link: "all 2 vaults current", or
in red what is not, such as "Key file offline, the cached copy from
17:42:00 (7 min ago); dev_vault offline, the cached copy from 17:42:00
(7 min ago)" while a server cannot reach GitHub. With the link closed the
line says as of when ("as of 17:49:00, the link is closed").
"no device key yet: per-device vaults have no slot for it" marks a device
that vaults with [per-device keys](#per-device-keys) hold no slot for; a
device that has one shows "device key" and its id, the same
id that device's Status (Device key) and `tsm status` show. A device that
runs a secrets service also shows its **service identity**, eight words
such as `harbor-violet-cedar-lantern-maple-orbit-pebble-quill`: the same
words that machine's Status screen and its `tsm status` show. When the app
or `tsm` on a machine asks ["Is this your secrets
service?"](#is-this-your-secrets-service), this is where you look the
words up.

**To set a device's key by hand** (a device without one, for example one
not updated when the vault moved to per-device keys):

1. On that device, choose Status › Device key › "Copy" (a phone: Settings ›
   Device key), or run `tsm status --device-key` there.
2. Here, choose **"Set its device key…"** on its row. The dialog "Set the
   device key of *name*" asks for **"Its device key"**: paste it (line
   breaks do not matter; anything that is not a device key is refused with
   "That is not a device key"). Under it the dialog shows **"Device key id
   …"**: compare it with the id under Status › Device key on that device.
3. Choose "Set". The change waits for another of your devices to approve
   it (below; the row says "device key waiting for approval"); the device
   that approves it is shown the same id. With no other device, the master
   password approves it, and its dialog shows the id too. Then every vault
   with per-device keys is written again with its slot.

![Set the device key of a paired device](images/pairing-devicekey-light.png)

**"Grants"** on a device's line shows that machine's grants alone, with
the filters and actions of [Grants](#grants). **"Labels…"** gives the
machine labels (comma-separated, such as `prod, build-agents`), which the
Grants filters select machines by; a line shows its labels and the network
addresses the machine wrote itself.

**A server in server mode** holds only the vaults its key file gives it,
never the primary vault. Its line says so, with the vaults it serves
("server mode, serves: team"), and **"Change…"** chooses them out of your
vaults: this device writes the server's key file with their keys, sealed
to the server's device key and yours, and the server takes it at its next
refresh. The grants you give that server, wherever you give them (its
prompt, the approval watch, an approval code, the Grants screen), go into
its key file too, and the server's own approvals and the renewals of the
grants it uses reach it through you over the approval link. Its Grants
show what its key file holds.

**Pairing a server.** A server pairs into server mode with `tsm pair
--server` on it (on Linux after `sudo tsm install --system`). When it
proves the code, the Pairing screen says **"This is a server"**: the
primary is not offered and the shared configuration is not sent; tick the
vaults it serves, choose **"Choose its control location…"** (below), paste
a token for its repositories and choose "Pair *name*" (it stays greyed
until the control location is chosen). The server receives no vault and
no key in the pairing, only where its key file is; this device then keeps
it as a server and writes its key file with the vaults ticked. Its line
then reads "server mode, serves: …".

**What root on a server reads.** Before a server gets vaults the app
shows the admin-breach warning: anyone who gains root or administrator
rights on it can read every secret in the vaults it serves (named); the
primary vault, other servers' vaults and the approver keys stay safe;
per-server vaults, short-lived derived credentials, the lag and
unusual-use alerts, "This device was compromised" and rotation limit the
damage. It is stronger, in red, when the setup weakens it further: the
server's identity key behind its user's account only, an ad-hoc signed
macOS service, core dumps, attaching or unencrypted swap. Tick "I
understand: root or an administrator of *name* reads these vaults" and
choose "Continue"; Cancel changes nothing. It comes at "Pair *name*" for a
server, "Make it a server…", "Security profile…" on a server's line, and
"Change…" when you give a server vaults it was not acknowledged for. The
acknowledgement is kept in the server's device record. Each server's line
reads "identity protection: *level*" (`measured`, `confidential`,
`system`, `tpm`, `signature`, `user`, `file`, or not reported yet), in red
when its warning is not acknowledged or only its user's account protects
its identity key (`user`, `file`): a production server refuses to start
that way.

A server whose keys live in a Nitro enclave reports `measured` ("keys
released only to the measured enclave image"). Its warning is the reduced
one: root on that machine reads the values its grants give the programs
there, as they receive them, while the vaults and their keys stay sealed
in the enclave. It is acknowledged at the level `measured` ("I
understand: root or an administrator of *name* reads the values its grants
give") and asked again if the server's keys are ever protected less.

A server on a confidential VM (AMD SEV-SNP, Intel TDX) whose slot key an
approver releases only to its attested launch measurement reports
`confidential` ("slot key released only to its attested launch
measurement"). Its warning names the vaults it serves as read by root
inside the VM, and adds that the cloud's hypervisor and its operators and a
copy of the VM's disk get no key. It is acknowledged at the level
`confidential`. Its approvers set it up with `tsm server confidential`.

**A server's control location.** A server's key file, waiting requests
and audit go to a control location of their own, never the primary
vault's repository, so the server's token never reaches the primary. The
dialog that chooses it offers four layouts, the safest first, each with
what a stolen token reaches:

- **L1, one repository per server** (recommended for one server);
- **L2, one repository per server type** (recommended when you tick
  "Several instances of one application serve the same vaults");
- **L3, a separate control repository** shared by all servers, or one per
  type;
- **L4, one repository for all servers**, never the primary's.

Pick one of your vault repositories, or **"Another repository…"**: type
`owner/name`, and tick **"Create it on GitHub"** to have it made (private,
GitHub Actions off). While this device is signed in with your GitHub App
(Keys › GitHub sign-in), **"Create it with my GitHub sign-in"** is offered
for an account the App is installed on with Administration: Read and
write: the service creates it with the App and no token is asked for or
kept, as every device signed in with the App reaches it. Where the App is
installed without that permission, the dialog says how to give it (in the
App's settings on GitHub, then accepting it on the installation's page it
names); where the App is not installed, how to install it. Otherwise, or
with the sign-in option unticked, paste a token with Administration and
Contents write: a token for a repository that holds no vault is kept in
the primary vault, so each of your devices writes the control files
there. "Folder in it" puts them in a folder of the repository.

**A read-only server.** A server is read-only by default: it writes to
no repository, so the token it holds only needs to read, and a save on it
is refused (edit its vaults here). Its line says "read-only" with the
relays it sends through. **"Read-only…"** on its line
switches it and ticks those relays: the relay servers of Sharing › Relays
this device keeps an instance token for. A read-only server sends its
waiting requests and audit over the approval link while this device is
connected, else into this device's mailbox on those relays, which this
device reads at each sync and while "Watch my servers" is on: the requests
show under Clients › Waiting on a server as from any server, and the audit
goes into the audit log. With neither, a request waits with its approval
code (Clients › Approval code). Your answers reach it through its key file
as always.

**A server's own token.** Each server machine reads its repositories with
a fine-grained GitHub token of its own, `tsm-<server>`, which reaches only
the repositories its layout gives it and never the primary vault's. The
dialog that guides you names those repositories and the permissions
(Contents Read-only for a read-only server, Read and write for one that
writes its control files), lets you choose how long it lasts, and **"Open
GitHub's page"** opens GitHub's new-token page with the name, description,
expiry and permissions filled in; there you pick **Only select
repositories** and exactly the repositories named, then generate the token
and paste it. **"Check and keep"** has it checked: a repository it misses
is named, one that reaches the primary's repository is refused, and for a
read-only server a token that can write is refused unless you choose
**"Use it anyway"** (a warning in the server's status). The Pairing screen
asks for it when a server pairs (**"Its own token…"**, after its control
location; "Pair" waits for it) and after "Make it a server…"; **"Renew its
token…"** on the server's line and the Keys screen's reminder renew it. The
server's line names the token and its expiry; revoking the server, or
declaring it compromised, names the token to delete on GitHub.

**Moving a server's control files.** A server whose control files lie
beside the primary has a line that says "control files
beside the primary (L0): move them". **"Control location…"** on its line
opens the same dialog and moves them: this device writes its key file at
the new place and leaves the old one pointing there, the server follows
at its next fetch without a stop, and the old files are deleted once it
reported the new place (its line reads "moving" until then). The dialog
that follows offers **"Make it read-only…"** for a server that still
writes, and **"Cut the primary's history"**, which compacts the
primary's repository so its history no longer holds them either. On a
server, `tsm doctor` names what is left to move.

**A device's security profile.** **"Security profile…"** on a device's
line (this machine's own among them) sets it:

- `production` (the default): every vault, every check;
- `dev-server`: development vaults only, with the checks they relax;
- `dev-workstation`: development vaults with their relaxed checks,
  personal and shared vaults with every check, no system vault.

A development profile asks for the master password again; back to
`production` asks for nothing. A device on a development profile shows it
as a coloured badge on its line, its approval prompts name it ("… runs the
dev-workstation profile: its development secrets get relaxed checks, every
other secret the full ones"), and every change brings the notification
"Security profile changed" on each of your devices. The profile is signed
by the device that set it, so it cannot be changed on the device itself;
that device's settings can only turn a relaxation off. A server made
`dev-server` loses every vault of another kind from its key file at once,
and cannot be given one.

**A server paired before server mode** opens the primary vault like your
desktop and holds every listed vault's keys. **"Make it a server…"** on
its line moves it: tick the vaults it serves, choose "Make it a server"
and then its control location (above); this device writes its key file
there and moves its grants into it. Then
run `tsm server switch` on the server: it asks for the master password
once more, forgets the primary's keys and starts again in server mode,
without a password. Its line then reads "held the primary's keys until
…" with **"Rotate the primary's keys…"**, the rotation of the
[Keys](#keys) screen for the primary: do it once the server (the last of
them, when you move several) has switched. The mark goes once the primary
is re-keyed.

**A server's key file stays current by itself.** When you rotate a
vault's keys on the [Keys](#keys) screen (at once or guided), renew a
token kept in your vaults or re-key a shared vault, this device writes the
new keys into the key file of every server that serves the vault, and the
server takes them at its next refresh; a vault you remove is taken off.
A guided rotation's list of devices still without the new keys counts a
server done once its key file holds them, and never lists a server that
does not serve the vault. Rotating this device's own key pairs writes the
key change into the servers' files too. Revoking a server deletes its key
file; rotate the keys of the vaults it served, as offered.

**Server groups.** The machines that run one service (every instance of
an application server) form a server group: they share one key file,
`hosts/groups/<group>.tsmx` in the group's control location, with the
vaults they serve, their grants and the vault versions they must not go
below. The Pairing screen's **Server groups** section lists them with
their members, vaults and control location:

- **"New server group…"** asks for its name, the vaults its members
  serve, the relay servers whose mailboxes carry its machines' requests
  (`tsm:<url>`; needed for enrollment tokens) and whether members may
  write, then for its control location (a repository of its own is
  better than one beside your vaults). **"Machines post their requests to
  a tsm server"** names a tsm server whose client you administer: its
  address, the client and the realm; **"Read the server"** shows the
  server's words, and the group is created only once you confirmed they
  are the words its owner gave. The group's line then names that server,
  and its enrollment bundle carries it.
- **"Members…"** lists them (active, removed, compromised) with what
  each one's own token reaches, and per member:
  - **"Its own token…"**: the guide to a fine-grained GitHub token named
    `tsm-<member>` (the repositories of the group's vaults and control
    location, never your primary's; read-only for a read-only group),
    GitHub's page opened filled in, the pasted token checked and sealed
    to that member alone in the group key file. Once every member has
    one, the file carries none of your vaults' tokens. The key reminders
    name it, and a compromised member's report names the token to delete.
  - **"Remove its token"**: the member reads with the vaults' tokens
    again.
  - **"Remove…"**: the group key file is written again without that
    member's slot, and the others go on serving. Removing it is a device
    change like a revocation. A member taken over is declared compromised
    on its own line of Paired devices, and the report offers to rotate
    the group's vaults.
- **"Vaults…"** changes what the group serves.
- **"Enrollment token…"** makes a token for one new machine, living 15
  minutes, an hour or a day, shown once (**"Copy"** puts it on the
  protected clipboard). Give it, with the bundle, to the machine's
  deployment as a secret; its first `tsm start` asks to join.
- **"Enrollment bundle…"** shows what a machine is set up from: the
  group, its key file, the approvers' public keys and the relays. It
  names the approvers a machine trusts and carries the relays' instance
  tokens: never put it into an image.
- **Machines asking to join** are listed with their words (compare them
  with what the machine printed), whether they came with a token, and the
  way each came (through the tsm server, a relay mailbox, the control
  location, or as a request file), with **"Approve"** or **"Refuse"**;
  **"Read the mailboxes"** looks for new ones. A request with a used,
  expired or unknown token is refused and recorded in the audit.
- **"Admit a request file…"** takes the request `tsm enroll --request`
  wrote on a machine reachable only by SSH.
- **"Enrollment policy…"** lets machines on AWS, Google Cloud, Azure or
  Kubernetes join by their platform identity, with no token or key in
  their deployment (they start with `TSM_ENROLL_PROOF` and the bundle).
  Type one rule per line, `<platform>:<name>=<value>,...` (for example
  `kubernetes:issuer=https://…,namespace=web,serviceAccount=web-api`):
  each must name its account, project, tenant or the cluster's issuer
  and namespace. Set the most members, how long a member may go unseen
  before it is removed, when the policy ends, and whether a person
  confirms each machine (off by default for Kubernetes and autoscaling
  groups). This device signs it and admits the machines it covers; a
  machine that waits for a person shows "covered by the policy" and what
  its proof showed under "Machines asking to join". A policy trusts
  whoever controls what its rules name (an account's or cluster's admin
  can start a machine that joins): name the narrowest role or service
  account.
- **"Security profile…"** sets the profile every member takes
  (`production`, `dev-server`, `dev-workstation`; the same dialog as a
  device's): a statement in the group key file, so a machine that joins
  later takes it too, unless a member was given one of its own. A
  development profile asks for the master password; the vaults the
  profile may not serve leave the group and are named, and "Vaults…" then
  refuses them. The group's line names a profile other than production.
- **"Control location…"** moves the group key file to another place:
  the file is written there and the old one points to it. Every member
  follows at its next fetch, without enrolling again; the group's line
  says how many have followed, and the old file is deleted once all have.
  The move is refused while a member's own token does not reach the new
  repository: give it that repository first.

A server pairing in (`tsm pair --server --group <group>`) can join a
group: choose the group on the pairing's choice ("Joins *group*"); its key
file is then the group's, its vaults the group's, and the token pasted for
the group's repository is what it reads with.

In **Waiting on a server**, a lasting answer to a group member's request
offers **"For every member of *group*"**: the grant holds on every
member, pinned to the program's SHA-256.

**"Revoke"** ends the mutual approvals and writes every vault with
per-device keys again without the device's slot. A revoked device's row
has **"Forget"**, which removes its record. The device keeps the keys it
received and what it already read: if it is lost or no longer trusted,
rotate those keys on the [Keys](#keys) screen (the confirmation names
them).

**Device changes are approved on another device.** Revoking a device,
forgetting it and setting its device key are device changes: another of
your devices must approve them, so someone holding one of your devices
cannot revoke the others or slip a key of their own into your vaults.
Until then the row says "revocation waiting for approval" (or "device key
waiting for approval"); after it, "revocation refused" or "revoked …,
approved by …". With no other device to approve it (a single device, or
the one revoked is your only other one), the master password approves it
instead.

**"This device was compromised…"** is for a device that was stolen,
broken into or otherwise lost to an attacker: a desktop, a phone or a
server. It asks for the master password again and offers two rotations,
both ticked: **"Rotate the vault keys"** and **"Mark the served secrets for
rotation"**. **"Revoke and report"** then, at once, closes the device's
approval links, drops its waiting requests and revokes it with all its
grants (approved by another of your devices where one approves for this
one; the report follows once it did). The report says:

- **Served (certain):** the secrets the device's audit shows it was given,
  each with how often, when last and to which programs, and the derived
  credentials it got that are still valid;
- **Reachable (worst case):** every vault it held keys for;
- **The served list may be incomplete** when this device holds no audit of
  it, or its audit is behind, broken or unsigned;
- what was done: the grants revoked, a guided rotation started for every
  reachable vault (finish it on the [Keys](#keys) screen, "Finish now"),
  the served secrets tagged `rotate` and expiring today, the derivation
  sources to rotate at their provider, and what to revoke on GitHub.

**"Save as Markdown…"** keeps the report where you choose; it is in the
audit log too. The row then says "revoked …, declared compromised". A
shared vault is re-keyed by its members on the [Sharing](#sharing) screen.

On the device that is asked, the prompt **"*name* asks you to approve a
device change"** appears on top. It says what the change does ("Revoke
laptop: it approves nothing any more, and every vault with per-device keys
is written again without its slot.", "Set the device key of laptop by hand
to the key with the id …" or "Forget the revoked device … and its
record.") and where it was prepared: "Approve it only if you, or someone
you trust, asked for it there". For a device key it also shows the **"Device
key id"**: compare it with the id under Status › Device key on that device
(or `tsm status` there) and approve only if it is the same, as another key
would let whoever holds it open every vault with per-device keys. A key
that cannot be read cannot be approved. **"Approve"** carries it out,
**"Refuse"** drops it. Either way the change is in the audit log (Clients),
a device key with its id.

![Another device asks to approve a device change](images/devicechange-prompt-light.png)

**"Settings…"** is shown for a device this one approves for (its approval
link is in Status › Approval links). It reads that machine's device
settings over the approval link (its lock policy, refresh, the vaults it
serves, the timeouts, the approval link, the key reminders) and writes
what you change there, so a server without the app is set from your
desktop. A value the setting does not take is said before anything is
sent; the machine refuses what it cannot take with the reason (a vault
its primary does not list), and records every change in its audit log. On
the machine itself, `tsm settings` does the same after asking for the
master password. The dialog "Settings of *name*" lists each setting by
its name, as `tsm settings` does, with the vaults its primary lists;
"Write the settings" sends what changed.

## Servers you own

**Servers** is for the owner of a tsm server: the server that keeps vaults for
its clients (the relay's operator guide, "The store: a tsm server"). An owner
request (a new client, a suspension, a removal) is signed with an **owner
key**. A server may have several owner keys and a threshold, for example 2 of
{operator, client}: a change is applied once that many of them signed it, and
waits as a **proposal** until then (at most 7 days). Reading the clients,
realms, invitations and proposals needs one signature.

Settings › This app › "Servers I own…" opens it too.

**The owner key.** "Make an owner key" makes one on this device;
"Import a key file…" takes the file `tom_secrets_relay owner keygen` wrote
on the server host (pasted, or chosen with "Choose a file…"). The device's
working copy is kept in the app's own keychain item, beside its admin keys,
never in a file. "Keep it in a vault…" keeps the key file as an entry of
one of your personal vaults ("Owner key of tsm servers", its Password),
so you keep it with your other keys and it reaches your other devices;
never keep it in the server's storage. "From a vault" takes it back from
that entry (on another device, or after "Forget the owner key"). Its
fingerprint shows as eight words; "Copy the public key" copies the public
key to give the server's operator, who adds it to the server's owner keys
(`tom_secrets_relay owner keys set` there). "Forget the owner key" removes
it from this device.

**A server.** Type its address (`https://tsm.example.org`) and press "Look
it up": the app reads the server's identity key and shows its eight words
with its owner keys ("2 of 2 owner keys sign a change"). Compare the words
with those the operator shows (`tom_secrets_relay owner show`) and press
"The words are the same: pin it", under a name of your choice. From then
on the server must prove that identity key before the app sends anything:
a server whose key changed, or that is not the one pinned, gets nothing.
"Forget this server here" removes it from the app only.

For the server chosen, the screen shows:

- which owner key this device signs as, and how many sign a change;
- **Proposals**: what each one does ("Create the client acme (Acme)"),
  who proposed and signed it, how many signatures it still needs and
  until when. **Sign** adds this owner key's signature; the signature
  that reaches the threshold applies the change. **Decline** leaves it
  unsigned and stops telling you of it; it expires unless the other
  owners reach the threshold without you;
- **Clients**, with their state and usage (realms of the policy's limit,
  devices, bytes stored; never their content): "New client…" (an id, a
  name, how many realms it may make, where they may be stored, a storage
  limit), "Policy…" to change those, Suspend, Resume and Remove. With
  several owner keys each change is proposed: "Proposed: it waits for one
  more owner signature until …";
- **Realms**, per client, with their storage, vaults, bytes and last
  write;
- **the last backup** the server wrote (its time and file), or "No backup
  yet" with the command that writes one on the server's host;
- **Invitations** with their state, "Revoke" on an open one, and "New
  invitation…" (inviting from the app): the client, where its first realm
  lives (or the person's choice), how many days it is valid, a note, the
  code as eight digits or four words, and "Invite again" when the client
  already has a device or an open invitation. The invitation is then
  handed over in two steps, never both on one screen: first the link
  ("Copy the link"), and after "Next: the code" the code ("Copy the code")
  with the server's words the person compares. Send the code by another
  channel than the link (a call, another messenger).

![Inviting from the app: the link first](images/servers-invitelink-light.png)

![Then the code, by another channel](images/servers-invitecode-light.png)

While the app runs it reads its servers every minute. A proposal that
waits for your signature puts a badge on **Servers**, and when the window
is hidden a notification says how many wait and on which servers.

### Tenant keys

Below the servers you own, **Tenant keys** manages the keys an account
(a client) of a tsm server keeps there for its programs: Tom UAM wraps
and unwraps its data keys with them, signing in with a workload identity
the account trusts. This device must be an admin of the client (the
device that redeemed the account's invitation is); every change is a
request signed by this device and sent through its service. The desktop
app only: the phone is no client admin.

**The clients.** The clients your server vaults are in are listed by
themselves. "Add a client…" adds another: the server's address, the
client, and the server's words, computed here from its key (or from the
key you paste, through a tunnel), which you compare with those the
operator gave you before you tick "They are the words the server's
operator gave me". Requests then go only to the server holding that key.
"Forget this client here" removes one you added, on this device only.

**Keys.** Each key shows its path (`<realm>/<vault>/<key>`, Tom UAM names
a vault's default key `tenant-key`), its state, the current version and
how many versions it has, and its grants per identity. "New key…" makes
one (a 256-bit key the server makes and keeps sealed; it never leaves
the server). On a key:

- **Rotate** makes a new version current: wrapping uses it from now on,
  and what older versions wrapped still unwraps;
- **Disable (revoke)** refuses every use from the program's next request,
  until **Enable** turns it on again; nothing is lost;
- **Delete…** destroys its material for good: nothing it wrapped can be
  unwrapped again. You type the key's path to confirm. A tombstone stays,
  so a program is told the key is deleted rather than missing.

**Trusted identities.** "Add an OIDC identity…" trusts tokens of an
issuer for a subject and audience (a Kubernetes service account, a cloud
workload identity, a CI job): the app reads the issuer's OpenID discovery
once and says so when the issuer does not answer, names another issuer or
has no key set. "Add an AWS identity…" trusts an account and role (a
signed caller-identity request). Only the trust is kept, never a
credential. Removing a trust removes its grants on every key.

**Grants.** "Grants…" on a key ticks, per trusted identity, what it may
do: Encrypt (wrap), Decrypt (unwrap), Read its state, Rotate, Import.
An identity with nothing ticked loses its grant; the button beside a
grant revokes it. A program is refused from its next request after a
grant goes. Every use and every change is in the account's records
(Clients › Audit log, "… (server vaults)").

## Sharing

![The Sharing screen with the member key](images/sharing-memberkey-light.png)

**Sharing** holds what you share with other people. The first time you open
it, the app makes your **member key** and keeps it in your primary vault,
which brings it to your other devices when you pair them.

- **Your member key** is a hybrid `age` key (X25519 + ML-KEM-768), safe
  against a future quantum computer. Its public half, `age1pq1…`, is about
  1,960 characters: give it as a file, paste it into a message, or let
  someone scan the QR code. "Copy" puts it on the clipboard; "Save as
  file…" writes `<your name>.age-recipient.txt`, which the `age` command
  line (v1.3.0 or later) also reads (`age -R <file>`). "Your name, written
  into the key file" names you in that file. The text, the file and the QR
  code also name the key your shares are signed with (`# signing-key:`),
  which the app makes from your member key.
- **The fingerprint** (five groups of four characters) is what you and the
  other person compare, by phone or in person, before either of you trusts
  a key. It covers the public key and the signing key, so comparing it
  also checks whose shares you will accept. The key itself is too long to
  read out.

**To exchange member keys with someone:**

1. Give them your public key: "Copy", "Save as file…" or the QR code.
2. Take theirs with **"Add a member…"** (below).
3. Compare the fingerprint with them by phone or in person, and tick that
   you did.

**Members** are the public keys other people gave you. **"Add a member…"**
takes a key pasted into "Their public key (age1pq1… or age1…)" or one
from "Open file…" (a key file names its owner; a file with several keys
adds each). The dialog shows the key's
fingerprint: tick "I compared the fingerprint with them, by phone or in
person" once you have. A key in the list, or your own, is refused. A bare
key, or a key file without a signing key, is marked: the shares of that
member cannot be checked, so ask them for the key file their app saves.
Adding that file later to a member you have takes its signing key (the
fingerprint to compare is then the new one).

- A member shows its fingerprint and when it was checked, or "fingerprint
  not checked yet" with **"Compare fingerprint"**, which shows it to read
  out: "The same" records today, "Not the same" warns you not to use it.
  A member without a signing key says "No signing key: their shares cannot
  be checked".
- A classical key (`age1…`, without `pq`) is kept for exports to that
  person only: it is not protected against a future quantum computer and
  cannot join shared vaults, so ask them to make a hybrid one
  (`age-keygen -pq`).
- The bin icon removes a member (to the primary vault's recycle bin).

![A shared vault and its members](images/sharing-sharedvaults-light.png)

**Shared vaults** are vaults several people open, each with their own
member key. A shared vault has no master password: a key file opens it, and
its keys sit beside it in a recipients file (`<vault>.keys.age`) encrypted
to every member's hybrid key. The `age` command line (v1.3.0 or later)
opens that file too, with a member's key.

- **"New shared vault…"** asks for its name, where it lives (a shared
  GitHub repository with an optional token for it, beside your primary
  vault, a folder on this machine, or **"On a tsm server"**), whether it
  gets outer encryption, and its members (those under Members with a hybrid
  key; you are always one). On GitHub, grant each member write access to
  the repository. On a tsm server the vault is shared within the server's
  client: every member is a device of that client (an admin of it on the
  server), and you compare the server's words as for a vault of your own
  there. The vault gets a key of its own on the server, which its
  recipients file carries to the members; it never gives them the key of
  your other vaults there. Its recipients file and its inbox are kept
  beside it on the server.
- **"Open a shared vault…"** opens a vault someone shared with your member
  key: paste its location (`github:owner/repository/team.kdbx`, or
  `tsm:https://server/client/realm/team.kdbx`), a GitHub token for that
  repository if your device has none (on a tsm server: read the server's
  words and compare them with those its operator gives), and optionally
  the name it gets here. A vault not shared with your key says so.
- Each shared vault lists its members, read from its recipients file.
  **"Add a member…"** adds someone from Members (the vault's key stays the
  same). The remove icon removes a member: the vault gets a new key, which
  the members left receive through the recipients file. The removed member
  keeps every value they have seen, and the older versions of the vault in
  its history stay readable to them; take their GitHub access away yourself.
  Then the app lists the vault's entries: **"Mark for rotation"** tags the
  ones you choose `rotate` and lets them expire today, so Health lists them
  until you have changed them, at their services too.
- When another member removes someone, your vault no longer opens with the
  old key: the app reads the recipients file again at the next start and
  takes up the new key ("New keys taken up from the recipients file").

**Rotations with a migration period.** A key that other people or devices
use is rotated in two steps, so nothing stops working in between:

- **"Rotate my member key…"** (under your member key, or "Rotate…" on its
  row on Keys) makes a new member key beside the old one and writes your
  shared vaults' recipients files for both. Give the new key to your
  members as you gave the old one; they compare its fingerprint. The
  section says since when it rotates and what is still to write.
  **"Finish"** (after 14 days) or **"Finish now"** removes the old key from
  every recipients file and deletes it from your primary vault for good.
- **"Rotate the vault's key…"** (on a shared vault, or "Rotate…" on its key
  row on Keys) gives the vault a new key for the same members. Its
  members' devices take it up from the recipients file at their next start.
  The vault shows when it was rotated, by whom, and when the migration
  period ends; **"Finish"** (after it) or **"Finish now"** ends the
  rotation and cuts the vault's GitHub history, so no older version under
  the old key stays.

Only one rotation of a key runs at a time: a second one is refused, naming
who started the first and when.

**Sharing entries with someone.** One or more entries go to another person
as one encrypted package, a *share*: their fields, attachments, tags and
expiry, never the vault's history.

1. Mark the entries in the vault browser and choose the **Share** icon in
   the bar of marked entries, or **Share** next to an entry's title.
2. Choose how it is protected:
   - **"Members"** (the default): for the members you tick, with their
     hybrid keys;
   - **"A passphrase"** (at least 8 characters): give it to the recipient
     another way, by phone or in person; a passphrase is not weakened by a
     quantum computer;
   - **"A classical key"**: for one member who has only a classical key; it
     is not protected against a future quantum computer.
3. **"Make the share"** shows it as text (`-----BEGIN AGE ENCRYPTED
   FILE-----`): **"Copy"** it into a message or email, **"Save as file…"**
   (`<entry>.tsmshare`), or let the recipient's phone scan the **QR code**
   (shown while it fits: one password for one member, not a certificate).
   The text, the file and the inbox carry the share signed with your
   member key's signing key. A signature is too long for a QR code, so the
   code carries the share unsigned, and the dialog says so: show it to the
   recipient in person, as their app says it is not signed.
   For members, **"Put into the inbox of *vault*"** commits it into the
   inbox of a shared vault every recipient is a member of; when that
   vault's mailbox is a relay server, the button reads **"Put into the
   mailboxes of *vault* (*relay*)"** and puts it into each recipient's
   mailbox there, with the relay's instance token. A relay that refuses it
   (no token kept, its limits) says why in the dialog.

![Sharing an entry](images/share-dialog-light.png)

The `age` command line (v1.3.0 or later) opens a share too: with the
member's key, or `age -d` asking for the passphrase.

**Receiving a share.** The **Shares** section of Sharing holds **"Import a
share…"** for a share someone gave you as text or as a file.

**To import a share:**

1. Choose "Import a share…", paste the text and choose "Read it", or
   "Open file…" for a `.tsmshare` file. A share under a passphrase asks
   for it.
2. Read who sent it and what it holds. The app checks the share's
   signature against the signing key you have for the member it names:
   - "From Bob, signed with the key you have for them." It comes from Bob.
   - "Signed by Bob, but written to someone else": Bob made it for another
     person, who passed it on to you. Import it only if you expected it.
   - "It says it is from Bob, but it is not signed": a QR code, or a share
     from an older version of the app. Anyone who has your public key could
     have written it: import it only if Bob handed it to you himself.
   - "… the key you have for Bob is from before shares were signed": ask
     Bob for his member key again and add it under Members.
   - "Refused: … signed by another key" or "Refused: its signature does not
     verify": someone else wrote it, or it was changed. "Import into…"
     stays off.
   - "It says it is from …; that key is not among your members", or "It
     does not say who sent it": check it with its sender another way.
3. Choose **"Import into…"** and pick the vault and group: its entries
   become new entries there. Nothing of the vault's own fields is taken
   from a share: a field named like the app's own (`tsm.…`) is kept as
   `(imported) …`.

![A share from the inbox, opened](images/share-received-light.png)

**The inbox.** A shared vault's repository has an `inbox/<member>/` folder for
each member who receives shares (`<member>` is the fingerprint of their member
key). At each sync the app looks into your folders: Sharing's rail icon gets a
badge, the section reads "Shares — 1 in your inbox", and it lists each package
("1 entry from Bob" when the signature confirms Bob, "1 entry, says it is from
Bob" when it cannot, "… claiming to be from Bob: forged" when it is refused;
the vault and since when). **"Open…"** shows it: **"Import
into…"** imports it and deletes it from the folder, **"Decline"** deletes it,
"Cancel" leaves it there. Packages older than 30 days are deleted by whichever
member's app syncs next. The folder names show who receives shares and when,
never what. A shared vault's row shows its **"Mailbox"**: "This vault's
repository" (its inbox folders), or a relay server from the Relays list. The
choice is kept in the vault, so every member's app sends and reads the same way.
With a relay server, shares to the vault's members go into their mailboxes on
the relay (kept 30 days) instead of the inbox folders; at each sync the app
reads yours there with your member key, which only you hold, and lists them in
the Shares section like the inbox's. Importing or declining one deletes it on
the relay.

### Relays

![The relays](images/relays-section-light.png)

A relay carries a pairing, or a share, where two machines do not reach each
other over the network or the VPN. It sees only encrypted bytes and is not
trusted: a pairing it tampers with fails. **Relays** lists the relays this
machine knows, in order of preference, each with what it offers:

- **A GitHub repository**, `github:<owner>/<repo>`: pairing with a machine
  that reaches the repository with its own token, and the mailbox of a
  shared vault in it (its inbox folders). This machine must serve a vault
  from that repository.
- **A relay server**, `tsm:https://…` (`tom_secrets_relay`): pairing with
  any machine that reaches it, and the approval link between two paired
  machines that do not reach each other on the network or the VPN (see
  below), and the mailbox of a shared vault that names it (see The
  inbox above).
  The key button keeps the relay's **instance token**, which its operator
  gives your team: kept in this machine's keychain, never shown again;
  "Remove the token" forgets it. The row says whether a token is kept.
- **A magic-wormhole server**, `wormhole:ws://…` or `wormhole:wss://…`:
  pairing with any machine that reaches it, nothing else (no approval link,
  no mailbox). The magic-wormhole project runs a public one,
  `wormhole:ws://relay.magic-wormhole.io:4000/v1` (shown under the field);
  a team may run its own `magic-wormhole-mailbox-server`. The app uses its
  own application id there, so the `wormhole` command neither sees nor
  joins its pairings. A public `ws://` server shows a network observer that
  a pairing happened and its size, never its content. The public server is
  run by volunteers and is not always up: when it does not answer (the
  Pairing screen says so in red), pair through a relay server or a GitHub
  repository instead.

Type a relay's id and choose **"Add"**; the arrows change the order, the
bin removes it. The star makes a relay **the default for pairing** (the
first relay added that pairs becomes it); the filled star clears it.

## Conflicts

![The Conflicts screen](images/conflicts-list-light.png)

When two devices change the same field of an entry differently, the merge
keeps the newer value and records the conflict; the other value is in the
entry's history. **Conflicts** lists the entries with fields to settle.

**To settle a conflict:**

1. Open **Conflicts** and choose "Resolve…" on the entry.
2. For each field, keep one side's value (masked when protected) or write
   the value.
3. Confirm. The last settled field clears the conflict.

## Proposals

![The Proposals screen](images/proposals-list-light.png)

**Entries to fill.** A program that needs a secret only you have (a store
or registry token, a signing identity, a cloud credential) asks for it by
having Tom Secrets Manager make the entry with its fields empty (`tsm
request`, or a deployment tool through its client library). Such an entry
heads the Proposals list until every field is filled: its place, **"Requested
by *program* for *purpose*"**, and each field "to fill in" or "filled in".
**"Fill it"** opens it in the editor, where a banner repeats who asked and
why with each field and its hint; type the values into its fields and save,
and attach a file field with **"Attach…"** (it is kept under the field's
name). The program only learns which fields are set, never a value. The
link the program shows (`tsm-entry:team/~…`) opens the same entry: the app
registers the scheme as it does invitation links.

**Proposals** in the rail (its badge counts them) lists the logins the
browser extension offered to save ("Save" in its bar), the credentials
git saw work, and the passwords an office application (Webwork, the office
editor) saw open a protected file, which the vaults do not hold yet or hold
with another password. Each shows the site, the user name, the page and when
it came (a file's: the file's name, and whether it is the password to modify
it); the password stays masked. For each:

- **"Update the password"** of a login of that site and user name: the new
  password is written, the old one goes to the entry's history (Restore in
  the editor brings it back). A login that holds this password already is
  named, with nothing to update. A file's password updates the login that
  names the file, or the login with the file's name as its title ("adds
  this file"), which then names the file too, so the office application
  finds it from then on.
- **"Save as a new login"**: a login with the title (the page's title or
  the site, editable), the user name, the password and the site's address,
  in the vault chosen (a personal or shared vault this device may write;
  the vault of a login of that site is preset). A file's login gets the
file's name as its title and names the file by its key; a password to modify
goes into its field `OfficeModifyPassword`.
- **"Drop"**: forgotten.

The list starts with the **passkeys waiting for their vault**: a passkey
Password AutoFill made on this Mac for a site no vault holds a login of,
while more than one vault may take it. It works through AutoFill already;
**"Choose its vault…"** asks which vault it goes into (a new login there),
and then every device has it. The badge counts them too.

**To keep a proposed login:** open **Proposals**, then choose "Update the
password" for a login you have, or "Save as a new login" with its vault.

Nothing is written until you choose. Proposals live only in the app's
memory: locking forgets them. While the window is closed, a notification
"Save a login?" names the site and the user (or the file), never the
password.

## Health

![The Health screen](images/health-report-light.png)

**Health** in the rail lists what in the open vaults needs attention, under
a heading per kind; each line names the entry, its vault and why, and a
click opens the entry:

- **Weak**: passwords guessed quickly. The estimate (zxcvbn) knows common
  passwords, dictionary words, names, dates, keyboard walks such as
  `qwertz`, repeats and the entry's own title, user name and site, so a
  long password can still be weak.
- **Reused**: passwords two or more logins share, across every open vault.
- **Old**: passwords unchanged for longer than the age chosen above the
  list ("Old after": six months, one year (the default), two or three
  years), read from the entry's history.
- **Expiring**: entries whose Expires date is within 30 days, or past.
- **Past their age**: a system vault's secrets within 30 days of their
  maximum age, or past it (see [Rotation ages and
  reminders](#rotation-ages-and-reminders)), with the date the secret was
  changed.
- **Short keys**: SSH keys, certificates and PGP keys below today's
  guidance: RSA below 3072 bits, an elliptic curve below 256 bits, DSA.
  They still work and are still served; open the entry to generate a new
  key in their place.
- **Breached**: passwords found in known data breaches, with how often.
  "Exclude" keeps a login out of the breach check (the entry editor's
  "Check the password against known breaches" lets it in again).

Only logins' passwords are checked for strength, reuse, age and breaches;
API tokens, notes and keys only for their expiry and, keys, their length.
A dropdown above the list narrows it to one vault.

### The breach check

The breach check is on unless you turn it off. It asks
[Have I Been Pwned](https://haveibeenpwned.com/Passwords) which passwords
appear in known breaches, and sends only the first five characters of each
password's SHA-1 hash, padded so the answer's size says nothing; the
password and its full hash never leave the device. It checks new and
changed passwords at once, and every password once a week, while the app
runs with the vaults unlocked.

Each run shows a notification with the result, for example "Breach check:
nothing found — All 42 passwords checked", with the button **"Turn off
breach check"**; a click on the notification opens Health. It names no
password and no entry. The Health screen shows the check's state, when all
passwords were last checked, the last result and a failed check's reason;
**"Check now"** checks every password, and its switch turns the check on or
off, as Settings › This app does.

The app keeps only whether the check is on, the age setting, and per login
when its password was checked with the result: never a password or a hash.

## Quick access and auto-type

![The quick-access popup](images/quickaccess-dialog-light.png)

**Quick access** finds a login from anywhere: press **Ctrl+Shift+Space**
(**Cmd+Shift+Space** on macOS), or choose "Quick access" in the tray menu. A
search over the open vaults' logins and API tokens opens:

- **Enter** copies the password (cleared from the clipboard after its
  timeout);
- **Shift+Enter** copies the user name;
- **Alt+Enter** (Option+Enter on macOS) types the user name and password
  into the window you came from (auto-type);
- **Escape** closes it; the window hides again when it was hidden.

Each line also has the three as buttons.

**Auto-type** types an entry's user name and password into another
program's window, for the places the browser extension and the system's
autofill do not reach: desktop programs, remote desktops, terminals.

- **Ctrl+Alt+A** (**Cmd+Option+A** on macOS) types into the active window
  the entry associated with it: an entry with a window association that
  matches the window's title, or whose title the window's title contains.
  One such entry is typed at once; several are listed in the quick-access
  popup to choose from; none opens it with every login.
- The entry editor's **"Type into the window behind"** hides the app and
  types the saved entry into the window that comes to the front.
- Auto-type is bound to the window it was matched for: that window
  itself and the program that owns it, not its title. Before every key
  the app checks that this window is still the one in front; another
  window, even one with the same title, stops it, and the app says so.
  The quick-access popup names the program the keys go to, in brackets.
- A window the app cannot identify gets no keys: nothing is typed.
- On macOS a secure input field (a password field, a terminal with "Secure
  Keyboard Entry") refuses typed keys; the app says so too.

**What is typed** is the entry's sequence, in KeePass's syntax (the entry
editor's "Auto-type" section, at its end):

- the default `{USERNAME}{TAB}{PASSWORD}{ENTER}`, or the entry's own
  "Sequence", or its group's;
- placeholders `{USERNAME}`, `{PASSWORD}`, `{TITLE}`, `{URL}`, `{NOTES}`,
  `{TOTP}` (the current code) and `{S:field}` for any field;
- keys `{TAB}`, `{ENTER}`, `{SPACE}`, `{BACKSPACE}`, `{ESC}`, `{UP}`,
  `{DOWN}`, `{LEFT}`, `{RIGHT}`, `{HOME}`, `{END}`, `{PGUP}`, `{PGDN}`,
  `{DEL}`, `{INSERT}`, `{F1}`–`{F16}`, with a count (`{TAB 2}`); `~` is
  Enter;
- `+` Shift, `^` Ctrl, `%` Alt, `@` the Windows key or Command, on the next
  key or a group: `^v`, `+{TAB}`, `%(ab)`;
- `{DELAY 500}` waits 500 ms, `{DELAY=50}` sets the pause between keys;
- `{+}`, `{^}`, `{%}`, `{@}`, `{~}`, `{{}`, `{}}` type the character itself.

**"Windows"** pairs a window title pattern with a sequence (empty: the
entry's): `*` matches any text and `?` one character, the whole title in
any case (`Demo Login - *`); `//…//` is a regular expression found anywhere
(`//^ssh .*@db//`). "Auto-type this entry" turns it off for one entry.

**Where it works:**

- **macOS** needs the Accessibility permission: Settings › Auto-type and
  quick access says whether it is granted, and "Grant…" opens macOS's
  prompt (System Settings › Privacy & Security › Accessibility).
- **Windows** types into every window except those of a program running as
  administrator, when the app is not; the app says when Windows refused the
  keys.
- **Linux** only in an X11 session. Wayland, the default of current Ubuntu,
  Fedora and most desktops, lets no program type into another's window or
  read its title, on purpose (a keylogger could do the same); there the
  browser extension and copying cover logins, and the hotkeys are not
  offered.

The hotkeys are changed in Settings › Auto-type and quick access: write
them like `Ctrl+Alt+K` (`Cmd` on macOS) and press Enter or leave the
field; empty turns one off. A notice says the new hotkey is in effect, with
Undo. A hotkey another program holds is refused, with that said, and a
text that is no hotkey changes nothing.

## Settings

Each setting says whose it is. Every setting, with its default and the file it
is kept in, is in the
[configuration reference](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/configuration.md).

**To find a setting:** on Settings the search field in the top bar reads
"Search settings" (Cmd/Ctrl+F goes there). Type a name or a word such as
"lock", "idle", "breach" or "ssh": only the matching settings stay, tinted,
and the list of matches above them names each with its section. Enter goes
to the first match and puts the cursor on it; a match in the list goes to
that one. Esc clears the search. When nothing matches, "Search the user
guide" searches this guide on GitHub. On any other screen the field
searches the vaults again.

**There is no Save to press.** Every setting applies as you change it:
switches, choices and the + and − buttons at once (a quick run of clicks
is written once, half a second after the last), text fields when you press
Enter or leave the field. After a change, the message at the bottom of
This machine (and a notice) says what changed and whether it is in effect
now or at the next unlock, with **Undo**; while a change is written it says
"Applying…", and otherwise "What this section shows is in effect". A change
the service refuses is not made: the section goes back to what is in
effect and the message says why. The one exception is the shared
configuration ([Shared by every device](#shared-by-every-device)), a
document you save with its button.

![The Settings screen](images/settings-top-light.png)

### This machine

**This machine** is kept by its service, in the device settings:

- "Serve every file the primary vault names", or only the ones you pick;
- "Serve the primary vault's own entries": off on a server, which then
  serves only the files picked. The server still unlocks the primary, which
  holds every vault's keys;
- "Default environment";
- "The service locks": "(b) when idle" after "Idle minutes before it locks",
  "(a) never", or "(c) idle or screen lock" where Touch ID or Windows
  Hello is set up (the PIN and Touch ID or Windows Hello undo every lock:
  [Unlocking with a PIN](#unlocking-with-a-pin); on Linux the section says
  there is no OS unlock); "Remember the master password of *the primary*
  with Touch ID", with its warning; "Lock when the system sleeps"; and
  "Longest unlocked time, hours (0: no limit)";
- "Seconds a request waits for an approval";
- "Minutes an approval code is valid";
- "Minutes between pulls of the GitHub vaults (0: off)": the service's own
  timer, also while the window is closed;
- "While this app is open, check for changes every": 15 or 30 seconds (the
  default), 1, 2 or 5 minutes, or off; this device's alone, taken at once;
- "Keep the last fetched vault files on this disk as an offline cache"
  (off by default: the vaults are kept in memory only, and a restarted
  service waits for GitHub; on, the service starts without GitHub, but a
  copy of each vault stays on the disk; turning it off deletes the files);
- "Days before a key expires that the reminders start";
- "Approval link address (VPN or LAN address:port; empty: no link)": it
  applies at the next unlock, and the devices that approve for this one
  learn it then, also when it is set, changed or emptied after the pairing
  (this machine's device record names it); each opens the link at its next
  sync;
- "Programs may be started with (injection variables, comma-separated;
  empty: none)". A program started with `LD_PRELOAD`, `PYTHONPATH`,
  `NODE_OPTIONS` or a similar variable can run other code inside it, so
  its requests are refused. A variable named here is let through only for
  the secrets of development vaults on a development device (`dev-server`,
  `dev-workstation`); on a `production` device it is ignored, and it never
  covers a personal, shared or system secret: start such a program without
  the variable (a wrapper that unsets it). Name only what your setup
  needs; any other name is refused.

Each applies as you change it; some apply at the next unlock, and the
message says which. **"Command-line approvals"** lets `tsm allow` and
`tsm approve-code` on this machine pre-approve clients and make approval
tokens without a person. It is off by default and switched only here:
`tsm` cannot switch it on.

![Settings: the service this app uses and the service on its own](images/settings-service-light.png)

**"The service this app uses"** says which service the app uses now and
which it uses at every start: "Change…" shows the start-up question again,
"Ask at every start" forgets the remembered choice (see [Which service the
app uses](#which-service-the-app-uses)).

### Run the service on its own

The app's own service serves the app alone. **"Run the service on its
own"** installs the service for you, so it starts at login, keeps running
when the app quits, is ended or is updated, and serves the programs on
this machine (`tsm get`, ssh, git, the browser). The section says whether
it is installed, where, and in which version.

**To run the service on its own:**

1. Open Settings › This machine.
2. Under "Run the service on its own", choose **"Install"**. The service
   and `tsm` are copied into a folder of yours (macOS
   `~/Library/Application Support/TomSecretsManagerService`, Linux
   `~/.local/lib/tom-secrets-manager`, Windows
   `%LOCALAPPDATA%\Programs\TomSecretsManager`) and started at login.
3. The service running now goes on until it is stopped; the installed one
   starts at the next login, or when the app or `tsm start` starts it.
4. To use it from the app, choose "Change…" under "The service this app
   uses" and pick "This machine's running service".

Then:

- **An update of the app does nothing to it.** It keeps running, and the
  updated app attaches to it. "Update from this app" copies the app's
  version over it; stop the service and open the app again to run it.
- **To stop it:** "Stop the service" under This app; it starts again at
  the next login.
- **"Remove"** removes the install and its start at login (on Windows
  stop the service first). The app then starts the service from its own
  folder again.
- **On Windows, without the install,** a service the app starts ends with
  the app's package (when the app is ended in Task Manager or updated);
  the section says so in red.

The installed service admits only the app and the `tsm` that installed it
as its admins. The same from the command line: `tsm install` and `tsm
uninstall` (the `tsm` user guide).

**A Windows system install.** Where an administrator installed your
service as a Windows service of its own (`tsm install --system`, the
`tsm` user guide), the app starts that service and uses no other. Nobody
holds its admin key: after each start the app shows "Is this your secrets
service?" with its words, which you compare with those the administrator
gave you, then asks for the master password to claim it. Its setup is the
administrator's, so the First run does not appear.

### Setting this machine up again

When this machine's keys are lost (the primary vault no longer opens with
the keys it holds) or you want to set it up anew, choose **"Set this
machine up again…"**: at the end of Settings › This machine, or on the
Unlock screen, which offers it once the primary vault does not open with
the keys this machine holds. After you confirm:

1. the service stops (a service running on its own too: the question says
   so);
2. this machine's setup is moved aside, into a folder next to the app's
   data folder named after the date (for example
   `TomSecretsManager.aside-20261214`); nothing is deleted, and the app
   keeps its own preferences;
3. this setup's keychain items are removed: the primary vault's key file
   and repository key (with the next keys of a rotation), its GitHub token,
   this device's key, the device settings' key, the GitHub sign-in and the
   relay servers' tokens (on macOS the service's one keychain item of the
   data folder);
4. the First run wizard opens: set the machine up by pairing with another
   of your devices ([Setting up by pairing](#setting-up-by-pairing)), or
   from your [emergency sheet](#the-emergency-sheet) (open the primary
   vault with its master password, key file and repository key).

Your vaults on GitHub stay as they are. The primary vault keeps this
machine's device record: paired again under the same name, the new record
replaces the old one (its old keys and what it signed with them go with
it).
The service has a new identity key, which the app pins when it starts it;
a `tsm` that pinned the old one shows "The service's identity changed":
remove its pin (`tsm trust --remove`) and compare the new words. Once the
machine is set up again, you may delete the folder the old setup was moved
to; the message names it.

### Unlock

![Settings: Unlock with a PIN and Touch ID](images/settings-unlock-light.png)

**Unlock** holds the quick unlock (see [Unlocking with a
PIN](#unlocking-with-a-pin)):

- the PIN's state: "No PIN: only the master password undoes a lock.",
  "The PIN is on: 5 attempts left", or that it is typed once more since
  the service restarted;
- "Set a PIN" (at least 6 characters, letters allowed; typed twice in the
  dialog "Set the PIN"), "Change the PIN", "Type the PIN" (after a
  restart), "Remove the PIN";
- "Unlock with Touch ID after a lock" (or Windows Hello; macOS and
  Windows);
- what each way survives: idle and screen locks yes; a restart, "Lock
  completely", 5 wrong PINs and 7 days after the master password no.

The PIN lives in the service's memory only; the device settings keep only
the switch that it is on.

### This app

**This app** (kept in its preferences): "Language" (see
[Language](#language)), "Keep the window out of screenshots
and screen sharing" (Linux cannot), "Check passwords against known
breaches" (the [breach check](#the-breach-check), on by default), "Start
the app at login, in the tray"
(macOS: a login item; Windows: the `Run` key of your user; Linux: an
autostart entry in `~/.config/autostart`),
on a Mac "Look for other builds that start at login…" (macOS asks for an
administrator's password to read the login items; see
[Other builds](#other-builds-of-tom-secrets-manager-start-at-login)),
and "Stop the service" (programs then get no secrets until it is started and
unlocked again).

### Auto-type and quick access

**Auto-type and quick access** (kept in this app's preferences): whether
auto-type works here, with "Grant…" for macOS's Accessibility permission,
and the two hotkeys (see [Quick access and
auto-type](#quick-access-and-auto-type)).

### Integrations

**Integrations** set up this user's tools on this machine to take their
secrets from the vaults: "ssh
uses the ssh-agent" (`IdentityAgent` in `~/.ssh/config`; "For the hosts"
takes ssh `Host` patterns, written when you press Enter or leave the
field) and "git asks Tom Secrets
Manager for credentials" (`credential.helper tsm` in `~/.gitconfig`, and
`git-credential-tsm` beside `tsm`), "AWS profiles take their keys from
Tom Secrets Manager" (a profile and the reference of its key entry, "Add";
each profile listed with its reference and a button to remove it) and
"Docker asks Tom Secrets Manager for registry logins" (a registry, "Add",
"For every registry"; `docker-credential-tsm` beside `tsm`) and "Office
applications ask Tom Secrets Manager for file passwords"
(`office-credential-tsm` beside `tsm`, no file). Each is a block
between `# >>> tom secrets >>>` and `# <<< tom secrets <<<` (Docker's JSON
has no comments: there the app's own entries are its block); switching off
removes it, and nothing outside it changes. What is not right is said, for
example that the folder of `tsm` is not on `PATH`, so git does not find the
helper.
At every start the app checks that the blocks still name this machine's
agent and helper, rewrites one that does not, and tells you.

![Settings: Integrations](images/settings-integrations-light.png)

### Browsers and the browser extension

Under **Browsers** each browser found for your user (Chrome, Chromium, Edge,
Brave, Firefox) has a switch: on, the app writes the browser's
native-messaging manifest `net.tom.secrets.json` (on Windows also its
registry value), which lets the Tom Secrets Manager browser extension start
the browser host `tsm-browser-host` that ships beside the service; off
removes it. A Linux browser installed as a Flatpak or a Snap is named but
not offered: its sandbox cannot start the host. At every start the app checks
that each manifest still names its own host (after an update or a move it
rewrites it and tells you). The extension's "Open Tom Secrets Manager"
brings the app to the front.

**Which extensions are admitted.** The browser names the extension that
started the browser host, and the service reads that name from the host's
own command line. Only the published extension is served: from the Chrome
Web Store or Edge Add-ons, Firefox's, and the app's own Safari extension.
Any other extension is refused, the development build included: its
signing key is in the source repository, so anyone can build an extension
with its id. A grant names the browser and the extension, so a grant you
gave the published extension never covers another extension in the same
browser. One case the id cannot tell apart: in Firefox, an add-on you load
by hand as a temporary add-on (about:debugging) under the product's id
passes as the extension. Load the extension only from Mozilla's add-ons
site, and never load a temporary add-on someone sends you.

The service also reads the browser's own command line and refuses a
browser under remote control (started for automated testing or with a
debugging port open) or one started with an option that runs another
program in its place: such a browser could be driven by a program rather
than by you. A browser whose command line cannot be read is refused too.

**The development extension.** Only a development build of the app and
the service (compiled with `-Dtsm.development=true`) offers **"Trust the
development extension"** under Browsers ("Development builds only. Its key
is public: any extension built with it gets the same id."). While it is
on, the section says in red that this machine trusts the extension's
development build; turn it off when you are not developing the extension.
A release build never shows the switch and never admits that extension.

**The browser extension** (Chrome, Chromium, Edge, Brave, Firefox) and
**Safari** (macOS, the team-signed app, which carries the extension): with
the extension installed and its browser switched on here, the shield at a
login field, Ctrl+Shift+L (Command+Shift+L on macOS), the context menu or
the toolbar button opens the site's logins; nothing is filled until you
pick one. A sign-up form gets a suggested password, a new login the bar
"Save in Tom Secrets Manager?" (saved under [Proposals](#proposals)), and a
site's passkey request the extension's own list. The first time, the app
asks you to approve the browser ("The browser extension asks for logins",
see [Approvals](#approvals)). Installing it per browser, every step and
what the list can say are in the
[browser extension's user guide](../../tom_secrets_browser/doc/user_guide.md).
Safari's extension comes with the release's DMG and the Homebrew cask (a
build from the sources has none): switch it on in Safari › Settings ›
Extensions. Like every browser it reaches the service only when that runs
on its own (Settings › This machine › "Run the service on its own"), not
the app's own service. Passkeys in Safari go through Password AutoFill
(below).

### Password AutoFill and passkeys on macOS

**Password AutoFill** (macOS): macOS fills logins in apps and Safari through
Tom Secrets Manager's AutoFill provider. Turn it on in System Settings ›
General › AutoFill & Passwords (macOS 15; Passwords › Password Options
before); "Open System Settings" goes there, and the section says whether it
is on. While it is on, the app keeps an encrypted copy of the logins of
your personal and shared vaults on this Mac (never a system vault's),
written after every unlock, edit and sync, and deleted with its key at
the lock: while the app is locked, AutoFill asks you to unlock it. A login
field then offers "Tom
Secrets Manager": Touch ID (or your login password) opens the list of the
site's logins with a search over all of them; the one picked is filled. On
macOS 15 one-time codes are offered too. A copy older than a day is shown
with its age; open the app to bring it up to date. After a new fingerprint
is added, AutoFill asks you to open the app once. The copy holds the
logins of every unlocked realm; with more than one, the list names each
login's realm after its site, and a realm you lock alone drops out of it
([Realms](#realms)). "Fill passwords with Tom
Secrets Manager" off deletes the copy and its key from this Mac.
"QuickType suggestions" (on by default) lets the keyboard suggest the
login of the site: macOS is told the site and the user name, never a
password. The provider cannot save a new login: add it in the app or let
the browser extension propose it. AutoFill needs the team-signed app: the
release's DMG and the Homebrew cask carry the provider; a build made from
the sources has none and says so here.

![Settings: Password AutoFill](images/settings-autofill-light.png)

**Passkeys** (macOS 14 and later) go through the same provider:

- **Signing in.** When a site asks for a passkey, macOS offers Tom Secrets
  Manager. Touch ID opens the site's passkeys from your personal and shared
  vaults, and the one you pick signs you in. QuickType suggests them too.
- **Creating one.** When a site creates a passkey, choose Tom Secrets
  Manager and answer "Save" after Touch ID. The passkey works from this Mac
  at once.
- **Into a vault.** The app puts the new passkey into a vault the next time
  it is unlocked or syncs. It goes into the login of that site and user
  name, else into a new login, in the vault that holds the site's login.
  When no vault holds one and more than one personal or shared vault may
  take it, nothing is chosen for you: the passkey waits on the
  [Proposals](#proposals) screen for "Choose its vault…" (and works from
  this Mac meanwhile). With one such vault it goes there. From there every
  device has it. Settings › Password AutoFill says this rule and how many
  passkeys wait.
- **Kinds.** Tom Secrets Manager makes ES256 and Ed25519 passkeys. A site
  that offers neither is told so.
- **Never for clients.** A passkey is never given to a client, `tsm` or the
  browser extension.

### Windows passkeys

**Windows passkeys** (Windows 11 24H2 and later, the app installed from its
MSIX package): Windows' own passkey dialog offers the passkeys of your
personal and shared vaults (never a system vault's), in every browser and
app. Its own [user guide](../../tom_secrets_passkey_plugin/doc/user_guide.md)
has every step.

The section reads "Tom Secrets Manager is not added to Windows.", then
"Added to Windows. Turn it on in Windows Settings › Accounts › Passkeys ›
Advanced options.", then "Added to Windows and turned on":

![Windows passkeys: not added](images/settings-winpasskeys-notadded-light.png)

![Windows passkeys: added, not turned on](images/settings-winpasskeys-off-light.png)

![Windows passkeys turned on](images/settings-winpasskeys-on-light.png)

- **Turning it on.** "Add to Windows" adds Tom Secrets Manager to Windows.
  Then turn it on in Windows Settings › Accounts › Passkeys › Advanced
  options; the section says whether it is on. "Remove from Windows" takes
  it out again.
- **What Windows knows.** After every unlock and change the app tells
  Windows the passkeys' names (site, user name, entry title), never a key,
  of every unlocked realm: with more than one, each title ends with its
  realm (`Mail · work`). The section says how many Windows lists.
- **Signing in.** Windows' dialog lists the site's passkeys; pick yours.
  The first time, the app asks "Windows asks for passkeys"; "Always" means
  it does not ask again, and later sign-ins show only Windows' dialog.
- **Creating one.** Choose Tom Secrets Manager in Windows' dialog. The app
  asks "Save a passkey for …?" every time, and keeps the passkey in a
  vault, from where every device has it: the vault holding a login of the
  site, else the one you choose in that prompt.
- **Locked.** With the vaults locked, Windows says the passkey provider is
  locked: unlock the app and try again.

### Shared by every device

**Shared by every device**: the configuration kept in the primary vault
(`tsm.config`): the dimensions in priority order and the files per
environment, edited as YAML and saved with "Save in the primary vault".
Every device reads it, so an edit is written only by that button: beside it
"Not saved: every device still reads the saved version" or "Saved: this is
what every device reads" tells which. For example (demo values):

```yaml
dimensions:
  - name: host
  - name: env
    default: dev
stores:
  prod:
    - name: prod
      github: {repository: owner/vault, path: prod.kdbx}
```

## Language

The app is written in English, German, French and Spanish. It starts in
the system's language when that is one of the four, else in English. To
choose another, use **Language** on the First run's first page or in
Settings › This app (the settings search finds it as "language" or
"Sprache", "langue", "idioma"). The choice applies at once, without a
restart: every screen and an open dialog show the new language, and what
you typed stays. It is kept in this app's preferences (`app.language`).

The parts outside the app follow the system's language, since they cannot
read the app's choice: the AutoFill list on macOS, the browser extension
(the browser's language), the menu bar's standard items, the system's own
dialogs (Touch ID, Windows Hello, the file pickers) and the passkey plugin
on Windows as Windows shows it. The German, French and Spanish texts are
machine-made translations and may still read awkwardly in places.

## Status

![The Status screen](images/status-report-light.png)

**Status** shows the service ("Running since", "Version and protocol",
"Identity", "Device key", "Lock mode", "Admins attached"), each vault with its
state, source, last fetch and changes not yet on GitHub, the approval links, and
the hardening the service achieved. "Fetch every vault now" pulls the GitHub
vaults at once.

**"Identity"** is the service's identity key, shown as eight words. The
app and `tsm` remember it and talk only to the service that proves it
holds this key; your other devices show the same words for this machine in
their Pairing screen. "New key…" gives the service a new identity key: the
old key vouches for the new one, so the app and `tsm` on this machine
follow by themselves, and the words your other devices show change after
their next sync. You need this only when you think the key file in the
service's data directory was copied.

**"Device key"** is this device's key for its slot in the vaults with
per-device keys, shown by its id; "Copy" puts the whole key on the
clipboard. Another of your devices needs it only when its Pairing screen
lists this one with "no device key yet": paste it there in "Set its device
key…". It appears after the service's first unlock.

**Approval links** lists every paired machine this one approves for
("Approving for bigbeast") and every machine that approves for this one
("server1 approves for this machine"), each connected, waiting or
unreachable, over the network or the VPN or through the relay server. A
relay that refuses the link (no instance token, or too many links for the
token) reads as unreachable, with the relay's reason.

## Changing the look (advanced)

The app's colours, text sizes, corner radii and spacing come from its theme
file, which ships with the app. On a desktop you can change any of them with
a **theme overrides file**, read when the app starts; nothing in Settings
edits it.

- **Where it is:** `theme.json` beside the service pins:
  `~/.config/tsm/theme.json` (macOS, Linux;
  `$XDG_CONFIG_HOME/tsm/theme.json` when that is set),
  `%APPDATA%\tsm\theme.json` on Windows, `$TSM_CONFIG_DIR/theme.json` when
  that is set.
- **What it holds:** only the values you change, in the shipped file's
  layout. The file has a section per look (`light`, `dark`) and one both read
  (`shared`); your values are laid over the shipped ones key by key, so
  everything you leave out stays as shipped. Colours are written
  `#AARRGGBB` (alpha first) or `#RRGGBB`.
- **What can be changed:** the scheme's seed colour and any of its roles
  (`colorScheme.seed`, `colorScheme.primary`, ...), the text styles
  (`textTheme.bodyMedium`, ...; `monospace` for keys and codes), the vault
  colours (`vaultPalette`), the entry types' colours (`typeColours`), the
  status colours (`status.success`, `status.warning`), the spacing scale
  (`spacing.xs` ... `spacing.xxl`), the corner radii (`radius`) and how
  read-only and unavailable controls are dimmed (`tomTheme.readonly`,
  `tomTheme.disabled`).
- **A mistake:** a file that is no JSON object is ignored and the app starts
  with the shipped look; remove the file to go back to it.

For example, a purple scheme with a darker blue for the first vault colour:

```json
{
  "light": { "colorScheme": { "seed": "#FF6A1B9A" } },
  "dark": { "colorScheme": { "seed": "#FF6A1B9A" } },
  "shared": {
    "vaultPalette": ["#FF0D47A1", "#FF8E24AA", "#FF00897B", "#FFF4511E",
                     "#FF3949AB", "#FF7CB342", "#FFD81B60", "#FF6D4C41"]
  }
}
```

A list (the vault colours) replaces the shipped list as a whole. The shipped
file is `tom_secrets_ui`'s `lib/resources/theme/tom_secrets_ui_theme.json`. The
phone has no overrides file.

## Troubleshooting

### "Another copy of Tom Secrets Manager is running"

Only one copy of the app runs at a time. When you start one while another
build runs (another path or another version: an old development build that
is still a login item, an older install), the app does not hand over to it.
It names the running one ("Another copy of Tom Secrets Manager is running:
*its path*, *its version*. Quit it?"):

- **"Quit it and start this one"** ends the other copy and starts this one.
  When the other copy does not end, quit it from its icon in the menu bar or
  tray, then start this one again.
- **"Keep it running"** leaves it; this copy ends.

The same build started again just brings its window to the front.

### "Other builds of Tom Secrets Manager start at login"

Every build of the app registers itself to start at login. On Windows and
Linux the app looks for the login items of other builds at the start. On a
Mac, reading the login items asks for an administrator's password, so the
app looks only when you click **"Look for other builds that start at
login…"** under Settings › This app (it also finds those of before the
app's rename, and says when there is none). Either way it names them in a
banner:

- **"Remove them"** removes them. On a Mac an app can remove only its own
  login item: a build from 0.1.36 on is started briefly to remove its own;
  an older build is listed afterwards with "Open Login Items", which opens
  System Settings › General › Login Items, where you switch it off.
- **"Keep them"** keeps them; they are not offered again.

### A vault says "offline"

GitHub is not reachable, or the GitHub token expired. The vault is served
from the copy held. By default ("offline, changes wait in memory") a
change is kept in memory and written when GitHub answers; it is lost if the
service stops or locks first. With the offline cache on ("offline copy")
the vault opens read-only and a change cannot be written ("The vault is
served from the copy held"). A copy older than a week is flagged as
possibly out of date. When the network is back, "Fetch every vault now" on
the Status screen; when the token expired, renew it on [Keys](#keys).

### The unlock waits for GitHub

The vaults are kept in memory only, so a service that started again has
no copy of the primary vault: it cannot be unlocked until GitHub answers
("GitHub cannot be reached, and this device keeps no copy of the primary
vault"). Unlock again once the network is back. To start without GitHub,
turn the offline cache on in [Settings](#settings).

### "This device holds no key that opens the primary vault's file"

The primary vault is outer encrypted, and the repository key this device
kept in its keychain is gone. The Unlock screen then shows a field
**Repository key (or recovery key)**: type or paste the repository key from
the [emergency sheet](#the-emergency-sheet), or, for a vault with per-device
keys, its recovery key, and unlock. A repository key that opened the vault
is kept in the keychain again, so the next unlock takes the master password
alone; a recovery key is never kept (give this device its own key again
from another device's Pairing screen). "Wrong master password, or the vault
has a key file this device does not hold" means the same for the key file:
choose it from the emergency sheet in the key file field.
Without the emergency sheet, or to start anew, the Unlock screen then
offers **"Set this machine up again…"**
([Setting this machine up again](#setting-this-machine-up-again)).

### "The vaults are now kept in memory only"

Shown once when this device's offline copies were deleted because the
offline cache is off. Settings › "Keep the last fetched vault files on this
disk as an offline cache" turns it on again.

### A vault says "its key changed on another device"

Someone rotated the vault's key, and this device does not have the new one
yet. During the migration period the vault is served read-only from the
copy this device had, so you can still read it; a change cannot be written.
The new key comes with the primary vault, a shared vault's recipients file
(read again at the next start) or pairing; then the vault opens as usual.

### "GitHub refused the token" or "The token does not see the repository"

The token is mistyped, expired or revoked, or it was made without the
repository. Make a new fine-grained token with the repository selected under
Repository access and Contents: Read and write, and renew it on
[Keys](#keys). "The token may read the repository but not write to it"
means it lacks Contents: Read and write.

### "The vault changed meanwhile"

When another device saved the vault first, the app merges your change into
the file as it is now and saves again by itself; both changes are kept. Only
when that fails too do you see this message. Your change is not lost: it
stays in the editor and in the vault on this device, and the vault browser
lists the vault with "your change is not saved" and **Save again**. A change
another device makes meanwhile is merged into yours, not read over it. A
lock loses a change not saved yet. Saves of one vault go one after the
other, so two quick saves never refuse each other.

### "The branch on GitHub was rewritten"

Someone replaced the history of the vault's branch on GitHub (a force push)
other than by the app's own history cut. The app refuses to save and does
not read the vault again until you choose: open the vault's menu "The
rewritten branch…" (or "Choose…" on the Status screen):

![The branch on GitHub was rewritten: take the file or merge this copy](images/rewritten-question-light.png)

- **"Take the file on GitHub"**: follow the rewritten branch as it is; your
  refused change is dropped (make it again if needed);
- **"Merge this copy over it"**: merge this machine's copy, your change
  included, into the file on GitHub and commit it on top; fields changed on
  both sides wait under [Conflicts](#conflicts);
- **"Later"**: decide another time.

### "An older file was put back"

Every save raises a vault's version, which lies inside its encrypted file,
and this machine remembers the highest version it has seen of each vault
(a machine set up by pairing starts with the giving machine's). When the
vault's file is older than that, someone who can write its GitHub
repository or its folder put an earlier file back: no one holding the
vault's keys ever writes an older version. The vault's row and Status say
"an older file was put back", a notification says it once, and the app
serves the copy this machine holds and writes nothing to the vault until
you choose (the vault's menu "The older file…", or "Choose…" on the Status
screen). The question "*vault*: an older file was put back" names the
version found and the version this machine knew:

![An older file was put back: keep this machine's copy or take it](images/rolledback-question-light.png)

- **"Keep this machine's copy"**: write the copy this machine holds back
  over the older file, as a new version. A machine that only opened the
  vault after the older file was put back holds no newer copy and says so:
  keep it on a machine that has one.
- **"Take the older file"**: follow the older file as it is, when you
  restored it yourself; changes made since are gone from the vault.
- **"Later"**: decide another time.

If you did not restore the vault, check who can write its repository and
renew its tokens. Grants of programs end after a year unless used, and a
grant you revoked stays revoked on this machine whatever the vault says.

### "The server showed devices different versions"

Every version a device takes or writes of a vault on a tsm server is
signed, and the server keeps a log of them whose state it signs. Your
devices compare what they were shown, over the approval link and through
the server's log. When the server showed two devices different versions,
or its log does not agree with what a device verified before, someone who
runs or controls the server may be hiding one device's changes from
another. The vault's row and Status say so, a notification says it once,
and this device writes nothing to that vault (or to every vault of the
realm, when the log itself disagrees) and keeps serving the copy it
verified last. The vault's menu "The versions the server showed…", or
"Choose a version…" on the Status screen, shows what each device was
shown:

- **"Keep this one"**: write that version over every other as a new
  version; the other versions' changes are not merged in;
- **"Keep this device's copy"**: the same with the copy this device holds,
  the usual choice unless another device has the changes you need;
- **"Later"**: decide another time.

Writes go on once a version is kept.

### "Wrong master password or key file"

Check the password and that the key file is the vault's current one (after a
rotation, the new one).

### "This is not your secrets service"

Before the app sends anything to the service, your master password
included, it checks who answers: the service's runtime directory and
socket are yours alone, the process answering runs as you, and it is the
service that came with this app (or the one `TSM_SERVICE` names). When one
of these fails, the screen names it, says what to do and that nothing
was sent; it has no password field:

![This is not your secrets service](images/servicegate-untrusted-light.png)

- **The directory or socket belongs to another user** (or is a link):
  another user's files are where your service would be. This can happen on
  a shared Linux machine. Do not enter your master password anywhere on
  that machine until the directory named is gone; set `XDG_RUNTIME_DIR` to
  a directory of your own and start the service again.
- **The directory or socket is open to others**: close them (`chmod 700`
  on the directory, `chmod 600` on its sockets) and choose "Look again".
- **The process answering runs as another user**: find out what runs under
  the process id named. Do not enter your master password.
- **The process answering is not the service expected**: another program,
  or a service installed elsewhere, answers. If it is a service of yours,
  start the app that belongs to it, or name the service in `TSM_SERVICE`.
- **The service is older than this app** and has no identity key: stop it
  (Settings › "Stop the service" in the app that belongs to it, or
  `tsm stop`) and start the service that came with this app.

"Look again" checks once more.

### "Is this your secrets service?"

Every secrets service has an identity key of its own, and the app talks
only to the service whose key it knows. It learns the key by itself when
it starts the service, when the machine is set up by pairing, and from
your other devices. This screen appears when a service is already running
that the app did not start and has no key for, for example one started
with `tsm start` in a terminal by an older version, or after you removed
the app's settings.

The screen shows the service's identity as eight words. Nothing was sent
to the service yet, and there is no password field.

![Is this your secrets service? Its eight words to compare](images/servicegate-unpinned-light.png)

**To trust it:**

1. Find the words for this machine somewhere you trust: the Pairing screen
   of the app on another of your devices ("Paired devices", "service
   identity"), or what `tsm status` printed on this machine earlier.
2. Compare them with the words on the screen.
3. When they are the same, choose "The words are the same: trust it". The
   app remembers the key and goes on to the unlock.

When the words differ, or you have nothing to compare with and did not
start a service yourself, do not trust it: stop the service (`tsm stop`,
or end its process), choose "Look again", then "Start the service".

### "The service's identity changed"

The service that answers presents another identity key than the one the
app remembered for this machine. The screen names both: the words it
remembered and the words of what answers now. The app sent nothing, and
it offers no way to enter your password anyway.

![The service's identity changed: the remembered and the new words](images/servicegate-keychanged-light.png)

- **You set the service up anew**, restored or replaced its data
  directory, or removed `service-identity.json`: choose "I set this
  service up anew: compare the new identity". The app forgets the old key
  and shows the new words to compare, as above.
- **You did none of that**: something else answers in the service's place.
  Do not enter your master password. Find out which process holds the
  service's socket (`service.json` in the runtime directory names its
  process id), stop it, and start the service from the app.

### "The service accepts no admin from this app here"

The app must be installed beside the service it talks to, named in the
service's bootstrap, or (a service installed on its own) named in its
install record, which the app does at its start; that service admits it
from its next start. Start the app from the installed folder rather than
a copy elsewhere, or stop the service and open the app again.

### A program waits and no prompt appears

Look under Clients › "Approvals". On a machine without the app, the program
shows an approval code: answer it from your desktop under Clients ›
"Waiting on a server" (with the watch on), or under Clients › "Approval
code".

### Pairing does not connect

Allow the app through the firewall when asked; on a VPN, type the address
the giving machine shows; on Linux the network discovery needs
`avahi-daemon` running. The code works once and the window closes after
five minutes: open a new one.
