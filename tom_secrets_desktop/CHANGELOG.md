# Changelog

## 0.1.0

- **[D]** `tsm-entry:` links (protocol.md 5.11) beside `tsm-invite:`:
  `tomSecretsLinkSchemes`, `tomSecretsEntryLinkArgument`, both schemes in
  the macOS `links` channel, the Windows registration and the Linux handler
  entry with `xdg-mime`.
- **[D]** `tsm-invite:` links opened by the OS (`invite_links.dart`): the
  macOS `links` channel (`TomSecretsLinks` over Flutter's lifecycle
  delegate, `TomSecretsDesktopLinks`), the link as an argument on Windows
  and Linux (`tomSecretsInviteLinkArgument`, handed to a running app over
  the one-instance channel), and a plain install's registration
  (`TomSecretsLinkRegistration`: the user's registry on Windows, a handler
  entry and `xdg-mime` on Linux).

- `unlockWithBundle` passes the realm (protocol.md 6.15).

- The hotkeys (X11, macOS, Windows) and the AutoFill pending file refuse
  with `TomSecretsPortRefused`, so the app shows their text without "Bad
  state: " (tsm_i18n14).

- On `tom_flutter_ui` 1.20.0 (tsm_i18n13).

- German, French and Spanish (tsm_i18n12): the package's language files;
  the Windows passkey plugin's failures are worded from the texts by their
  code (`windowsPasskeys.failures.*`), in the app's language.
  German, French and Spanish are machine-made translations (glossary
  `tom_secrets_ui/lib/resources/glossary.md`), for the user's review.

- The coverage checks of the texts and the authorization pass
  (tsm_i18n11); the notification buttons' captions are `Text` elements
  (`notifications.turnOffBreachCheckText`, `openText`: tom_secrets_ui's
  bridge checks the action's grade); the unused `common` entries are gone.
- Texts from resources (tsm_i18n9): every user-visible text of the package
  (the notifications' buttons, auto-type, AutoFill, the file dialogs, the QR
  sources, the demo and machine asides, the service host and the remote
  services, the Windows passkey plugin) comes from
  `tom_secrets_desktop_en.json`, read under the scope a component is
  constructed in (`tomSecretsDesktopScope`, `tomSecretsDesktopTexts()`); the
  key file picker checks its confirm button's grade. API: the components
  take an optional `texts:`; `tomSecretsX11Unavailable` and the keyboards'
  refusals answer `TomSecretsTextRef`; `TomSecretsDesktopFiles` is no longer
  `const`.
- The theme overrides file (tsm_i18n3): `tomSecretsThemeOverridesFile`
  (`theme.json` beside the service pins) and `tomSecretsReadThemeOverrides`.

- Tom Core's text resources (tsm_i18n2): depends on tom_flutter_ui and
  tom_core_kernel; `lib/resources/tom_secrets_desktop_en.json` and
  `tom_secrets_desktop_auth.json` (a first `common` section);
  `tomSecretsDesktopScope`, the mount `desktop`.

- `tomSecretsSetMachineAside` and `tomSecretsMachineKeychainHandles`: any
  setup moved to `<data directory>.aside-<date>`, the app's own files kept,
  the setup's keychain items removed (the primary's or a server's key
  file's keys and next keys, its repository's token, the device settings'
  key, the slot key, the GitHub App sign-in, the relay servers' tokens; on
  macOS the data directory's items), logged `via=machine_aside`.

- tom_secrets_service 0.64.0 (`hosts.state`).
- tom_secrets_client 0.2.57 (labels of the device settings).
- tom_secrets_core 0.2.79 and tom_secrets_service 0.63.1: the approval
  timeout's default is 3 minutes; a lasting answer reaches a paired host
  before its key file is written.
- (from tom_secrets_ui) overlay groups can be shown in the vault browser.
- A claim answers a connection attached with the key it kept (`auth`), so
  the bundle key exists: the OS unlock's bundle and the quick unlock cross
  it; the claiming connection is closed (it stays only when the attach
  fails).
- The app's own service: closing its channel lets the host start it again
  at once (the next attach does not wait for the old process to exit).
- `tomSecretsSetDemoAside`: "Leave the demo vault" on a desktop: the data
  directory with a demo primary moved to `<data directory>.demo-<date>`
  (a real setup is refused), the app's own files back in a fresh one, the
  service's keychain items of it removed (macOS: its items of the data
  directory; elsewhere the device settings key, the demo repository's
  token, the service identity's item); `tomSecretsBootstrapOf`.
- The one-instance channel names the build (`TomSecretsAppBuild`: the
  executable's path, version and process id) after the proof (`who`,
  `build`): `claim` answers `TomSecretsInstanceClaimed`,
  `TomSecretsInstanceHandedOver` (the same build) or
  `TomSecretsInstanceOther` (another build, or one before `who`); a
  build's `quit` ends it (`quitOther`; a build before `who` through the
  process on its port, `tomSecretsPidListeningOn`). A launch of a build
  before `who` is still taken.
- `TomSecretsOtherLoginItems`: the login items of the product's other
  builds, found (macOS `sfltool dumpbtm`, Windows `Run`, Linux autostart)
  and removed (macOS: `--remove-login-item` from 0.1.36 on, else System
  Settings).
