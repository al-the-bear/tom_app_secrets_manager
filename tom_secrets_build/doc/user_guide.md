# The build and release tool: maintainer's guide

This guide is for the maintainer who checks, builds and releases the Tom
Secrets Manager with `tom_secrets_build`: what its manual CI does, how to
run it, how to read what it says, and how a release is made, signed and
published. The package's [README](../README.md) is the reference for every
stage's details.

The blocks starting with `$` are real runs, shortened (`…`), with the
repositories cloned side by side under `/home/demo/src`.

## Contents

- [A manual CI](#a-manual-ci)
- [Getting the three repositories](#getting-the-three-repositories)
- [The stages](#the-stages)
- [Texts, theme and authorization](#texts-theme-and-authorization)
- [Reading what it says](#reading-what-it-says)
- [Making a release](#making-a-release)
- [Signing](#signing)
- [Publishing to tom_binaries](#publishing-to-tom_binaries)
- [When a check is red](#when-a-check-is-red)

## A manual CI

`tom_secrets_build` analyzes and tests every package of the product's three
repositories, runs the licence-boundary, conformance, standalone and
documentation checks, and builds the releases. It runs one step after
another and keeps every log.

**A person starts it, from a clone.** There is no CI on GitHub: Actions is
switched off for the product's repositories, and nothing schedules a run
(no workflow, crontab, launchd agent, systemd timer or git hook). The
reasons:

- the product's builds need machines GitHub's runners are not: a Mac with
  Xcode, a Windows machine with the Windows SDK, a Linux desktop, real
  keychains and a running secrets service for the integration suites;
- the signing keys stay on the maintainer's machines;
- a run is something a person decides on and reads, not a background job.

## Getting the three repositories

**To set it up:**

1. Clone the three repositories side by side:

   ```sh
   mkdir -p ~/src && cd ~/src
   git clone https://github.com/al-the-bear/tom_app_secrets_manager.git
   git clone https://github.com/al-the-bear/tom_secrets_manager.git
   git clone https://github.com/al-the-bear/tom_secrets_clients.git
   ```

2. Install the Flutter SDK (it brings Dart). For the stages that need them:
   Node.js 20 or later with npm, Python 3 with `jsonschema`, Go, Rust with
   `cargo` and `clippy`, a JDK 16 or later, CMake 3.16 or later with a C
   compiler; Docker for `:relay` and `:system`; the Android SDK for
   `:mobile`.
   And buildkit 1.119.0 or later (tom_build_kit), which runs the CI as the
   pipeline `ci` of this folder's `buildkit.yaml`: in the workspace it is
   in `tom_binaries`, elsewhere `dart pub global activate tom_build_kit`.
3. Run it from `tom_app_secrets_manager/tom_secrets_build`:

   ```sh
   cd ~/src/tom_app_secrets_manager/tom_secrets_build
   buildkit :pipeline ci -- --help
   ```

   The same command in PowerShell and in cmd.exe on Windows.

Elsewhere than side by side, name the two other repositories in
`tom_secrets_build/repositories.yaml`:

```yaml
secrets_manager: ../../other/tom_secrets_manager
secrets_clients: ../../other/tom_secrets_clients
```

A repository that is not found is a red step of every stage.

## The stages

This diagram shows the stages in the order `:all` runs them, and the three
that only run when named.

![The stages](images/diagrams/user_guide/1-stages.svg)

<!-- diagram 1-stages
```mermaid
flowchart LR
  subgraph all[":all, in order, past a red"]
    analyze[":analyze"]:::step
    test[":test"]:::step
    integration[":integration"]:::step
    keychain[":keychain"]:::step
    licences[":licences"]:::step
    conformance[":conformance"]:::step
    standalone[":standalone"]:::step
    resources[":resources"]:::step
    docs[":docs"]:::step
  end
  subgraph named["Only when named"]
    release[":release"]:::step
    mobile[":mobile"]:::step
    relay[":relay"]:::step
    system[":system"]:::step
  end
  analyze --&gt; test --&gt; integration --&gt; keychain --&gt; licences
  licences --&gt; conformance --&gt; standalone --&gt; resources --&gt; docs
```
-->

| Stage | What it does | Run it |
| --- | --- | --- |
| `:analyze` | analyzes and builds every package: Dart, npm, Cargo, CMake, Maven, Go, Python, and on macOS the AutoFill provider's target | after every change |
| `:test` | every package's tests | after every change |
| `:integration` | the integration suites against the real service | before a release; after a change to the service or `tsm` |
| `:keychain` | macOS: no keychain item of a test's service left in the login keychain; Windows and Linux: your own items (`tom-secrets-manager/*`) unchanged since before the suites, the tests' scratch items deleted | after the suites (in `:all`) |
| `:licences` | the licence-boundary check | after a dependency changed |
| `:conformance` | every client against the protocol's case tables | after a change to the protocol or a client |
| `:standalone` | nothing in the tracked files depends on the maintainers' workspace | before every push |
| `:resources` | the apps' assembled texts and authorization files (`buildkit :tom-resources --check` in both apps) are current; `:release`, `:mobile`, `:deb`, `:store` and `:ios-store` assemble them before they build | after a change to a package's `lib/resources/` or an app's `buildkit.yaml` or `auth_policy.yaml` |
| `:docs` | the documentation check: diagrams, links, line length, the configuration reference | after a change to a document |
| `:all` | the nine above, in order, going on past a red one | before a release, and whenever unsure |
| `:release` | the release of the platform it runs on | to make a release |
| `:mobile` | the Android app's signed APK | to release the mobile app |
| `:relay` | the relay server's container image | to deploy the relay |
| `:system` | the Linux system install, checked as root in a container | after a change to the system install or the service's start |

Several stages can be named at once (`buildkit :pipeline ci -- :standalone
:docs`); they run in the order given. `buildkit :pipeline ci` takes a while;
while working, run the stages the change touches.

## Texts, theme and authorization

The apps show no text written in code: every text is an element of a
package's resource file, and every element the user acts on is declared for
the UI authorization (the workspace guidelines `i18n.md` and
`ui_authorization.md`).

- **Where they live:** `tom_secrets_ui/lib/resources/tom_secrets_ui_en.json`
  (the texts) and `tom_secrets_ui_auth.json` (the protectable elements, with
  their tags), `tom_secrets_desktop/lib/resources/` and
  `tom_secrets_mobile/lib/resources/` likewise for the apps' own code; the
  theme in `tom_secrets_ui/lib/resources/theme/tom_secrets_ui_theme.json`.
- **What an app ships:** `buildkit :tom-resources` assembles each app's
  `assets/resources/<app>_en.json` and `<app>_auth.json` from the packages
  it mounts (`ui`, `desktop` or `mobile`, `tom_credentials_ui`,
  `tom_sync_ui`) and its `auth_policy.yaml`, which
  grants every element `full`. The assembled files are committed;
  `:resources` checks they are current.
- **What holds them together:** each package's coverage tests
  (`test/i18n_coverage_test.dart`, `test/auth_coverage_test.dart`, run by
  `:test`) fail on a text the code names that the file lacks, a dead entry,
  a wrong parameter, an undeclared element or a user-visible literal left in
  code; `tom_secrets_ui`'s and the phone's `test/viewer_policy_test.dart`
  walk every screen under a restrictive role.

## Reading what it says

Each run prints a header, one line per step as it ends, and as the
program's last line the summary; buildkit adds its pipeline line before and
the pipeline's timing after:

```text
$ buildkit :pipeline ci -- :standalone :licences
pipeline ci (project: /home/demo/src/tom_app_secrets_manager/tom_secrets_build/buildkit.yaml)
tom_secrets_build :standalone :licences
  logs    tom_secrets_build/testlog/20261124-193605
  lock    /home/demo/src/ztmp/flutter.lock
  flutter /home/demo/flutter/bin/flutter
== :standalone — the standalone check over the three repositories' tracked files: …
[standalone] … green +7 (3s)
== :licences — pub get in every package, then the licence-boundary check: …
[licences] pub get … green  (9s)
[licences] tom_app_secrets_manager/tom_secrets_browser/extension npm ci … green  (3s)
[licences] tom_app_secrets_manager/tom_secrets_build npm ci … green  (25s)
[licences] tom_secrets_clients/clients/typescript npm ci … green  (1s)
[licences] tom_secrets_clients/clients/rust cargo fetch … green  (0s)
[licences] tom_secrets_clients/conformance/runners/rust cargo fetch … green  (0s)
[licences] licence boundary … green +32 (3s)
CI GREEN: standalone licences — 8 steps, 0 red, in 47s — logs tom_secrets_build/testlog/20261124-193605

=== Pipeline ci: timing ===
  shell dart run bin/tom_secrets_build.dart %{args}  58.2s
  Total 58.2s
```

- **Each step line:** the stage, the step (a package or a check), green or
  red, the passed tests (`+32`) and the time.
- **The summary line:** `CI GREEN …` or `CI RED …`, naming every red step
  and its log. The exit code is non-zero when any step is red.
- **The logs:** `testlog/<timestamp>/`, one file per step, plus
  `summary.txt` with the step lines and their log files. A log starts with
  the command, its folder and time, holds everything it printed, and ends
  with `[exit <code>]`.

```text
$ cat testlog/20261124-193605/summary.txt
green  standalone  3s  +7  tom_secrets_build/testlog/20261124-193605/standalone.log
green  licences pub get  9s    tom_secrets_build/testlog/20261124-193605/licences.pub-get.log
…
green  licences licence boundary  3s  +32  tom_secrets_build/testlog/20261124-193605/licences.boundary.log
```

**The flutter lock.** Every child process runs under one lock file, so two
runs (or two sessions on one machine) never run Flutter at once; a second
run waits.

## Making a release

A release is made on each platform, from the same commit, with
`buildkit :pipeline ci -- :release`. It builds:

1. the service, `tsm`, and the browser host;
2. the browser extension's store packages (Chromium and Firefox ZIPs);
3. the desktop app, with `tsm`, the service and the browser host in its
   `tsm` folder;
4. the archives: `tom_secrets_manager-<version>-<platform>` (the app) and
   `tom_secrets_tsm-<version>-<platform>` (the tools alone, for a
   server), as `.zip` (`.tar.gz` on Linux), with `SHA256SUMS`;
5. a smoke run: the assembled `tsm` starts and unlocks the assembled
   service on a demo installation, reads its status and stops it. On
   macOS both keep their keychain items in a scratch keychain
   (`TSM_KEYCHAIN`), deleted afterwards: the new build never asks for
   your own `tsm` item, and the run fails if it changed that item or left
   a service item in your login keychain. On Windows and Linux the demo
   installation's items have a name of their own, and the run fails if your
   own items changed.

Everything lands in `tom_secrets_build/release/<version>/` (ignored by
git); the version is `tom_secrets_app`'s.

**To make the release of every platform:**

1. Run `buildkit :pipeline ci` and see it green.
2. On a Mac (Apple silicon): `buildkit :pipeline ci -- :release`, then
   `buildkit :pipeline ci -- :macos-dist` (the notarised DMG and `.pkg`, below).
3. On a Linux x64 desktop: `buildkit :pipeline ci -- :release` (the tray needs
   `libayatana-appindicator3-dev`).
4. On Windows x64: `buildkit :pipeline ci -- :release` (Visual Studio with ATL
   and the Windows SDK 10.0.26100; CMake on `PATH`). It also builds the passkey
   plugin and the MSIX package (below).
5. For the phone: `buildkit :pipeline ci -- :mobile` anywhere with the Android
    SDK; for iPhone and iPad `buildkit :pipeline ci -- :ios-store` on the Mac
    (TestFlight, below).
6. Start the app from each archive once on a clean account and walk the
   First run.

## Signing

**Android** (`:mobile`): the APK is signed with the release key a
properties file names, outside every repository:

```properties
storeFile=/home/demo/keys/tsm-release.jks
storePassword=…
keyAlias=tsm
keyPassword=…
```

```sh
TSM_ANDROID_SIGNING=/home/demo/keys/tsm-android.properties buildkit :pipeline ci -- :mobile
```

Without a complete file the stage is red; it never signs with the debug
key. Keep the key and its passwords backed up: an app signed with another
key cannot update the installed one. The same key signs the app bundle for
Google Play (`release/<version>/tom_secrets_mobile-<version>-android.aab`):
Play App Signing uses it too, and the stage checks the APK and the bundle
carry the same certificate. Upload the bundle in the Play Console (Testing
› Internal testing › Create new release), after raising the build number.

**Windows** (`:release`): the MSIX package is signed with a self-signed
certificate.

1. Make it once, in PowerShell (no administrator needed):

   ```powershell
   .\windows\new_signing_certificate.ps1 -OutDir C:\keys\tsm
   ```

   It writes the `.pfx`, the public `.cer` and a properties file
   (`certificateFile`, `certificatePassword`, `publisher`).
2. Name the properties file when releasing:

   ```powershell
   $env:TSM_WINDOWS_SIGNING = 'C:\keys\tsm\signing.properties'
   buildkit :pipeline ci -- :release
   ```

   Run it in a desktop session on the machine (Remote Desktop counts): over a
   key-authenticated SSH login Windows has no DPAPI credentials and `signtool`
   cannot use the key (`buildkit :pipeline ci -- :signing` warns about it).
   Without a complete file the step `msix signing` is red; the package is never
   left unsigned. The signature is timestamped (`http://timestamp.digicert.com`,
   or the properties' `timestampServer`; `timestampServer=none` for none), so it
   stays valid after the certificate expires. The release holds the public
   certificate beside the package, as
   `tom_secrets_manager-<version>-signing.cer`, listed in `SHA256SUMS`.
3. Each machine that installs the package trusts the certificate once, as
   an administrator, with the release's `.cer`:

   ```powershell
   .\windows\install_signing_certificate.ps1 -Certificate <the .cer>
   ```

**macOS**: `:release` signs the app bundle and its tools with the team's
**Developer ID Application** identity, so their signature stays the same
from one build to the next (on a Mac without it, ad hoc, `codesign -s -`,
with a warning). `:macos-dist` then signs it with the team's
**Developer ID Application** identity under the hardened runtime,
notarises and staples it, and packs it into a notarised DMG; `tsm`, the
service and the browser host go into a `.pkg` signed with the
**Developer ID Installer** identity, notarised and stapled. It needs, once
per Mac:

1. both certificates of the team in the login keychain;
2. a notarisation profile:

   ```sh
   xcrun notarytool store-credentials tsm-notary
   ```

   (an App Store Connect API key, or the Apple ID with an app-specific
   password);
3. at the first signing with each identity, the keychain's dialog answered
   with **Always Allow**.

`TSM_TEAM_ID` (default `76GL2352WM`), `TSM_MACOS_SIGNING_IDENTITY`,
`TSM_MACOS_INSTALLER_IDENTITY` and `TSM_NOTARY_PROFILE` (default
`tsm-notary`) choose them; without the identities or the profile the stage
is red and says what is missing. The AutoFill provider and the Safari
extension need the team's provisioning profiles too: the team is named in
`tom_secrets_app/macos/Runner/Configs/Autofill.xcconfig` (`TSM_TEAM_ID`),
and `:analyze` compiles both targets unsigned; the signed release does not
carry them yet.

**Checking a machine** before a release: `buildkit :pipeline ci -- :signing`
lists the identities it holds and whether each is valid, without signing
anything:

```text
ok   Developer ID Application: valid until 2028-01-07 (… (76GL2352WM))
ok   Developer ID Installer: valid until 2028-01-07 (… (76GL2352WM))
ok   notarisation: the notarisation profile tsm-notary answers
```

**iOS/iPadOS** (`:ios-store`): the store build is signed with the team's
"Apple Distribution" identity and the App Store profile "TSM iOS AppStore"
(both on the Mac), and uploaded with an App Store Connect API key:

```sh
export TSM_ASC_KEY_ID=<key id>
export TSM_ASC_ISSUER_ID=<issuer id>
export TSM_ASC_KEY_PATH=$HOME/.tom/apple/AuthKey_<key id>.p8
buildkit :pipeline ci -- :ios-store
```

Raise the build number in `tom_secrets_mobile/pubspec.yaml` (`0.1.0+2`, …)
before each upload. Once App Store Connect has processed the build,
TestFlight offers it to the internal group; answer the export compliance
questions for the build there until the encryption documentation is
settled.

## Publishing to tom_binaries

A release is one GitHub release of the `al-the-bear/tom_binaries`
repository, tag `tom_secrets_manager-v<version>`, with every platform's
archives, the extension's packages, the APK and one combined `SHA256SUMS`.

**To publish:**

1. Gather `release/<version>/` from each platform's machine into one
   folder.
2. Combine the checksums: `cat */SHA256SUMS | sort -k2 -u > SHA256SUMS`,
   and check them with `shasum -a 256 -c SHA256SUMS`.
3. Create the release (a `0.x` version as a pre-release, its notes saying
   the product is in development):

   ```sh
   gh release create tom_secrets_manager-v<version> --prerelease \
     --repo al-the-bear/tom_binaries --title "Tom Secrets Manager <version>" \
     ./*.zip ./*.tar.gz ./*.dmg ./*.pkg ./*.msix ./*.apk SHA256SUMS
   ```

4. Update the Homebrew tap: copy `release/<version>/homebrew/Casks/*.rb`
   (written by `:macos-dist`) into a clone of `al-the-bear/homebrew-tom`,
   commit and push; then `brew update` and
   `brew install --cask al-the-bear/tom/tom-secrets-manager` on a Mac
   (the tap trusted once with `brew trust al-the-bear/tom`).

Before the first release of a component, `tom_binaries`' `LICENSE` needs a
row for it.

## When a check is red

**The licence boundary** (`:licences`) is red when a package's closure
links something it may not:

- a dependency under a copyleft licence (the GPL family), or one whose
  licence it does not recognise, or without a `LICENSE`: replace the
  dependency, or ask its authors; never add an exception for GPL;
- a package other than `tom_secrets_core` declaring `tom_kdbx_store` or
  another KDBX library, or a client, the relay or the build linking KDBX:
  reach KDBX through `tom_secrets_core` only;
- a non-Dart manifest no closure check reads yet (a `go.mod` that requires
  something, a `pom.xml` with runtime dependencies): extend the check
  before adding such a dependency.

The log names the package and what it links. An exception for a
file-level copyleft (as `dbus`, MPL-2.0, on Linux) is named in
`secretsLicenceExceptions` with its reason; the check prints it on every
run and turns red once it is no longer needed: remove it then.

**The keychain check** (`:keychain`, macOS) is red when the login keychain
holds an item of the service (`tsm.service-identity.*`,
`tsm.keys.service.*`) of a data directory other than the user's own: a test
started the real service in a scratch data directory and did not remove
its items. The test's tear-down calls `tom_secrets_client`'s
`tomSecretsDeleteDataDirectoryKeychainItems` for its data directory (the
service tests' `Demo` and `tsm`'s do it for every demo installation).
Delete the items the log names with `security delete-generic-password -s
tom-secrets-manager -a <account>`; deleting reads no secret.

**The standalone check** (`:standalone`) is red when a tracked file would
not build or read right outside the maintainers' workspace:

- a `path:` dependency into another repository: depend on the published
  version instead (publish it first);
- a `pubspec_overrides.yaml`: delete it and publish what it pointed to;
- a path of the maintainers' workspace (its folder names, machine names or
  binaries variable) in code or a document: write it as the user's own
  place, or as a relative path within the repository.

An exception is named in `secretsStandaloneExceptions` with why; it, too,
is printed on every run and turns red once no longer needed.

**Any other red step:** open its log (the summary line names it), fix the
cause, and run that stage again. Never loosen a check or skip a test to
make a run green.
