# Tom Secrets Manager — applications

The applications of the Tom Secrets Manager: the desktop app (a password
manager and the editor for system secrets), the mobile app, the browser
extension, the Windows passkey plugin and the relay server, with the manual
CI and the shared test fixtures. A flat set of packages at the top.

GitHub: `al-the-bear/tom_app_secrets_manager`. The product's other two
repositories are `al-the-bear/tom_secrets_manager` (the core and the secrets
service) and `al-the-bear/tom_secrets_clients` (the protocol, the client
libraries and `tsm`).

## Installing

Each release is a release of the `al-the-bear/tom_binaries` repository on
GitHub (tag `tom_secrets_manager-v<version>`), one archive per platform:

- **macOS (Apple silicon)**, `brew tap al-the-bear/tom`, `brew trust
  al-the-bear/tom` (once), `brew install --cask
  al-the-bear/tom/tom-secrets-manager`; or
  `tom_secrets_manager-<version>-macos-arm64.dmg`: open it and drag the
  app onto `Applications`. The app is signed with the project's Developer
  ID and notarised (the `.zip` holds the same app).
- **Windows (x64)**, `tom_secrets_manager-<version>-windows-x64.zip`: unzip
  into a folder of your choice and start `tom_secrets_app.exe`; or
  `tom_secrets_manager-<version>-windows-x64.msix`, the package Windows
  passkeys need (its certificate trusted first: the desktop app's user
  guide has the steps).
- **Ubuntu and Debian (amd64, arm64)**, from the APT repository at
  <https://al-the-bear.github.io/tom_apt_repository>: its page has the
  key and the one-line `sources.list` setup, then
  `sudo apt install tom-secrets-manager` (the app and `tsm`) or
  `tom-secrets-service` (`tsm` and the service alone, for a server). The
  suite `stable` holds the releases, `testing` the test releases.
- **Linux (x64)**, `tom_secrets_manager-<version>-linux-x64.tar.gz`: unpack
  into a folder of your choice and start `tom_secrets_app`; the tray needs an
  AppIndicator (StatusNotifierItem) host, the keychain a Secret Service
  (GNOME Keyring or KWallet).

`SHA256SUMS` beside the archives holds their checksums
(`shasum -a 256 -c SHA256SUMS` on macOS, `sha256sum -c SHA256SUMS` on
Linux). The macOS DMG, app and `.pkg` are signed with the project's
Developer ID and notarised by Apple; the MSIX package is signed
with a self-signed certificate; the Windows ZIP is unsigned, so Windows may
show SmartScreen's "Windows protected your PC" once (More info › Run
anyway).

The app carries everything it needs: the secrets service and the command
line `tsm` are inside it, in its `tsm/bin` folder (on macOS
`Tom Secrets Manager.app/Contents/Resources/tsm/bin`). To use `tsm` from a
shell, link it onto your `PATH`, e.g. on macOS:

```text
ln -s "/Applications/Tom Secrets Manager.app/Contents/Resources/tsm/bin/tsm" /usr/local/bin/tsm
```

A server without a desktop takes `tom_secrets_tsm-<version>-<platform>` of
the same release: `tsm` and the service alone (`bin/`, `lib/`), started and
unlocked with `tsm start` and `tsm unlock`. On macOS it is also a notarised
installer package, `tom_secrets_tsm-<version>-macos-arm64.pkg` (`brew
install --cask al-the-bear/tom/tom-secrets-tsm`), which puts them into
`/usr/local/tom-secrets-manager/bin` on the `PATH`.

Phones and tablets install the mobile app without an app store: the Android
APK from `tom_binaries`, the iOS build from Xcode under a free personal team.
A phone keeps no copy of a vault and is set up by pairing with the desktop
app ([mobile user guide](tom_secrets_mobile/doc/user_guide.md)).

## First run

On a machine that is not set up yet, the app opens its First run wizard:

1. create a primary vault or open an existing one, on this computer or in a
   private GitHub repository (with a fine-grained personal access token for
   that repository, kept in the OS keychain);
2. optionally protect it with a key file and an outer encryption (each adds a
   key you must keep a copy of: the wizard offers to save one);
3. name the machine and choose its default environment, the vaults it serves
   and when the service locks.

A second machine instead takes "Pair with another desktop": the first
machine's Pairing screen shows a code, and it hands over the vaults and keys
you choose. The wizard then starts the service and unlocks it. The setup is
kept in the app's data directory (`~/Library/Application Support/TomSecretsManager`,
`%LOCALAPPDATA%\TomSecretsManager`, `~/.local/share/tom-secrets-manager`;
`TSM_DATA_DIR` names another).

The [user guide](tom_secrets_app/doc/user_guide.md) walks the wizard and
every screen of the app: the vault browser, system secrets and overlays,
approvals, the import from 1Password and Enpass, keys and their rotation,
pairing, settings and troubleshooting.

## Building from source

Clone the three repositories side by side under their GitHub names:

