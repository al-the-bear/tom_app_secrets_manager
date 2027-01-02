# tom_secrets_build

> Part of the Tom Secrets Manager by Peter Nicolai Alexis Kyaw, BSD-3-Clause.

The manually driven CI of the Tom Secrets Manager, and its release build. It
analyzes and tests every package of the product's three repositories — this
one (`tom_app_secrets_manager`, the apps), `tom_secrets_manager` (the core
and the service) and `tom_secrets_clients` (the protocol, the clients and
`tsm`) — and runs the licence-boundary and standalone checks, strictly one
step after another, keeping every log; `:release` builds the release
archives for the platform it runs on.

Running it — the stages, reading the logs, making, signing and publishing a
release, a red check — is the [maintainer's guide](doc/user_guide.md).

**A person starts it, from the repository.** Nothing schedules it: no launchd
agent, crontab, systemd timer, git hook or GitHub workflow (Actions is
switched off for the product's repositories).

## Getting it

The package is not published (`publish_to: none`): it runs from a clone of
this repository. It needs buildkit 1.119.0 or later (tom_build_kit; in the
workspace from `tom_binaries`, elsewhere `dart pub global activate
tom_build_kit`), the Flutter SDK (3.50 or later, for the apps and
the Dart it carries); `:conformance` needs Python 3 with `jsonschema`, and
the npm packages Node.js with npm, the Python packages Python 3.9 or later
(`python3`; on Windows the `py` launcher), the Go modules and the Go
conformance runner Go (`go` on `PATH`; a module asking for a newer Go
fetches its toolchain), the Cargo packages and the Rust runner Rust with
`cargo` and `clippy`, the Java projects and the Java runner a JDK 16 or
later (`javac`, `java`), the CMake projects (the C client and its runner)
CMake 3.16 or later with a C99 compiler.

## Running it

The CI is the pipeline `ci` of this folder's `buildkit.yaml`; buildkit
(1.119.0 or later) runs it, the same on macOS, Linux and Windows:

```bash
buildkit :pipeline ci                         # every stage of :all, in order, past any red
buildkit :pipeline ci -- :licences            # one stage; several may be named
buildkit :pipeline ci -- --help               # the stages and options
buildkit -p tom_secrets_build :pipeline ci -- :test   # from anywhere in the workspace
```

The words after `--` are the program's arguments (`:all` when none are
given); in this folder `buildkit ci -- :test` is the same. The pipeline's one
step runs `dart run bin/tom_secrets_build.dart <stages>`, which is also how
to run it without buildkit (in a build container, for example):

- **Its Dart:** the shell's `dart` (a login shell on macOS and Linux, so
  `dart` must be on the login shell's `PATH`). When it is not the Dart of a
  Flutter SDK and a Flutter SDK is found (`FLUTTER_ROOT`, else `flutter` on
  `PATH`), the program hands the run over to that SDK's Dart, so every `dart`
  a stage starts belongs to the `flutter` it starts. The Flutter SDK's own
  `dart` sets `FLUTTER_ROOT` to its SDK, so the SDK is the one whose `dart`
  comes first on `PATH`.
- **`pub get`:** `dart run` runs it when the pubspec changed.

The program's last line is the one summary line (`CI GREEN …` or
`CI RED …`, naming every red step and its log); buildkit then prints the
pipeline's timing. The exit code is 0 when every step is green, else 1. The
logs are in `testlog/<timestamp>/`, one per package and step, plus
`summary.txt`. Child processes run under a flutter lock, so two sessions never
run flutter at once.

## Where the repositories are

This repository is found by its `tom_repository.yaml`. The two others are
found, in order:

1. where `tom_secrets_build/repositories.yaml` says (paths absolute or
   relative to this repository's root):

   ```yaml
   secrets_manager: ../tom_secrets_manager
   secrets_clients: ../tom_secrets_clients
   ```

2. in the maintainers' workspace layout (its `buildkit_master.yaml` marks the
   workspace; where it keeps the two, `secretsCiWorkspaceLayout`);
3. cloned side by side with this one under their GitHub names
   (`tom_secrets_manager`, `tom_secrets_clients`).

Log and step names are paths relative to the folder that holds all three.

## Stages

- `:analyze`: `pub get` and `analyze` (infos fatal for Dart packages) in every
  package; `npm ci` and `npm run build` (`tsc` with the package's strict
  settings) in every npm package; `cargo clippy --all-features --all-targets
  --locked -- -D warnings` in every Cargo package; `cmake` configure
  (`-DCMAKE_COMPILE_WARNING_AS_ERROR=ON`) and build into `build/ci` of every
  CMake project (a `CMakeLists.txt` declaring `project(` whose parent has none);
  `javac --release <the pom's maven.compiler.release, else 16> -Xlint:all
  -Werror` over `src/main/java` of every Maven project whose dependencies are
  all test-scoped; `go vet ./...` in every Go module that requires nothing;
  `python3 -m compileall` in every Python package; on macOS the AutoFill
  provider's and the Safari Web Extension's targets (`tom_secrets_app/macos`,
  `TomSecretsAutofill`, `TomSecretsSafari`) compiled with `xcodebuild`,
  unsigned (their entitlements need the team).