- The one-instance channel (tsm_vuln6): `app.port` holds the port and a
  token made at each start (mode 0600 in the user's data directory); a
  launch and the running app prove the token to each other with
  HMAC-SHA256 over nonces, never sending it, so another user's process can
  neither raise the window nor name an entry, and whatever answers on a
  stale port does not keep the app from starting.

- `activeWindow` on macOS (the AX window id and pid, `proc_pidpath`),
  Windows (the HWND, `GetWindowThreadProcessId`,
  `QueryFullProcessImageNameW`) and X11 (the window, `_NET_WM_PID`,
  `/proc/<pid>/exe`) for auto-type's window binding (tsm_vuln4).

- macOS: the host's keychain is the app's own item (`tsm.keys.app`,
  `TomSecretsKeychainBundleStore`), the legacy `security`-made admin keys
  moved into it once; the First run's keychain is a
  `TomSecretsStagedSecretStore` for the service (tsm_vuln3).

- The app's own service (protocol.md 6.7): `TomSecretsInAppServiceHost`
  starts the service as the app's child process over its standard input
  and output, pins its identity from its status line, and ends it with
  its channel; `TomSecretsDesktopServiceHosts` offers it beside this
  machine's running service (not under a Windows system install);
  `--choose-service` (`tomSecretsChooseServiceArgument`).
- A Windows system install (`tsm install --system`): the service host
  starts the user's system service through the service control manager
  (`TomSecretsDesktopServiceHost.systemUser`), takes it as not running
  rather than not set up, and claims it with the master password.
- The service host checks the service's identity key on every admin
  connection (protocol.md 6.1): the pins in the file it shares with `tsm`
  (`TomSecretsDesktopServiceHost.pins`, `TSM_CONFIG_DIR`), the primitives
  in process; it pins the key of a service it started, of a service whose
  words the user compared (`trustService`), and of the other devices'
  services (`pinDevices`).
- AutoFill passkeys (macOS 14): `ASPasskeyCredentialIdentity` beside the
  password identities; the pending file of the passkeys the extension made,
  read with the lasting pending key and replaced only when unchanged
  (coordinated with the extension).
- Auto-type's keyboard through FFI, no plugin: `TomSecretsMacKeyboard`
  (`CGEventPost`, the Accessibility API and its prompt, secure input),
  `TomSecretsWindowsKeyboard` (`SendInput`, `GetWindowTextW`),
  `TomSecretsX11Keyboard` (XTest, `_NET_WM_NAME`; Wayland refused,
  `tomSecretsX11Unavailable`); `tomSecretsDesktopKeyboard`.
- Global hotkeys with this package's own platform code (DP-32): macOS
  Carbon `RegisterEventHotKey`, Windows `RegisterHotKey` on
  `tom_secrets_desktop/hotkeys` (`TomSecretsChannelHotkeys`), X11
  `XGrabKey` through FFI (`TomSecretsX11Hotkeys`);
  `tomSecretsDesktopHotkeys`.
- Notification buttons (`TomSecretsNotifier.notify`'s `actions`): macOS
  categories registered at the start (`actionCategories`), Linux and Windows
  actions; a button runs its action, a click the notification's.
- The macOS AutoFill port (`TomSecretsMacAutofill`, channel
  `tom_secrets_desktop/autofill`): the provider's state, the snapshot key
  into the keychain under Touch ID, the snapshot into the App Group
  container, removal, the QuickType identities, System Settings opened.
- `TomSecretsSingleInstance` passes the entry a later launch names
  (`--show-entry`, the browser host's `openApp`) to the running app;
  `TomSecretsDesktopServiceHost.browserHostExecutable`, the browser host
  beside the service.
- The OS unlock: `tomSecretsDesktopOsUnlock()` (Touch ID on macOS, Windows
  Hello on Windows, none on Linux) over `tom_biometric_storage`'s
  `TomBiometricGatedSecretStore`; `TomSecretsAdminClientChannel.unlockWithBundle`.
- `TomSecretsDesktopSessionEvents`: the screen lock and sleep from this
  package's own code (`tom_secrets_desktop/session`: macOS distributed
  notifications and NSWorkspace, Windows `WM_WTSSESSION_CHANGE` and
  `WM_POWERBROADCAST`).
- Start at login on Windows and Linux is this package's own code (the `Run`
  key through `win32_registry` 3, an XDG autostart entry) in place of
  `launch_at_startup`, which holds `win32` 5.
- `TomSecretsBonsoirPairingDiscovery` moved to `tom_secrets_ui`, which the
  mobile app shares; this package no longer depends on `bonsoir`.
- `tom_credentials_ui` and `tom_host_ui` from pub.dev in place of
  `tom_reusable_ui` by path; no `pubspec_overrides.yaml` any more.
- The desktop implementations of `tom_secrets_ui`'s ports: the service host,
  tray, window, notifications, start at login, screen-capture exclusion,
  protected clipboard, preferences, files, the print path (`printing`),
  opening web pages (`url_launcher`) and one instance per user.
- A machine without `bootstrap.yaml` answers not set up; the first run
  writes into the data directory and the OS keychain.
- The service is looked for beside the app, then in the app's distribution
  (`tsm/bin`).
- Attaching removes the admin keys of services that are gone; stopping the
  service removes its key (`TomSecretsAdminKeyring`).