```text
git clone https://github.com/al-the-bear/tom_app_secrets_manager.git
git clone https://github.com/al-the-bear/tom_secrets_manager.git
git clone https://github.com/al-the-bear/tom_secrets_clients.git
```

With Flutter 3.38 or later on the `PATH`:

```text
buildkit -p tom_secrets_build :pipeline ci -- :release
```

builds the app for this platform with `tsm` and the service inside it, and
writes the release archives to `tom_secrets_build/release/<version>/`. Where
the other two repositories are elsewhere,
`tom_secrets_build/repositories.yaml` names them (see
[`tom_secrets_build/README.md`](tom_secrets_build/README.md)).

The packages take their dependencies from pub.dev (the core, the service,
the client and `tsm` are there: `tom_secrets_core`, `tom_secrets_service`,
`tom_secrets_client`, `tom_secrets_tsm`, and the Tom UI modules
`tom_ui_support`, `tom_host_ui`, `tom_credentials_ui`, `tom_sync_ui`), or by
path inside one repository, so a clone of this repository builds on its own;
`buildkit :pipeline ci -- :standalone` holds it.

## Packages

| Package | Phase | What it holds |
| --- | --- | --- |
| [`tom_secrets_ui`](tom_secrets_ui/) | A | the shell, screens and state both apps use: the First run wizard, unlock, the vault browser, the entry editor, over ports the host implements |
| [`tom_secrets_desktop`](tom_secrets_desktop/) | A | the desktop host: starting and attaching to the service, tray and menu bar, window, notifications, start at login, screen-capture exclusion, the protected clipboard |
| [`tom_secrets_app`](tom_secrets_app/) | A | the desktop composition root (macOS, Linux, Windows), shipping `tsm` and the service inside its distribution |
| [`tom_secrets_build`](tom_secrets_build/) | A | the manual CI (analyze, test, the integration suites, the licence-boundary, conformance, standalone and documentation checks over every package of the three repositories) and the release build, started by a person (`buildkit :pipeline ci -- <stages>`) |
| [`tom_secrets_testkit`](tom_secrets_testkit/) | A | test fixtures more than one package needs (the scratch folder so far); a dev dependency only |
| [`tom_secrets_mobile`](tom_secrets_mobile/) | B | the mobile app (iOS/iPadOS, Android): the vaults fetched from GitHub into memory, set up by pairing, unlocked with biometrics, system vaults read-only; [user guide](tom_secrets_mobile/doc/user_guide.md) |
| [`tom_secrets_browser`](tom_secrets_browser/) | B | the native-messaging host `tsm-browser-host` (shipped beside the service in the app's `tsm/bin`; the desktop app installs the browsers' manifests) and the WebExtension for Chromium browsers, Firefox and Safari (`extension/`) |
| [`tom_secrets_passkey_plugin`](tom_secrets_passkey_plugin/) | C | the Windows 11 passkey plugin `tsm-passkey-plugin.exe` (C++, CMake): the COM server Windows' passkey dialog asks, through the service's passkey requests, never holding a key; shipped beside the service in the app's MSIX package |
| [`tom_secrets_relay`](tom_secrets_relay/) | C | the optional relay server on `tom_core_server`: the pairing rendezvous, approval links and mailboxes of `age` packages (`tsm:<url>`), token mode by default, the address filters and the denial-of-service blocks |

## Checking it

```text
buildkit -p tom_secrets_build :pipeline ci
```

analyzes and tests every package of the three repositories, runs their
integration suites, and the licence-boundary, conformance, standalone and
documentation checks; see
[`tom_secrets_build/README.md`](tom_secrets_build/README.md).

## Licence

Every package here is BSD-3 (`LICENSE`); `THIRD_PARTY.md` lists the licences
of what the apps bundle. The apps reach KDBX only through
`tom_secrets_core`.

## Documentation

The product as a whole (how the parts fit together, how secrets are kept
safe, the main flows) is explained in the documentation set,
[`tom_secrets_manager/doc`](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/README.md);
start with the [overview](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/overview.md). This repository's user guides:

- the [desktop app](tom_secrets_app/doc/user_guide.md);
- the [mobile app](tom_secrets_mobile/doc/user_guide.md);
- the [browser extension](tom_secrets_browser/doc/user_guide.md);
- [Windows passkeys](tom_secrets_passkey_plugin/doc/user_guide.md);
- hosting the [relay server](tom_secrets_relay/doc/user_guide.md);
- checking, building and releasing: the
  [build tool](tom_secrets_build/doc/user_guide.md).

Help and questions: the [support page](SUPPORT.md); what the apps send
where: the [privacy policy](PRIVACY.md).

The checks and the diagram export of the documentation are in
`tom_secrets_build` (`buildkit :pipeline ci -- :docs`, `tool/render_diagrams.mjs`).

## Design

The design decisions the code and documents cite (`DP-`, `BP-`, `TD-` and
`IDEA-` ids, the `part-…` sections) are recorded in the product's design
document, which is not published with the source. The published contract
between the service and its clients is the protocol document of
`al-the-bear/tom_secrets_clients` (`protocol/protocol.md`).