- `:test`: every package's suite (without the tags `licence-boundary`,
  `integration` and `standalone`), one full log per package; a package without
  `*_test.dart` is reported skipped; the service's suite gets
  `TSM_RELAY_DIR` (this repository's `tom_secrets_relay`), so its `tsm:`
  vault tests start a tsm server on loopback; `npm ci` and `npm test` in every npm
  package; `cargo test --all-features --locked` in every Cargo package; `ctest`
  in every CMake project, built the same way; in every such Maven project with a
  `src/test/java/**/AllTests.java`, main and test sources compiled the same way
  and `AllTests` run with `java`; `go test -count=1 ./...` in every Go module
  that requires nothing and has `_test.go` files; `python3 -m unittest discover
  -s tests` (with `PYTHONPATH=src`) in every Python package; on macOS `swift
  test` of the AutoFill provider's and the Safari handler's cores
  (`TomSecretsAutofillKit`, `TomSecretsSafariKit`).
- `:integration`: the integration suites against the real service (test tag
  `integration`, left out of `:test`): `tsm`'s builds the service as a binary
  (`dart build cli`), starts it through `tsm start` on demo vaults in a scratch
  data directory, and drives it with `tsm` and the Dart client.
- `:keychain`: on macOS, after the suites, the keychain check
  (`test/keychain_test.dart`, tag `keychain`): no keychain item of the
  service (`tsm.service-identity.*`, `tsm.keys.service.*`) of a data
  directory but the user's own is left in the login keychain (`security
  dump-keychain`, attributes only); on Windows and Linux the user's
  own items (`tom-secrets-manager/*` in the Credential Manager, `service
  tom-secrets-manager` in libsecret; names and dates only, never a secret)
  must be as a snapshot before the first stage found them, and the scratch
  items tests leave (`tom-secrets-manager.<16 hex>/*`) are deleted; skipped
  where the session reaches no OS keychain (Windows over SSH, Linux without
  a D-Bus session) or no stage that starts the service ran before it.
- `:licences`: `pub get` in every package, `npm ci --omit=dev` in every npm
  package that links anything (`npm ci` when it names dev dependencies),
  `cargo fetch --locked` in every Cargo package,
  then the licence-boundary check (`test/licence_boundary_test.dart`, tag
  `licence-boundary`); every non-Dart dependency manifest (`package.json`,
  `Cargo.toml`, `go.mod`, `pom.xml`, `pyproject.toml`, `setup.py`) is red until
  a closure check reads it, except a `go.mod` that requires nothing (its closure
  is the Go standard library, BSD-3), a `pom.xml` whose dependencies are all
  test-scoped (its closure is the JDK; its own licence is checked), a
  `pyproject.toml` that requires nothing (its closure is the Python standard
  library, PSF-2.0; its own licence is checked), a `package.json` with its
  `package-lock.json` (the npm closure check below) and a `Cargo.toml` with its
  `Cargo.lock` (the Cargo closure check below).
- `:conformance`: the client conformance suite of `tom_secrets_clients`
  (`conformance/tool/conformance.py all`): the reference table current, the
  coverage gate, every runner against every case table of the service it
  speaks: the client libraries against the fake secrets service, the
  function libraries (Dart, Go, Node.js, Python, Java) against the fake
  gateway and KMS. A runner without its toolchain is red here (Python 3 with
  `jsonschema` needed, and each runner's toolchain: Dart, Node.js, Python
  3.11 with `venv`, Go, Rust, Java with Maven, CMake). The
  driver and the Python runner speak UTF-8 whatever the console's code
  page, so the stage runs on Windows as elsewhere.
- `:standalone`: the standalone check (`test/standalone_test.dart`), below.
- `:resources`: the apps' assembled resource files are current:
  `buildkit :tom-resources --check` in `tom_secrets_app` and
  `tom_secrets_mobile`, below.
- `:docs`: the documentation check, below.
- `:all`: the stages above, in that order.
- `:release`: not part of `:all`: the release for this platform, below.
- `:store`: not part of `:all`, Windows only, after `:release`: the
  Microsoft Store package, below.
- `:deb`: not part of `:all`, Linux only, after `:release`: the two
  Debian packages, below.
- `:deb-container`: not part of `:all`, any host with Docker: the Linux
  release and its Debian packages built in a throwaway container, below.
- `:macos-dist`: not part of `:all`, macOS only, after `:release`: the
  notarised DMG, the service-only `.pkg` and the Homebrew casks, below.
- `:mobile`: not part of `:all`: the mobile app's Android release, below.
- `:ios-store`: not part of `:all`, macOS only: the mobile app's iOS/iPadOS
  store build uploaded for TestFlight, below.
- `:signing`: not part of `:all`, macOS and Windows: the signing check,
  below. It signs nothing.
- `:relay`: not part of `:all`: the tsm server's container image and its
  SBOM, below.
- `:compose`: not part of `:all`: the Compose kit with MinIO, smoke-tested,
  below.
- `:helm`: not part of `:all`: the Helm chart linted and installed into
  kind, smoke-tested, below.
- `:node-image`: not part of `:all`: the node service's image for
  Kubernetes, for amd64 and arm64, checked, below.
- `:node-kind`: not part of `:all`: the node service end to end in a kind
  cluster, below.
- `:docker-host`: not part of `:all`: the Docker host's service end to end
  on a Docker-in-Docker test host, below.
- `:enclave`: not part of `:all`: the Nitro enclave image, built twice and
  checked to be reproducible, its EIF and measurements, below.
- `:enclave-key`: not part of `:all`, macOS and Linux: the enclave signing
  key, made once, below.

The image stages (`:relay`, `:deb-container`, `:node-image`, `:enclave`)
remove what a successful build replaces, each by its name
(`lib/src/images.dart`, never a prune): the earlier versions' images, and
the builder image a rebuild under the same tag left without a name. An
image a container still uses stays.

- `:system`: not part of `:all`: the Linux system install and the install
  for one user checked in a container, below.
- `:credential`: not part of `:all`: the unattended start from a sealed
  systemd credential on a real systemd in a container, below.
- `:conformance-root`: not part of `:all`: the conformance suite as root in
  a container, below.
- `:object`: not part of `:all`: the tsm server's object storage against
  MinIO and its store on PostgreSQL, in containers, below.
- `:gcs`: not part of `:all`: the tsm server's object storage with its
  Google Cloud workload identity against a GCS emulator, in a container,
  below.
- `:localstack`: not part of `:all`: `tsm sync` into AWS Secrets Manager and
  Parameter Store against LocalStack, in a container, below.
- `:lambda`: not part of `:all`: the Lambda extension in the AWS Lambda
  Runtime Interface Emulator, with its cold start measured, below.

The packages are found, never listed: every directory with a `pubspec.yaml`
(an npm package: a `package.json` with its `package-lock.json`; a Cargo
package: a `Cargo.toml` with its `Cargo.lock`; a Java project: a `pom.xml`
whose dependencies are all test-scoped, or one with its `dependencies.lock`
(each jar's version and SHA-256), compiled and tested against the jars `mvn`
fetches into `build/ci/deps`, which `:licences` checks against the lock; a
CMake project: a `CMakeLists.txt`
declaring `project(` whose parent directory has none; a Go module:
a `go.mod` that requires nothing, or one with its `go.sum`, whose linked
modules' licence files `:licences` reads; a Python package: a
`pyproject.toml` that requires nothing, or one with its `requirements.lock`
(the closure pinned with hashes), which the stages install into its `.venv`
and whose distributions' licence files `:licences` reads) up to four
levels below a repository root, leaving out `example/`, `test/`,
build output, scratch, `node_modules/` and the Flutter platform folders. A
repository that is not checked out is a red step of every stage. The build
stages are the same on every platform; `:release` builds for the one it
runs on.

## The licence-boundary check

For every package, from what it resolves (`.dart_tool/package_config.json`)
and the `dependencies:` of every package it reaches (dev dependencies are not
linked):

- **No copyleft in a closure.** Every linked package carries a permissive
  licence (BSD, MIT, Apache-2.0, ISC, zlib). A GPL family, an unrecognised
  licence or a missing `LICENSE` is red. The closure walk and the
  classification are `tom_test_support`'s `licence_audit.dart`.
- **KDBX through one gate.** Only `tom_secrets_core` declares
  `tom_kdbx_store`; no package declares a KDBX library itself (`tom_kpasslib`,
  `kpasslib`, `tom_kdbx`, `kdbx`); the packages of `tom_secrets_clients`,
  `tom_secrets_relay`, `tom_secrets_browser` and this package link neither
  the store nor the core.

For every npm package (`secretsNpmProblems`): its `package.json` declares
`BSD-3-Clause` and its `LICENSE` is BSD-3; its closure is every entry of
`package-lock.json`'s `packages` but the root and those marked `dev`, and each
is classified by its licence file as `npm ci` installs it under
`node_modules/` (not by the lock's SPDX tag), with the same admitted licences.
The dev dependencies it names in `package.json` (its build and check tools:
esbuild, TypeScript, mermaid-cli, puppeteer) are classified the same way,
each by its own licence file (one that ships none, as puppeteer, by the SPDX
licence its `package.json` declares), not their closures. A package that links
nothing and names no dev dependency needs no install.

For every Cargo package (`secretsCargoProblems`, from `cargo metadata` with
every feature and the lock): its `Cargo.toml` declares `BSD-3-Clause` and,
unless `publish = false`, ships a BSD-3 licence file; its closure is every
crate reached through normal and build dependencies (never dev ones), and
each must declare an SPDX expression the admitted licences meet (an `OR`
needs one side, an `AND` both) and ship a licence file (`LICENSE`,
`LICENSE-MIT`, `COPYING`, ...) with permissive terms.

An exception is named in `secretsLicenceExceptions`, by package, with its
reason; the check prints each one on every run and turns red when one is no
longer needed. One is in force: `dbus` (MPL-2.0, file-level copyleft), which
`tom_secrets_ui`, `tom_secrets_desktop` and `tom_secrets_app` link on Linux
through `flutter_local_notifications_linux` and `bonsoir_linux`, and
`tom_secrets_desktop` itself for the XDG screenshot portal, unmodified
and stated in `THIRD_PARTY.md` with its source; `tom_secrets_mobile` has it
in its closure through `bonsoir` but never builds it into a phone app. Every
other closure is permissive.

## The standalone check

The product builds and is documented without the maintainers' workspace.
Over the tracked files of the three repositories (`git ls-files`):

- **No path dependency into another repository**: a `path:` entry of a
  pubspec's `dependencies`, `dev_dependencies` or `dependency_overrides`
  stays inside its own repository;
- **no `pubspec_overrides.yaml`**;
- **no path of the maintainers' workspace** in code or documents (its folder
  names, its machine names, its binaries variable; `secretsWorkspaceMarkers`).

A place that cannot follow the rules yet is named in
`secretsStandaloneExceptions` (`lib/src/standalone.dart`), by role and path,
with why and the todo that ends it; the check prints each on every run and
turns red when one is no longer needed.

## The resource files

Both apps take their texts and their UI authorization from Tom Core's text
resources (the workspace guidelines `i18n.md` and `ui_authorization.md`).
Each app's `buildkit.yaml` has a `tom-resources:` entry that mounts the
packages it uses, each under a scope (`ui` for `tom_secrets_ui`, `desktop`
or `mobile` for the app's own package, and the Tom UI modules whose
components `tom_secrets_ui` builds in their own scope under their package
names, `tom_credentials_ui` and `tom_sync_ui`), and `buildkit :tom-resources`
assembles from them, into the app's `assets/resources/`:

- the texts, one file per language (`<app>_en.json`), from each package's
  `lib/resources/<package>_<language>.json`;
- the authorization file (`<app>_auth.json`), from each package's
  `lib/resources/<package>_auth.json` and the app's `auth_policy.yaml`.

The packages' own files are where texts, theme and authorization live:
`tom_secrets_ui`'s `lib/resources/tom_secrets_ui_en.json` and
`tom_secrets_ui_auth.json`, its theme
`lib/resources/theme/tom_secrets_ui_theme.json` (an asset of the package, overridden per machine by the theme overrides
file), and `tom_secrets_desktop`'s and `tom_secrets_mobile`'s own pair. Each
package's `test/i18n_coverage_test.dart` and `test/auth_coverage_test.dart`
(`tom_resource_testing`) hold its code and its files to each other, so
`:test` fails on a missing or dead text, a wrong parameter, an undeclared
element or a user-visible literal left in code.

The assembled files are committed. `:resources` fails when one differs from
a fresh assembly (run `buildkit :tom-resources` in the app and commit the
result). `:release`, `:mobile`, `:deb`, `:store` and `:ios-store` assemble
them before they build. The step needs `buildkit` on the PATH; the run puts
its Flutter SDK first on the PATH for it.

## The documentation check

The documentation set of `tom_secrets_manager` (`doc/`, its conventions in
`doc/README.md`) and the user guides (the service's and the relay's
operator guides; the desktop app, the mobile app, the browser extension,
the Windows passkey plugin, `tsm`, and this package's own) are checked by
`:docs`. This package is also an npm package for it
(`package.json`, Node.js 20 or later): its dev dependencies are
`@mermaid-js/mermaid-cli` and `puppeteer`, which downloads the headless
browser both render with at `npm ci`.

- `tool/check_docs.mjs <folders or files>` (`:docs`): every diagram's Mermaid
  source (in its `<!-- diagram <n>-<slug>` comment) and every other code
  block fenced as `mermaid` renders; every diagram's exported SVG and PNG are
  there and current (the SVG's `data-tsm-source` is its source's hash); every
  relative link resolves; no line is over 80 characters (tables, code,
  comments and lines holding only an image or a link excepted).
- `tool/render_diagrams.mjs <folders or files>` exports every stale or
  missing diagram as `<doc dir>/images/diagrams/<document>/<n>-<slug>.svg`
  and `.png`, in the style of enterprise-flutter.dev's diagrams
  (`doc/diagram_style.md`: Mermaid's `base` theme with that palette, then
  the panel, the font stack, `<title>` and `<desc>`). `--force` exports all,
  `--hash` prints each source's hash for a hand-drawn SVG.
- `tool/export_article.mjs <doc folder>` writes the Medium articles of
  `overview.md`, `password_manager.md` and `server_secrets.md`, each as
  `doc/article/<document>.medium.md` with its diagrams' PNGs in
  `doc/article/images/<document>/` (the conventions are `doc/README.md`'s
  "The articles"); `--check`, which `:docs` runs, fails when one is stale
  or `article/` holds anything else. The documentation check leaves the
  generated `article/` folder out.
- `tool/docs_lib.mjs` holds the parsing, the theme, the class set and the
  post-processing; `tool/mermaid_render.mjs` the rendering through one
  browser. `npm test` (`tool/test/docs.test.mjs`) checks a document that
  passes, a diagram that does not render, a stale and a missing export, a
  broken link and a long line, and the export; `tool/test/article.test.mjs`
  the article export, `tool/test/config.test.mjs` the configuration
  check.

## The release

`buildkit :pipeline ci -- :release` builds, for the platform it runs on:

1. the service, `dart build cli` (its executable in `bin/`, `tom_pqc`'s
   native library in `lib/`);
2. `tsm`, and the browser host `tsm-browser-host` (`tom_secrets_browser`),
   `dart compile exe`;
3. the browser extension's store packages, `npm ci` and `npm run build` in
   `tom_secrets_browser/extension`
   (`tom-secrets-browser-extension-<version>-chromium.zip` and
   `-firefox.zip`, the extension's own version, the same on every platform);
   the app, `flutter build <platform> --release`;
4. the release (`bin/assemble_release.dart`): the app with `tsm`, the
   browser host and the service in its `tsm` folder (the layout of
   `tom_secrets_client`'s `distribution.dart`:
   `Tom Secrets Manager.app/Contents/Resources/tsm` on macOS, `<folder>/tsm` elsewhere; on macOS the bundle is signed again,
   inner code first, with the team's Developer ID Application identity,
   or ad hoc with a warning on a Mac without it), `LICENSE` and `THIRD_PARTY.md` with it, and the tools alone for a
   server; archived as `tom_secrets_manager-<version>-<platform>.zip`
   (`.tar.gz` on Linux) and `tom_secrets_tsm-<version>-<platform>…`, with
   `SHA256SUMS`, in `release/<version>/` (ignored by git), the extension's
   packages beside them and in `SHA256SUMS` too;
5. a smoke run: a demo installation (`tom_secrets_desktop`'s
   `tool/demo_installation.dart`), the assembled `tsm` starting and unlocking
   the service beside it, its status read, the service stopped; on macOS
   with a scratch keychain (`TSM_KEYCHAIN`, deleted afterwards), and the run
   fails if the login keychain's `tsm.keys.tsm` changed or a service item of
   the installation is left there; on Windows and Linux the installation's
   keychain is a name of its own (`tom-secrets-manager.<16 hex>`), and the
   run fails if the user's own items changed.

On Windows the release also has the service host, the passkey plugin and
an MSIX package:

- the service host `tom-secrets-service-host.exe`
  (`tom_secrets_service_host`, CMake, Release, warnings as errors) goes
  beside the service in both archives' `bin`: it runs the service as a
  Windows service for `tsm install --system`;
- the plugin `tsm-passkey-plugin.exe` (`tom_secrets_passkey_plugin`,
  CMake, Release) goes beside the service in the app's `tsm\bin`; the
  tools alone do not carry it;
- the app's folder is packed with the manifest and logos of
  `tom_secrets_app/windows/packaging` as
  `tom_secrets_manager-<version>-windows-x64.msix` (`makeappx`). The
  manifest names the plugin as the package's COM server, which Windows
  needs to register a passkey plugin.
- the package is signed (`signtool`, SHA-256) with the certificate
  `TSM_WINDOWS_SIGNING` names, timestamped by its RFC 3161 server (the
  properties' `timestampServer`, default `http://timestamp.digicert.com`,
  `none` for none), and listed in `SHA256SUMS`. Without a complete
  properties file the step `msix signing` is red; the package is never
  unsigned. Windows signs only in a desktop session: a key-authenticated
  SSH session has no DPAPI credentials, and `signtool` cannot use the
  key there (0x80090010).
- the public certificate of that `.pfx` is written beside the package as
  `tom_secrets_manager-<version>-signing.cer` and listed in `SHA256SUMS`:
  what a machine trusts before it installs the package. It holds no
  private key.

The certificate is self-signed:

- `windows\new_signing_certificate.ps1 -OutDir <folder outside the
  repositories>` makes it once (no administrator needed). It writes the
  `.pfx`, the public `.cer` and the properties file (`certificateFile`,
  `certificatePassword`, `publisher`).
- Each machine that installs the package trusts it once: an administrator
  runs `windows\install_signing_certificate.ps1 -Certificate <the .cer>`
  with the release's `tom_secrets_manager-<version>-signing.cer`, which
  puts it into Trusted People.

`windows\check_clipboard_history.ps1` is a manual check for a Windows
desktop session (not over SSH): it places a concealed copy as the app does
and reads the clipboard history, which must not hold it. It replaces what
the clipboard holds with demo text and removes it again.

`windows\in_app_msix_check.ps1` checks the app's own service inside the
MSIX package after `buildkit :pipeline ci -- :release`: it packs a copy of the release's
layout under its own identity (`TomSecretsManagerCheck`, without the
passkey plugin's COM server, so the installed app is left alone), signs it
with `TSM_WINDOWS_SIGNING`, installs it, runs the app's `--check-service`
inside the package over a scratch data directory with a demo bootstrap (the
service started as the app's child, the in-app lock held, no endpoint, the
service ended with its channel), and removes the package again.

The version is `tom_secrets_app`'s. The archives are published as a release of
the `al-the-bear/tom_binaries` repository on GitHub, tag
`tom_secrets_manager-v<version>`, with `SHA256SUMS`.

## The Debian packages

`buildkit :pipeline ci -- :deb` runs on Linux after `:release` and packs what `:release`
assembled (`release/<version>/stage-<platform>/`) into two packages for the
host's architecture (`amd64` or `arm64`), in `release/<version>/deb/`:

- `tom-secrets-service`: `tsm` (also as `git-credential-tsm`,
  `docker-credential-tsm` and `office-credential-tsm` in `/usr/bin`), the
  service and the browser host
  in `/usr/lib/tom-secrets-manager/tsm/bin`, and the systemd user unit
  `tom-secrets-manager.service` (`tsm start` and `tsm stop`), which the
  package does not enable; the system install stays `sudo tsm install
  --system`;
- `tom-secrets-manager`: the desktop app in `/usr/lib/tom-secrets-manager`
  (`/usr/bin/tom-secrets-manager`), its `.desktop` file and icons under the
  application id `de.kyaw.tomSecretsApp`; it depends on the service package
  of the same version.

Both keep the release's layout, the app with `tsm/bin` beside it, so the
app finds the service and the service admits the app. The version is the
app's, with the Debian revision `TSM_DEB_REVISION` (default `1`): `0.1.35-1`.
The libraries come from `dpkg-shlibdeps`; the Flutter plugins' libraries
get `$ORIGIN` as their RUNPATH (`patchelf`). `lintian`, when installed,
must find no error and no warning; the overrides the packages carry
(`/usr/share/lintian/overrides`) each say why.

`buildkit :pipeline ci -- :deb-container` builds them on any host with
Docker: it runs `:release :deb` in a throwaway Ubuntu 24.04 container built
from `linux/Dockerfile.deb` (Flutter, Node.js, the build libraries,
dpkg-dev, lintian, patchelf) for the architecture `TSM_DEB_ARCH` names
(`amd64` or `arm64`, default this machine's), from copies of the three
working trees without build output, and copies the packages to
`release/<version>/deb/` and the container's logs to
`release/<version>/testlog/`, owned by this machine's user. The packages
carry the committed resource files: the container has no resourcekit, the
tool that assembles them, so the stage first checks them on the host
(`buildkit :tom-resources --check` in the app and the mobile app) and stops,
red, when one is stale; assemble and commit them (`buildkit :tom-resources`
in the app) first. In the container the release stages then skip their
`resources` step (`TSM_RESOURCES_CHECKED=1`). The architecture not the host's runs emulated (amd64 on
Apple silicon through Docker Desktop, about 25 minutes). Under emulation
the release's smoke run is red: the service identifies a program by
`/proc/<pid>/exe`, which there names the emulator (`qemu-x86_64`), so it
refuses `tsm` as unidentifiable. The packages are written all the same;
run them on a host of their architecture before publishing.

### The APT repository

The packages are published in the APT repository
`al-the-bear/tom_apt_repository`, served by GitHub Pages at
<https://al-the-bear.github.io/tom_apt_repository>, with the suites
`stable` and `testing` (component `main`, `amd64` and `arm64`):

```sh
buildkit :release --kind apt --suite testing --dry-run   # every check, nothing pushed
buildkit :release --kind apt --suite testing             # the packages into testing
buildkit :release --kind apt --suite stable              # later, into stable
```

The publish is the `release:` entry `apt` of the scope
`app_secrets_manager` in the agent container's `buildkit_master.yaml`
(buildkit 1.122.0 or later). It takes the packages of
`release/{version}/deb/`, `{version}` the version of
`tom_secrets_app/pubspec.yaml`: build them first (`:release :deb`, both
architectures), then publish. `reprepro`, in a throwaway Ubuntu 24.04
container, adds the packages to the suite `--suite` names (the other suite
keeps what it holds; without `--suite` both), signs the `Release` files with
the repository key and exports the public key (`tom-secrets-manager.gpg`
and `.asc`); `index.html` is `tool/apt_repository_index.html`. The result is
pushed as one new commit replacing `main`. Old versions go by themselves:
the suite keeps one version per package and architecture,
`deleteunreferenced` removes the files no suite names, and the branch holds
one commit. The repository has no GitHub Actions; a person publishes.

The key: `TSM_APT_GNUPGHOME` (default `~/.tom/apt/gnupg`) holds its secret
key; the entry names it by its fingerprint
`4D2E AD97 3973 FB5C C5C3  19D1 2B4F C47E C92D C5ED` (`key:`). Its copy in
the vault is the backup; nothing of it is in a repository.

Installing on Ubuntu or Debian:

```sh
sudo curl -fsSL https://al-the-bear.github.io/tom_apt_repository/tom-secrets-manager.gpg \
  -o /usr/share/keyrings/tom-secrets-manager.gpg
echo "deb [signed-by=/usr/share/keyrings/tom-secrets-manager.gpg] https://al-the-bear.github.io/tom_apt_repository stable main" \
  | sudo tee /etc/apt/sources.list.d/tom-secrets-manager.list
sudo apt update && sudo apt install tom-secrets-manager
```

`testing` in place of `stable` takes the test releases; `apt install
tom-secrets-service` alone installs `tsm` and the service for a server.

## The signing check

`buildkit :pipeline ci -- :signing` (on every platform) reports the signing
identities this machine holds, one line each (`ok`, `WARN`, `RED`), and
signs nothing (`bin/signing_check.dart`, `lib/src/signing.dart`). It is
red when an identity this platform's release signs with is missing or not
valid.

- macOS: the team's **Developer ID Application** and **Developer ID
  Installer** identities in the keychain (`TSM_TEAM_ID`,
  `TSM_MACOS_SIGNING_IDENTITY`, `TSM_MACOS_INSTALLER_IDENTITY`), each of
  the team and with its expiry (a warning within 60 days), and the
  notarisation credentials: `notarytool history` answers with the profile
  (`TSM_NOTARY_PROFILE`, default `tsm-notary`) or the API key.
- Windows: the certificate `TSM_WINDOWS_SIGNING` names opens with its
  password, holds its private key, is for code signing (EKU
  1.3.6.1.5.5.7.3.3) and is the `publisher`; its expiry; whether this
  machine trusts it (Trusted People, a warning when not); whether this
  session can use its key as `signtool` does (a warning over SSH); and
  that its timestamp server answers. The `.pfx` is opened in memory only
  (`EphemeralKeySet`), its path and password handed over in the
  environment.
- Linux: skipped.

## The macOS distribution

`buildkit :pipeline ci -- :macos-dist` runs on a Mac after `:release` and takes the app and
the tools `:release` assembled in `release/<version>/stage-macos-arm64/`. It
needs the team's identities in the login keychain and a notarisation
profile or the App Store Connect API key (Configuration, below). Its steps:

1. `autofill`, `safari build`, `safari`: the app's extensions built for the
   team (`xcodebuild … TSM_TEAM_ID=<team> CODE_SIGNING_ALLOWED=NO`, into
   `tom_secrets_app/build/<kind>-team`): the AutoFill provider
   `TomSecretsAutofill.appex` and the Safari Web Extension
   `TomSecretsSafari.appex` (after the browser extension's npm build, whose
   `dist/safari` it carries). Each needs its Developer ID provisioning
   profile beside the app's: "TSM macOS App DevID", "TSM macOS AutoFill
   DevID", "TSM macOS Safari DevID" (`TSM_MACOS_APP_PROFILE`,
   `TSM_MACOS_AUTOFILL_PROFILE`, `TSM_MACOS_SAFARI_PROFILE`), granting the
   App Group the extension's `Info.plist` names (the provider also its
   keychain group and the AutoFill credential provider). An extension
   without them is left out and the stage says why (a warning).
2. `sign`: copies of the app and the tools signed with the **Developer ID
   Application** identity, under the hardened runtime with a secure
   timestamp, inside-out: `tsm/lib` and `tsm/bin` first, then app
   extensions and frameworks, the bundle last with the app's
   `Runner/Release.entitlements`. With extensions: each appex goes into
   `Contents/PlugIns` with its profile as `embedded.provisionprofile`, the
   app gets its own, its `TSMAppGroup` (with the provider also
   `TSMAutofillAppGroup` and `TSMAutofillKeychainGroup`) is set to the
   team's group, and each is signed with entitlements made from its
   profile (`lib/src/macos_extensions.dart`: the application identifier,
   the team, the App Group; the provider also the keychain group and the
   AutoFill credential provider; the extensions sandboxed). The Dart executables (`tsm`, the service,
   the browser host) get `com.apple.security.cs.allow-unsigned-executable-memory`,
   without which the hardened runtime kills them (exit 137). Then `codesign
   --verify --strict --deep`.
3. `check`: the signed app's self-check of its own service
   (`--check-service` over a demo installation: started from its tools
   folder, in-app, unlocked, stopped), and the signed tools' smoke run.
4. `notarize app`: the app as a zip to `notarytool submit --wait`, then
   stapled.
5. `dmg`: the stapled app with a link to `/Applications` in a DMG
   (`hdiutil`, UDZO), signed, notarised and stapled:
   `tom_secrets_manager-<version>-macos-arm64.dmg`.
6. `pkg`: the signed tools as `tom_secrets_tsm-<version>-macos-arm64.pkg`
   (`pkgbuild`, receipt `de.kyaw.tomSecretsApp.tools`), signed with the
   **Developer ID Installer** identity (`productsign`), notarised and
   stapled. It installs `bin/`, `lib/` and the licences into
   `/usr/local/tom-secrets-manager` and the file
   `/etc/paths.d/tom-secrets-manager`, which puts that `bin` on the `PATH`
   of new login shells. It has no scripts: nothing runs as root, and
   `tsm install` (the service on its own) stays the user's step.
7. `assess`: `spctl --assess` of the app (`execute`), the DMG (`open`) and
   the package (`install`), each "Notarized Developer ID";
   `stapler validate` of all three; `pkgutil --check-signature`. The app
   and tools zips of `release/<version>/` are made again from the signed
   code, `SHA256SUMS` written over everything, and the Homebrew casks
   written into `release/<version>/homebrew/Casks/`.

A notarisation that is not accepted is red with Apple's log in the step's
log. The first signing with each identity brings up the keychain's
dialog ("codesign wants to sign using key …"): answer **Always Allow**
with the login password, once per identity.

### The Homebrew tap

The public repository `al-the-bear/homebrew-tom` is the tap. It holds the
two casks `:macos-dist` writes:

- `tom-secrets-manager`: the app, from the DMG;
- `tom-secrets-tsm`: the service-only package (a cask, since Homebrew
  installs a `.pkg` only as one); uninstalling removes what the package's
  receipt names.

Both point at the assets of the GitHub release `tom_secrets_manager-v<version>`
of `al-the-bear/tom_binaries`, with their SHA-256. To publish a version:

1. `gh release create tom_secrets_manager-v<version> --repo
   al-the-bear/tom_binaries --prerelease` with the DMG, the `.pkg`, the
   zips, the extension's packages and `SHA256SUMS` (a `0.x` version is a
   pre-release: the notes say it is in development);
2. copy `release/<version>/homebrew/Casks/*.rb` into a clone of
   `al-the-bear/homebrew-tom`, commit and push;
3. check: `brew update`, `brew install --cask al-the-bear/tom/tom-secrets-manager`
   (after `brew tap al-the-bear/tom` and `brew trust al-the-bear/tom` once:
   Homebrew loads a third-party tap's casks only once it is trusted),
   start the app.

The tap has no GitHub Actions, as every repository of the project.

## The Microsoft Store package

`buildkit :pipeline ci -- :store` runs on Windows after `:release` and packs the app folder
`:release` assembled (`release/<version>/stage-windows-x64/app/`, with
`tsm`, the service, the browser host and the passkey plugin in `tsm\bin`)
with the manifest and logos of `tom_secrets_app/windows/packaging` under
the Microsoft Store's identity (`secretsStoreIdentity`: the name
`PeterKyaw.TomSecretsManager`, the publisher
`CN=4421D297-1007-4750-8443-0D40DFCB06EF`, the display name "Peter Kyaw";
package family name `PeterKyaw.TomSecretsManager_9gpmp480srycc`). The
manifest keeps `runFullTrust`, `unvirtualizedResources` and the passkey
plugin's COM server. The package is left unsigned: the Store signs it.
Written to `release/<version>/store/`: the `.msix` and the `.msixupload`
Partner Center takes. The version must be higher than the last one
submitted, and its fourth number stays 0 (the Store's).

The service admits the Store-installed app as it admits the self-signed
package: by the real paths of the app and of its `tsm\bin` (the app names
itself in the installed service's `install.json` at every start), and the
same package's files in a newer version (`tomSecretsSamePackagedApp`: the
same identity name, architecture and publisher id under `WindowsApps`). The
self-signed package and the Store's are different packages and never admit
each other's files.

`windows\store_admission_check.ps1` checks that before certification, run
by hand in an elevated Windows PowerShell after `:store`. The Store signs
the package itself, so the check signs a copy with a throwaway certificate
whose subject is the Store's publisher (trusted in Trusted People for the
check only); the copy installs with the Store's exact package family name.
Over a scratch data directory with a demo bootstrap it checks the manifest
(identity, publisher, `runFullTrust`, the COM server), runs `tsm install
--no-login` from the package's `tsm\bin` (`install.json` names the app and
that `tsm`), runs the app's self-check of the installed service inside its
package (`--check-installed-service`: the app is admitted as its admin; the
service runs from the install folder, in no job), the passkey plugin's
`--check-service` (admitted from the package, a copy elsewhere refused),
then installs a copy one version higher over it (a Store update): the
service kept running and admits the updated app and plugin. It stops that
service and removes the package, the certificate, the scratch folder and
any Credential Manager entry it added; it refuses to run where the Store's
package is installed.

## The mobile release

`buildkit :pipeline ci -- :mobile` builds the mobile app's Android release on any platform
with the Android SDK: `flutter build apk --release` in `tom_secrets_mobile`,
signed with the key `TSM_ANDROID_SIGNING` names (a properties file outside
the repository: `storeFile`, `storePassword`, `keyAlias`, `keyPassword`;
without a complete one the stage is red, never signed with the debug key),
copied to `release/<version>/tom_secrets_mobile-<version>-android.apk` (the
version is `tom_secrets_mobile`'s) and listed in that folder's `SHA256SUMS`.
It is installed directly on the phone (DP-204). The stage also builds the app
bundle for Google Play (`flutter build appbundle --release`, the same key:
Play App Signing uses the release key, which is also the upload key), as
`release/<version>/tom_secrets_mobile-<version>-android.aab` (not in
`SHA256SUMS`: it is uploaded to Play, not published), and checks that the
APK (`apksigner`) and the bundle (`keytool`) carry the same certificate, so
an APK install and the app Play delivers update each other. The bundle is
uploaded to Play's internal testing track in the Play Console by hand;
raise the build number in the pubspec (`0.1.0+2`, …) before each upload.
The app targets the API level Flutter sets (36), which Play requires. The
iOS app is not a release
file: it goes through TestFlight (`:ios-store`, below), or is built from
Xcode onto the device.

## The iOS store build

`buildkit :pipeline ci -- :ios-store` (macOS, Xcode) builds and uploads the mobile app for
iPhone and iPad:

1. `ipa`: `flutter build ipa --release --export-options-plist=ios/ExportOptions.plist`
   in `tom_secrets_mobile`. The Runner target's Release configuration signs
   manually with team 76GL2352WM, the identity "Apple Distribution" and the
   App Store profile "TSM iOS AppStore" (installed in Xcode's profiles);
   `ExportOptions.plist` exports for App Store Connect with the same. Debug
   and Profile sign automatically, for builds from Xcode onto a device. The
   version and build number are `tom_secrets_mobile`'s pubspec (`version:
   <version>+<build>`): **raise the build number before each upload**, App
   Store Connect refuses one it has.
2. `validate`, `upload`: `xcrun altool --validate-app` and `--upload-app`
   under the App Store Connect API key named by `TSM_ASC_KEY_ID`,
   `TSM_ASC_ISSUER_ID` and `TSM_ASC_KEY_PATH` (the `AuthKey_<key id>.p8`
   file, outside every repository; altool finds it through
   `API_PRIVATE_KEYS_DIR`, its folder). altool exits 0 whether it succeeded
   or not: `bin/ios_store.dart` reads its verdict (`VERIFY SUCCEEDED`,
   `UPLOAD SUCCEEDED`) and makes the step red with altool's errors
   otherwise.

App Store Connect processes the build (a few minutes), and TestFlight
offers it to the internal group. `Info.plist` does not set
`ITSAppUsesNonExemptEncryption`: App Store Connect asks the export
compliance questions for each build until the encryption documentation is
settled; then the key and its `ITSEncryptionExportComplianceCode` go in.

## The app icons

Every app's icon comes from `design/tsm-icon.svg` (the Tom bear of
enterprise-flutter.dev with TSM written bottom to top on the right; opaque,
as iOS requires). `python3 tom_secrets_build/tool/app_icons.py` (macOS,
Pillow) renders it: the iOS/iPadOS icon set, the iOS launch image and the
Android launcher icons of `tom_secrets_mobile`; the macOS icon set (on
macOS's grid, rounded), the Windows icon, the MSIX logos and the Linux icon
theme of `tom_secrets_app`; `design/tsm-icon-1024.png` and `-512.png` for
the store listings and `design/play-feature-graphic.png` (Google Play's
1024 x 500, set in Roboto from the Flutter SDK). Run it after changing the
SVG and commit what it wrote.

## The setup assistant's catalogue

The app bundles the scenario catalogue
(`tom_secrets_manager/doc/scenarios/catalogue.yaml`) as tom_secrets_ui's
`lib/src/state/scenario_catalogue.g.dart`. `dart run
bin/scenario_bundle.dart` writes it again, from the catalogue found where
the CI finds the repositories; run it after changing the catalogue and
commit what it wrote. The catalogue test (`:test`) fails while the bundled
copy is not the catalogue as it is, and checks the catalogue's rules and
renders its templates.

## The store screenshots

The screenshot tests make the stores' screenshots from demo data, in each
store's size in physical pixels, into `build/store_screenshots/` of their
package (or `TSM_STORE_SCREENSHOTS`): `tom_secrets_mobile`'s group "the
stores" (iPhone 6.9", iPad 13", Android phone and 10" tablet) and
`tom_secrets_ui`'s "the Microsoft Store" (Windows, 1920 x 1080). Run them
with `flutter test --tags screenshots --update-goldens --plain-name <group>`
on a Mac; the quest's store folder keeps the set the consoles were given.

## The golden baseline

A golden baseline keeps every screen as a reference image, so that after a
change that should not alter the look (the move of the texts into the
resources was one) it can be checked that everything still looks the same
or nearly so. The repository keeps none: render one from the tree before
the change into `golden_baseline/` (the folder is made then), change, and
compare. The folder holds `<platform>/<set>/<screen>.png` and a
`manifest.json` (app version, commit, date, every set with its size, theme
and number of images); delete it once the compare is done.

- **desktop:** the `baseline` group of `tom_secrets_ui`'s
  `desktop_screenshots_test.dart`. It covers every rail screen scrolled
  page by page, the entry editor of each entry type, the dialogs, the
  approval prompts of each kind, the overlay editor and the gate screens,
  at 1280 x 800 and 1920 x 1080, light and dark.
- **mobile:** the `baseline` group of `tom_secrets_mobile`'s
  `mobile_screenshots_test.dart`. It covers the setup and unlock screens,
  every tab, each vault, the entries, the settings and the health report,
  on an iPhone 6.9" (440 x 956) and an iPad 13" (1032 x 1376), light and
  dark.
- **ios, android:** the same app on the iOS Simulator (iPhone 16 Pro,
  iPad Pro 13-inch (M4); one missing is made from the device type of that
  name) and the Android emulator `Pixel_8_API_35`, from
  `tom_secrets_mobile`'s `integration_test/baseline_test.dart`. The app
  runs over a fake GitHub in its own process, with no network and demo
  data only.

The sets are rendered and compared by the tagged tests of `test/golden/`,
run by hand from this folder through four test profiles of its
`buildkit.yaml`:

```text
testkit :test --profile golden-baseline      # render desktop and mobile into golden_baseline/, write the manifest
testkit :test --profile simulator-baseline   # the iOS Simulator and Android emulator sets (then the manifest again)
testkit :test --profile golden-compare       # render again into ztmp/compare_baseline_<date>_<time>/ and compare
testkit :test --profile simulator-compare    # the same on the simulators
```

A compare fails a set's test for every image whose pixels differ by more
than the threshold, whose size changed, or that is missing or new. The
settings are environment variables:

- `TSM_GOLDEN_SETS`: the widget-test sets, `desktop`, `mobile` (default
  both);
- `TSM_GOLDEN_SIMULATORS`: `ios`, `android` (default both);
  `TSM_GOLDEN_THEMES`: `light`, `dark` (default both);
- `TSM_GOLDEN_IOS_DEVICES`: the iOS simulators as `slug=name` pairs
  separated by `;`; `TSM_GOLDEN_AVD`: the emulator;
  `TSM_GOLDEN_DRIVE_MINUTES`: how long one device's `flutter drive` may
  take (default 30; an app that never reports back fails its test);
- `TSM_GOLDEN_THRESHOLD`: the share of pixels in percent (default 0.5); a
  pixel counts when a colour channel moved by more than 16;
- `TSM_GOLDEN_OUT`: the compare's folder (the rendering in `rendered/`,
  the report in `report/`).

The report `report/report.md` shows the baseline, the new image and a diff
image side by side. Without a profile the tests skip, and the CI's
`:test` leaves the tag `golden` out; the CI pipeline has no stage for it.
`tool/simulator_baseline.sh ios|android`, the script the simulator profiles
replace, stays until their parity with it has run on the devices.

## The system install's check

`buildkit :pipeline ci -- :system` checks `tsm install --system` (the service installed for
every user of a Linux server, set-group-ID to `tsm-identity`) as root in a
throwaway container, never on this machine. A running Docker is needed.
`tool/system_install_check.sh` runs in `dart:stable` with the two
repositories mounted read-only. It builds the service and `tsm` from the
working tree, installs them, and checks with three demo users:

- the files' owners and modes;
- that a user's identity key is out of that user's reach and another's;
- that the service runs as the user with the group dropped, its memory and
  environment closed to the user, `LD_PRELOAD` ignored;
- that the environment does not move its runtime directory;
- that a key from before the install signs the new one;
- uninstall and `--purge`.

Then `tsm install` for one user (the service installed on its own): the
tools in `~/.local/lib/tom-secrets-manager`, the systemd user unit read by
`systemd-analyze verify`, the `~/.local/bin/tsm` link, the release's `tsm`
starting the installed service first, and `tsm uninstall`.

It prints a PASS or FAIL line per check (`system.container.log`).

On Windows the system install is checked by hand, by a person in an
elevated PowerShell (over SSH an administrator's session is elevated) on a
machine without a system install:

```powershell
.\windows\system_install_check.ps1 -Manager <tom_secrets_manager> `
    -Clients <tom_secrets_clients>
```

It builds the service, `tsm` and the service host from the working trees,
makes a scratch local user, and checks:

- `tsm install --system --user` (the service, its account and its SID, the
  record);
- `tsm pair --system` from the installed `tsm` with a demo giver on the
  loopback;
- as the scratch user: `tsm start` through the service control manager,
  the identity words (the same the pairing showed), `tsm trust`, the claim
  with the master password, a `tsm get` that reaches the service and waits
  for an approval (the two sides accepted each other), and that the
  service's identity key and key store cannot be read;
- that an administrator cannot read the identity key without taking the
  folder over; `tsm stop`;
- `tsm uninstall --system --purge`.

It removes the user and every file it made; Windows keeps the scratch
user's and the service account's profiles loaded until it restarts, and
the next run removes them. It prints a PASS or FAIL line per check.

## The sealed-credential check

`buildkit :pipeline ci -- :credential` checks the unattended start the `tsm` guide shows
(`tsm start` › Unattended start) on a real systemd, never on this machine.
A running Docker is needed. `tool/sealed_credential_check.sh` starts in
`dart:stable` as a privileged container's first process: it installs
systemd and the build tools, makes `/` shared (as on a host: systemd moves
a unit's credentials directory into place from another mount namespace,
and Docker mounts `/` private) and runs systemd as PID 1, with a unit that
runs the checks and ends the container with their result (`systemctl
exit`). The checks build the service and `tsm` from the working tree,
install them with `tsm install --system`, make a demo user with a demo
installation and:

- seal the demo master password with `systemd-creds encrypt
  --with-key=host` (no TPM in a container; the TPM variant is the next
  section's check);
- write the guide's unit, check it with `systemd-analyze verify` and
  enable it, with the user lingering;
- start it: the service started and unlocked, running as the user in the
  unit, its endpoints in `/run/user/<uid>/tsm` where the user's own `tsm`
  finds it, the credential gone once the start finished, no plain password
  on the disk; `tsm status` answering without a password (`tsm` holds its
  admin key from the start), and `tsm settings set`, which needs the
  master password, naming `--password-stdin` without a terminal and
  changing nothing;
- stop it (the service stops with it) and start it again.

The check's own log is `sealed_credential_check.log` in the run's folder,
mounted into the container, with a PASS or FAIL line per check.

## The sealed-credential check with a TPM

`buildkit -p SECBUILD :pipeline tpm2-check -- <work directory>` checks the
same unattended start with the password sealed to a TPM 2.0
(`--with-key=tpm2`). It is not a stage of the CI pipeline: it needs QEMU,
`swtpm` and a hardware hypervisor (macOS on Apple silicon: `brew install
qemu swtpm`; Linux with KVM), and a person runs it. Its host half is the
D4rt step `tool/steps/sealed_credential_tpm2_check.dart` (the downloads,
the machines, their TPMs, the boots and the copies); what runs inside the
machines is the bash of `tool/sealed_credential_tpm2_guest.sh`, one phase
at a time as root, whose PASS and FAIL lines the step counts. It boots two throwaway
Ubuntu 24.04 machines (systemd 255), each with a TPM 2.0 of its own
(`swtpm`, its state kept across boots), and on machine A:

- installs the TPM2 libraries (it records that sealing fails without
  them), builds the service and `tsm` from the working tree, installs them
  with `tsm install --system` and makes a demo user with a demo
  installation;
- seals the demo master password to the TPM (opening without the host
  key), writes the guide's unit and enables it;
- checks the start as `:credential` does: at once, after a reboot and
  after a power cycle (QEMU and the TPM stopped and started); systemd 255
  keeps the decrypted credential in `/run/credentials/<unit>` while the
  unit is active, so the check takes it as in memory, never swapped, and
  unreadable by another user;
- extends PCR 7: systemd's default seal (bound to PCR 7) no longer opens,
  the guide's seal with `--tpm2-pcrs=` still opens and the unit starts;
- removes the unit, the sealed file, the system install and the demo
  user, and finds nothing of them left.

Machine B gets the sealed file copied from A and refuses it. The work
directory (relative to this package's folder, or absolute) keeps the
downloads (the Ubuntu cloud image, the Dart SDK for the guest; use a
`ztmp/` folder) and the log
`sealed_credential_tpm2_check.log`, a PASS or FAIL line per check; the
machines are deleted at the end (`TSM_TPM2_KEEP=1` leaves them running
after a failure).

## The conformance suite as root

`buildkit :pipeline ci -- :conformance-root` runs the conformance suite of
`tom_secrets_clients` as root in a throwaway container, never on this
machine. A running Docker is needed. `tool/conformance_root_check.sh` runs
in `dart:stable` with that repository mounted read-only: it installs every
runner's toolchain (Python with `jsonschema` and `venv`, Node.js with `ss`,
Go, Rust, a JDK with Maven, CMake, clang for `tom_pqc`'s native code),
copies the working tree and runs every runner over every table, the
function libraries' gateway table included. As root the driver has a
second user (nobody), so the cases that need one run too: a runtime directory or `client.sock` of another user, and
a fake service answering as another user, each refused as
`service_untrusted` (protocol.md 3.3). `RUNNERS` narrows the runners when
the script is started by hand.

## The object storage check

`buildkit :pipeline ci -- :object` checks the tsm server's `object` storage kind against
MinIO and its store on PostgreSQL, never against real cloud storage or a
real database. A running Docker is needed.
The stage runs the test profile `object` of `tom_secrets_relay`'s
`buildkit.yaml` (`testkit :test --profile object` there, which also runs it
by hand). Its services are `tom_secrets_relay/test/services/object.compose.yaml`,
started with `docker compose up --wait`: a MinIO container on the loopback
port 19000, a container that creates the bucket `tsm-ci` with versioning and
`tsm-ci-plain` without (with `mc`) and then reports healthy, and a
PostgreSQL container on the loopback port 15432; the credentials are demo
values of the file. The profile runs `tom_secrets_relay`'s
`test/store_database_test.dart`, `test/store_test.dart`,
`test/backup_targets_test.dart` and `test/object_storage_test.dart` one after
the other with `TSM_MINIO_ENDPOINT`, `TSM_MINIO_ACCESS_KEY`,
`TSM_MINIO_SECRET_KEY` and `TSM_POSTGRES_HOST`, `TSM_POSTGRES_PORT`,
`TSM_POSTGRES_USER`, `TSM_POSTGRES_PASSWORD`:

- the store's tenancy, nonces and secret store on PostgreSQL, each test
  harness in a database of its own;
- a missing bucket, wrong credentials and no kept access keys stop the
  server's start with what to do; a bucket without versioning is warned
  about; two clients' realms stay under their own prefixes;
- two server instances, each a process of its own, on one database and one
  bucket: a client made at one is the other's at once, a session and a
  challenge of one hold at the other (a challenge and a signed request's
  nonce once), an upload to one is written through the other, a
  suspension at one holds at the other, and of two writes of the same
  vault from the same head only one wins (the other answers
  `stale_base`).

The containers are removed at the end (`--services-keep` leaves them for a
look, printing the command that removes them). The MinIO images are
Chainguard's (`cgr.dev/chainguard/minio`, the client's `-dev` variant for
its shell): MinIO no longer publishes `minio/minio` to pull. A run in which
every test skipped fails. Without the variables the MinIO tests and the
two-instance test are skipped and the store runs on SQLite, so `:test`
passes on a machine without Docker.

## The GCS check

`buildkit :pipeline ci -- :gcs` checks the tsm server's `object` storage with
`credentials: gcp` against a GCS emulator, never against real cloud
storage. A running Docker is needed. The stage runs the test profile `gcs`
of `tom_secrets_relay`'s `buildkit.yaml` (`testkit :test --profile gcs`):
a throwaway fake-gcs-server container (`fsouza/fake-gcs-server`) on the
loopback port 14443 and `tom_secrets_relay`'s
`test/object_storage_test.dart` with `TSM_GCS_EMULATOR`; the tests make
their buckets there and serve the workload's token from a metadata server
of their own (`GCE_METADATA_HOST`):

- a missing bucket stops the server's start with what to do; a bucket
  without versioning is warned about;
- a server stores and serves a vault with the token of its service account,
  and nothing of the object storage's is kept in its secret store;
- two instances on one bucket: of two creations of a vault, and of two
  writes of it from the same head, only one wins.

The emulator ignores a delete's generation condition and checks no token;
`tom_core_server`'s tests check both against a fake of the JSON API. The
container is removed at the end. Without the variable the GCS tests are
skipped, so `:test` passes on a machine without Docker.

## The Lambda emulator check

`buildkit :pipeline ci -- :lambda` runs `tsm-lambda-extension`
(`tom_secrets_clients/clients/go/serverless`) in the AWS Lambda Runtime
Interface Emulator, never in a real AWS account. A running Docker is needed.
The test (`internal/extension/rie_test.go`, `TSM_LAMBDA_RIE=1`) builds the
extension and a test function static for Linux, puts them into an image
from `public.ecr.aws/lambda/provided:al2023` with a sealed bundle, and
starts a fake gateway and a fake AWS KMS on this machine, which the
container reaches as `host.docker.internal`. For each source, the gateway
and the bundle, it starts fresh containers (`TSM_LAMBDA_RIE_RUNS` cold
starts, default 3): the function reads a value through the extension, the
logs never show it, and the test logs the median and range of the time from
the extension's start until it holds the values. The images and containers
are removed at the end.

## The LocalStack check

`buildkit :pipeline ci -- :localstack` checks `tsm sync --to aws-secrets-manager` and `--to
aws-ssm` (L-D) against LocalStack, never against a real AWS account. A
running Docker is needed. The stage runs the test profile `localstack` of
tsm's `buildkit.yaml` (`testkit :test --profile localstack` in
`tom_secrets_clients/clients/dart/tsm`): a throwaway LocalStack container
(`localstack/localstack:3.8`) with Secrets Manager and Systems Manager on
the loopback port 14567 and tsm's `test/cloud_sync_localstack_test.dart`
with `TSM_LOCALSTACK_ENDPOINT`:
the service in the test's process plans, tsm writes through tom_core's AWS
providers with LocalStack's keys:

- a production secret is refused until the approvers' `cloud-sync`
  exception;
- then written tagged `tom-writer: tom-secrets-manager` with its version and
  reference, updated when the value changes, deleted when the entry stops
  asking.

The container is removed at the end. A run in which every test skipped
fails the step; without the variable the tests are skipped, so `:test`
passes on a machine without Docker.

## The relay image

`buildkit :pipeline ci -- :relay` builds the tsm server's container image with Docker
(a running Docker is needed; without one the stage is red) from the
repository's root with `tom_secrets_relay/Dockerfile`, tagged
`tom_secrets_relay:<version>` and
`ghcr.io/al-the-bear/tom-secrets-server:<version>` (the version the
package's own) with the OCI labels that link it to its repository, and
writes its SBOM, the locked Dart closure the executable is compiled from
as SPDX JSON (syft in its image), to `release/server-<version>/`. The
`Dockerfile` builds the AOT bundle (`dart build cli`: the executable and
`tom_pqc`'s native library) and puts it on `scratch` with the Dart image's
`/runtime`; the image runs as uid 65532, reads `/config/relay.yaml`, keeps
its storage in `/data` and backups in `/backups` (both its own) and checks
its health with its own `health` mode.

**Publishing** is a person's step, the pipeline `publish-images`
(`buildkit -p SECBUILD :pipeline publish-images -- server`, the D4rt step
`tool/steps/publish_images.dart`): it builds
the image for amd64 and arm64 with buildx, pushes `<version>` and `latest`
to ghcr.io with the token in `GHCR_TOKEN`, signs the pushed digest with
cosign (the key in `COSIGN_KEY`, default `~/.tom/cosign/cosign.key`, its
password in `COSIGN_PASSWORD`) and attests the SBOM; run it after
`:relay`, `:compose` and `:helm` are green. The token is never an argument:
`docker login` reads it on its standard input, cosign from a Docker
configuration of the run, mounted read only and deleted at the end.
`--dry-run` prints every command, logs in to nothing, signs nothing and
builds the index without pushing it, naming the digest a publish would
push.

## The deployment kits

`buildkit :pipeline ci -- :compose` builds the image as `:relay` does, then
runs the kit's steps one by one (`kit`, `config`, `up`, `ready`, `keys`,
`smoke`): the Compose kit (`tom_secrets_relay/deploy/compose`)
copied into a folder of the run with MinIO's password and the instance
tokens made for it, the plain kit and the `tunnel` profile checked by
`docker compose config`, then the kit with `docker-compose.minio.yml` and
`server.object.yaml` started under a project of the run (`--wait`), the
keys folder copied out of the volume, and `tom_secrets_relay`'s
`test/deploy_smoke_test.dart` against it: a client invited, its first realm
created in the bucket, the primary written and read back, a backup. The
run's copy raises the per-address limits, as the test makes its requests
in a burst. The project and its volumes are removed at the end, red or
green; a red `up` or `smoke` writes the server's log beside its step log.

`buildkit :pipeline ci -- :helm` builds the image, then runs its steps one by
one (`lint`, `manifests`, `cloud-examples`, `update-path`, `owner-key`,
`cluster`, `render`, `install`, `port-forward`, `smoke`): `helm lint --strict` (Helm from its image, `HELM_IMAGE`), the plain
manifests (`deploy/kubernetes/tom-secrets-server.yaml`) compared with the
chart rendered with its defaults (`TSM_HELM_WRITE=1` writes them after a
change of the chart), the cloud examples (`deploy/cloud/*/values-*.yaml`) rendered,
the update path rendered with the node service and the gateway enabled
(the DaemonSet one node at a time, the gateway's Deployment one member at
a time, each with its `preStop` and a 30-second grace period, the readiness
probes on `tsm status --ready`; protocol.md 6.31), then a throwaway kind
cluster (its kubeconfig the run's own, so the
user's current context stays), the image loaded, the chart installed with
an owner key made for the run (`owner.publicKey`), and the smoke test
through a port-forward. kind and kubectl come from the PATH. The cluster
is deleted at the end, red or green.

The kits' default image versions follow the released packages: the server
image (the chart's `appVersion`, the plain manifests, the Compose example,
the ECS task definition and the relay's guides) at `tom_secrets_relay`'s
version, the node image (node service, sidecar, gateway, sync) at
`tom_secrets_service`'s. At each release of the chart, raise its
`version:` and run `dart run bin/chart_versions.dart`, then `:helm` (the
plain manifests then carry the new chart label). `chart_versions_test.dart`
(in `:test`) fails while a default differs from its package's version.

## The node service's image

`buildkit :pipeline ci -- :node-image` assembles the build context in
`.dart_tool/node-image/context` from the checked-out `tom_secrets_service` (with its path
dependencies `tom_secrets_core` and `tom_secrets_age`) and `tsm`, their
tracked files without tests and documents, beside `node/` (the
`Dockerfile` and the entrypoint), then `tom-secrets-node:<version>-arm64`
and `-amd64` built (the other architecture than the machine's under QEMU,
which takes a while; the version is the service's), each checked: `tsm`
and the service run, the entrypoint refuses a state on the container's own
layer (`tsm doctor --state`), and with `TSM_STATE_EPHEMERAL=1`, in tmpfs or
on a volume, without a bootstrap or an enrollment, it ends at once saying
so. The machine's architecture is tagged
`ghcr.io/al-the-bear/tom-secrets-node:<version>`, the earlier versions'
images are removed by name, and `tsm doctor --image` finds nothing baked
into it. Each of these is a step of its own in the run's log
(`context`, `build-<arch>`, `check-<arch>`, `tag`, `image-cleanup`,
`image-check`). `dart run bin/node_image_context.dart` writes the same
context for the publish script.

`buildkit :pipeline ci -- :node-kind` builds it, then runs its steps one by
one (`lint`, `images`, `registry`, `cluster-config`, `cluster`,
`registry-hosts`, `push`, `tests`, `update-cluster`, `update`): a
throwaway kind cluster whose node mounts a folder of the run at the same
path, the image and a variant with another digest loaded, then
`tom_secrets_service`'s `test/node_kind_test.dart`: a service of this
machine approves the server group `kind-nodes` (its control location and
the team vault in the shared folder) with a Kubernetes E4 policy of kind's
own issuer and key set; the chart (`server.enabled=false`,
`nodeService.enabled`) installed from the image; the DaemonSet enrolls by
its pod's token, is admitted by the policy and becomes ready (its
readiness probe `tsm status --json`); a pod of a granted service account
reads the secret through `/run/tsm/client.sock` (`TSM_NODE_SERVICE=1`), a
pod of another account is refused (`pod`), a grant pinned to the image's
digest serves it and refuses the variant (`image`); images pulled from a
registry beside the cluster (`registry:2` on kind's network, the image
copied in under four tags by skopeo, `SKOPEO_IMAGE`, containerd told to
pull from it over plain HTTP), signed by a test Sigstore whose trust root
the chart's `nodeService.sigstore.trustRoot` carries: one grant by signer
serves both images its identity signed and refuses another identity's and
an unsigned one (`image`); the DaemonSet's pod deleted stops within the grace period, and its replacement serves again
without enrolling again. Then, in a second cluster with three workers,
`test/group_update_kind_test.dart`: the DaemonSet runs the previous node
image (`TSM_NODE_KIND_PREVIOUS`, default the 0.96.0 image, skipped when it
is not on this machine) on the three nodes, then the image being checked,
one node at a time; each updated node service migrates its state forward
and reports its versions, which the approver writes into the group key
file, and every node serves before and after. The clusters, the registry,
the variants and the folder go at the end, red or green;
`TSM_NODE_KIND_KEEP=1` keeps a red run's cluster.

**Publishing** is a person's step, the pipeline `publish-images`
(`buildkit -p SECBUILD :pipeline publish-images -- node`, `--dry-run` as
for the server): it builds the
same context for amd64 and arm64 with buildx, pushes `<version>` and
`latest` to `ghcr.io/al-the-bear/tom-secrets-node` with the token in
`GHCR_TOKEN` and signs the pushed digest with cosign; run it after
`:node-image` and `:node-kind` are green, then pin the digest in the chart
(`nodeService.image.digest`).

## The Docker host's service

`buildkit :pipeline ci -- :docker-host` checks the delivery to a plain
Docker or Compose host (D-A, protocol.md 6.34) with the node image
`:node-image` builds. The test host is a throwaway Docker-in-Docker
container (`TSM_DOCKER_HOST_DIND`, default `docker:29-dind`); the images
are loaded into it, and `tom_secrets_service`'s
`test/docker_host_test.dart` runs:

- this machine is the approver of a server group whose control location
  and vault are in a folder the test host mounts;
- the node image runs on the test host as a Compose service (the host's
  PID namespace and cgroups, the Engine's socket, a state volume) and
  enrolls with a single-use token (E3);
- a Tom server built over `tom_secrets_provider` from pub.dev resolves a
  `secret:local:` reference as the Compose service `shop/api` under a
  grant pinned to its image; the same server as `shop/worker` is refused
  (`container`);
- the test host is restarted as a whole: the host's service unlocks
  unattended, the server's container is started again by its restart
  policy and resolves again, nothing typed;
- the same service with another image is refused (`image`).

The test host and its folder are removed afterwards
(`TSM_DOCKER_HOST_KEEP=1` keeps them for a look). It needs a running
Docker and pub.dev online.

## The enclave image

`buildkit :pipeline ci -- :enclave` builds the image of a server whose keys live in a Nitro
enclave (`enclave/Dockerfile`): the secrets service
from the checked-out `tom_secrets_service`, compiled with `dart build cli`
and started in its enclave mode, on Debian slim; the base images are
pinned by digest and every file of the image carries the time 0. It is
built twice without the cache, and each image turned into an EIF by
nitro-cli in an Amazon Linux container (`enclave/Dockerfile.nitro-cli`,
reading the image through the Docker socket), signed with the enclave
signing key. The stage fails unless both builds have the same PCR0, PCR1,
PCR2 and PCR8, then writes into `release/enclave-<version>/`:

- `tom-secrets-enclave-<version>-<arch>.eif`, of this machine's
  architecture (`arm64` for Graviton instances, `x86_64` for the others);
- `enclave.pcrs.json`: `version`, `arch`, `eif`, `eifSha256`,
  `hashAlgorithm` and the `pcrs` (`"0"`, `"1"`, `"2"`, `"8"`, hex), what a
  release statement carries (`tsm release sign --enclave-pcrs`) and a KMS
  key policy releases to (`tsm server enclave-policy`);
- `SHA256SUMS` over both.

`nitro-cli describe-eif` checks the written EIF (the same measurements, a
valid signature). Each of these is a step of its own in the run's log
(`context`, `nitro-cli`, `build-<n>`, `eif-<n>`, `reproducible`,
`release`, `describe`). The signing key is made once with
`buildkit :pipeline ci -- :enclave-key` (an ECDSA P-384 key and a
self-signed certificate in `~/.tom/enclave`, or `$TSM_ENCLAVE_SIGNING`;
the folder 0700, `key.pem` 0600), which never replaces an existing key:
PCR8 is its certificate's hash, so a new key changes it.

## Configuration

- `tom_secrets_build/repositories.yaml`: where the two other repositories
  are (above).
- `FLUTTER_ROOT`: the Flutter SDK to use, instead of `flutter` on `PATH`.
- `TSM_ANDROID_SIGNING`: the Android signing properties file of `:mobile`.
- `TSM_ENCLAVE_SIGNING`: the folder of the enclave signing key of
  `:enclave` (`key.pem`, `cert.pem`; default `~/.tom/enclave`).
- `TSM_WINDOWS_SIGNING`: the Windows signing properties file of `:release`
  on Windows (the MSIX package) and `:signing`: `certificateFile`,
  `certificatePassword`, `publisher`, optionally `timestampServer`.
- `TSM_ASC_KEY_ID`, `TSM_ASC_ISSUER_ID`, `TSM_ASC_KEY_PATH`: the App Store
  Connect API key of `:ios-store` (its id, its issuer id, its
  `AuthKey_<key id>.p8` file outside the repositories).
- `TSM_DEB_REVISION`: the Debian revision of `:deb` and `:deb-container`
  (default `1`).
- `TSM_DEB_ARCH`: the architecture `:deb-container` builds for, `amd64` or
  `arm64` (default this machine's).
- `TSM_RESOURCES_CHECKED`: `1` says the apps' resource files were checked
  as current before the run, so the release stages leave them as committed
  and skip their `resources` step; `:deb-container` sets it in the container
  after its own check.
- `TSM_APT_GNUPGHOME`: the APT repository key's folder
  (`buildkit :release --kind apt`; default `~/.tom/apt/gnupg`).
- `TSM_MACOS_APP_PROFILE`, `TSM_MACOS_AUTOFILL_PROFILE`,
  `TSM_MACOS_SAFARI_PROFILE`: the names of the Developer ID provisioning
  profiles `:macos-dist` embeds with the app's extensions (default "TSM
  macOS App DevID", "TSM macOS AutoFill DevID", "TSM macOS Safari DevID"), installed in `~/Library/Developer/Xcode/UserData/Provisioning
  Profiles` (a double-clicked Developer ID profile goes into System
  Settings instead: copy the downloaded file there, named by its UUID).
- `TSM_TEAM_ID`: the Apple team whose Developer ID identities
  `:release` (Application only), `:macos-dist` and `:signing` use (default
  `76GL2352WM`);
  `TSM_MACOS_SIGNING_IDENTITY` and `TSM_MACOS_INSTALLER_IDENTITY` name an
  identity in full instead; `TSM_NOTARY_PROFILE` is the `notarytool`
  keychain profile (default `tsm-notary`, made with `xcrun notarytool
  store-credentials tsm-notary`). Without `TSM_NOTARY_PROFILE`, when the
  App Store Connect API key of `:ios-store` is set (`TSM_ASC_KEY_ID`,
  `TSM_ASC_ISSUER_ID`, `TSM_ASC_KEY_PATH`), `notarytool` uses that key and
  needs no keychain item (a shell without a window session cannot write
  one: "User interaction is not allowed"). Nothing of them is in a
  repository.
- `secretsLicenceExceptions` (`lib/src/licence_boundary.dart`): the licence
  exceptions in force.
- `secretsStandaloneExceptions` (`lib/src/standalone.dart`): the places the
  standalone check lets pass.

## Limits

- `:release` builds for the platform it runs on only: each platform's
  archives are made on a machine of that platform.
- `:release` signs the macOS app with the team's Developer ID Application
  identity without the hardened runtime and notarises nothing;
  `:macos-dist` signs it for distribution and notarises it. A Mac without
  the identity signs ad hoc, with a warning.
- Windows releases are signed with a self-signed certificate each machine
  trusts by hand; a certificate Windows trusts by itself (SmartScreen) is
  the user's later step.
- A runner of the conformance suite without its toolchain is red, not
  skipped.

## Further documentation

- [The repository README](../README.md): installing, building, the packages.
- [`tom_secrets_desktop`](../tom_secrets_desktop/README.md): the demo
  installation the release's smoke run uses.
- The two other repositories it checks:
  [`al-the-bear/tom_secrets_manager`](https://github.com/al-the-bear/tom_secrets_manager)
  and
  [`al-the-bear/tom_secrets_clients`](https://github.com/al-the-bear/tom_secrets_clients).

## Status

Version 0.1.0. Its own suite covers the stage list, finding the repositories,
the licence rules and the boundary check, the standalone rules and check,
and the release assembly; the tagged parts (`licence-boundary`, `standalone`)
run as the CI stages of the same name.

## Licence

BSD-3-Clause, see [`LICENSE`](LICENSE). Tooling: nothing shipped depends on
it.
