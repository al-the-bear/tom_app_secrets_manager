// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The host capabilities the screens use beyond the service: the tray or
/// menu bar, the window, system notifications, start at login, keeping the
/// window out of screen capture, the device's own preferences and the files
/// an entry carries (part-app). The desktop implements them in
/// `tom_secrets_desktop`; [TomSecretsHost.headless] is the set for tests.
library;

import 'dart:io' show InternetAddress;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/widgets.dart' show BuildContext, Widget;
import 'package:tom_basics/utilities.dart'
    show TomClipboardPort, TomProtectedClipboard;
import 'package:tom_core_storage/settings.dart'
    show TomGatedSecretStore, TomSecretStore;
import 'package:tom_credentials_ui/tom_credentials_ui.dart'
    show TomKeyFilePicker;
import 'package:tom_host_ui/tom_host_ui.dart' show TomFlutterClipboardPort;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAlertState;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsBreachCheck, TomSecretsRelay, TomSecretsRelayId;

import '../state/auto_type.dart';
import '../state/qr_reader.dart';
import '../state/autofill.dart';
import '../state/windows_passkeys.dart';
import '../state/entry_requests.dart';
import '../state/invite_links.dart';
import 'service_host.dart';

import 'pairing_discovery.dart';

/// The three states of the tray icon.
enum TomSecretsTrayState {
  /// The service is locked.
  locked,

  /// The service is unlocked.
  unlocked,

  /// Something waits: an unlock or approval request, a key expiring.
  attention,
}

/// One item of the tray menu.
final class TomSecretsTrayItem {
  /// An item labelled [label]; [onSelected] null shows it disabled (a status
  /// line).
  const TomSecretsTrayItem(this.label, {this.onSelected}) : separator = false;

  /// A separator line.
  const TomSecretsTrayItem.separator()
    : label = '',
      onSelected = null,
      separator = true;

  /// What it says.
  final String label;

  /// What it does, or null for a disabled line.
  final void Function()? onSelected;

  /// Whether it is a separator.
  final bool separator;
}

/// The icon in the macOS menu bar, the Windows notification area or the
/// Linux tray.
abstract interface class TomSecretsTray {
  /// Shows [state] with [tooltip] and the menu [items].
  Future<void> update({
    required TomSecretsTrayState state,
    required String tooltip,
    required List<TomSecretsTrayItem> items,
  });

  /// Removes the icon.
  Future<void> dispose();
}

/// The app's one window.
abstract interface class TomSecretsWindowHost {
  /// Shows the window and brings it to the front.
  Future<void> show();

  /// Hides the window; the app keeps running in the tray (DP-30).
  Future<void> hide();

  /// Whether the window is shown.
  Future<bool> isVisible();

  /// Ends the app: only from the tray menu (DP-30). The service keeps
  /// running (BP-14).
  Future<void> quit();
}

/// A button of a notification.
final class TomSecretsNotificationAction {
  /// The button [label]; [onPressed] runs when it is pressed. [id] names it
  /// to the system.
  const TomSecretsNotificationAction({
    required this.id,
    required this.label,
    required this.onPressed,
  });

  /// The action's identifier (letters, digits and `-`).
  final String id;

  /// The button's text.
  final String label;

  /// What it does.
  final void Function() onPressed;
}

/// A system notification.
abstract interface class TomSecretsNotifier {
  /// Shows [title] with [body]; [onClick] runs when the user clicks it, an
  /// action of [actions] when its button is pressed. Never carries a value
  /// (part-app, Notifications).
  Future<void> notify({
    required String title,
    required String body,
    void Function()? onClick,
    List<TomSecretsNotificationAction> actions = const [],
  });
}

/// Starting the app at login, hidden in the tray (DP-30).
abstract interface class TomSecretsLoginItem {
  /// Whether the app starts at login.
  Future<bool> isEnabled();

  /// Turns starting at login on or off.
  Future<void> setEnabled(bool enabled);
}

/// A login item of another build of the product (an old development
/// build, one from before a rename), found at the start.
@immutable
final class TomSecretsStaleLoginItem {
  /// The item of the build at [path] (the app bundle on macOS, the
  /// executable elsewhere), of [version] when known; [removable] when this
  /// app can remove it (else the OS's settings switch it off).
  const TomSecretsStaleLoginItem({
    required this.path,
    this.version,
    this.removable = true,
  });

  /// Where the other build is.
  final String path;

  /// Its version, when known.
  final String? version;

  /// Whether [TomSecretsStaleLoginItems.remove] can remove it.
  final bool removable;

  @override
  bool operator ==(Object other) =>
      other is TomSecretsStaleLoginItem &&
      other.path == path &&
      other.version == version &&
      other.removable == removable;

  @override
  int get hashCode => Object.hash(path, version, removable);
}

/// The login items of the product's other builds: found at the start and
/// offered for removal (part-app, "Tray and menu bar").
abstract interface class TomSecretsStaleLoginItems {
  /// Whether reading the login items asks the user for a password (macOS:
  /// the Background Task Management records need an administrator's): then
  /// they are read only when the user asks (Settings \u203a This app), never
  /// at the start.
  bool get asksForPassword;

  /// The other builds' login items.
  Future<List<TomSecretsStaleLoginItem>> find();

  /// Removes [item]; whether it is gone.
  Future<bool> remove(TomSecretsStaleLoginItem item);

  /// Opens where the OS lists the login items (macOS: System Settings ›
  /// General › Login Items); false where there is none to open.
  Future<bool> openSettings();
}

/// A signal of the desktop session the app senses for the service (part-
/// service: the app is the sensor of the screen lock and of sleep).
enum TomSecretsSessionEvent {
  /// The screen was locked.
  screenLocked,

  /// The system goes to sleep.
  sleep,
}

/// The desktop session's signals: macOS distributed notifications, Windows
/// `WM_WTSSESSION_CHANGE` and `WM_POWERBROADCAST`.
abstract interface class TomSecretsSessionEvents {
  /// The signals as they come.
  Stream<TomSecretsSessionEvent> get events;
}

/// The OS unlock of this host (part-os-unlock): the gated store the unlock
/// bundle is kept in, and how the platform's check is named.
final class TomSecretsOsUnlockHost {
  /// The OS unlock over [store], its check named [label] ("Touch ID",
  /// "Windows Hello"); while [keepSaved] answers true, every unlock with
  /// the master password keeps a saved item (mobile: the first unlock types
  /// the password, the next ones use biometrics, part-mobile; the user's
  /// switch turns it off).
  const TomSecretsOsUnlockHost({
    required this.store,
    required this.label,
    this.keepSaved,
  });

  /// The gated store.
  final TomGatedSecretStore store;

  /// The check's name, for the buttons and the settings.
  final String label;

  /// Whether an unlock with the password keeps a saved item now; null:
  /// never (the desktop's "Remember the master password" decides).
  final bool Function()? keepSaved;
}

/// Keeping the window out of screenshots and screen sharing (DP-33).
abstract interface class TomSecretsCaptureGuard {
  /// Whether this platform can do it (macOS and Windows; not Linux).
  bool get supported;

  /// Excludes the window from capture, or allows it again; answers whether
  /// the platform did it.
  Future<bool> setExcluded(bool excluded);
}

/// What a port refuses, as the user reads it: [text] is worded by the port
/// from its texts (or is the platform's own words), so it is shown as it
/// is, with no type prefix ("Bad state: ") in front. A hotkey taken by
/// another program, a pending passkeys file that keeps changing.
final class TomSecretsPortRefused implements Exception {
  /// A refusal told by [text].
  const TomSecretsPortRefused(this.text);

  /// Why, as the user reads it.
  final String text;

  @override
  String toString() => text;
}

/// The device's own preferences (the view switches, the capture setting):
/// kept per device, never synced.
abstract interface class TomSecretsPreferences {
  /// The value of [key], or null.
  String? read(String key);

  /// Sets [key] to [value]; null removes it.
  Future<void> write(String key, String? value);
}

/// A file a user picks or saves: an entry's attachments, an export to
/// import.
abstract interface class TomSecretsFiles {
  /// A file the user picks: its name and bytes, or null when cancelled.
  Future<({String name, Uint8List bytes})?> pick();

  /// Saves [bytes] where the user chooses, suggesting [name]; answers
  /// whether it was saved.
  Future<bool> save(String name, Uint8List bytes);

  /// A path the user chooses, without reading or writing it: a file to
  /// create ([save], suggesting [suggestedName]) or one that exists; null
  /// when cancelled.
  Future<String?> choosePath({required bool save, String? suggestedName});

  /// The bytes of the file at [path] (one [choosePath] answered).
  Future<Uint8List> read(String path);

  /// Deletes the file at [path] (an export the user imported, which holds
  /// every password in plaintext); answers whether it is gone.
  Future<bool> delete(String path);
}

/// The platform's print path: a PDF handed to the system print dialog.
abstract interface class TomSecretsPrinter {
  /// Shows the print dialog for [pdf], named [name]; answers whether it was
  /// printed (false when the user cancelled).
  Future<bool> printPdf(String name, Uint8List pdf);
}

/// What the last step of the First run wizard offers to start (part-app,
/// First run, step 4), by its id in [TomSecretsFirstRunActions].
typedef TomSecretsFirstRunAction = Future<void> Function(BuildContext context);

/// The ids of the First run wizard's offers.
abstract final class TomSecretsFirstRunActions {
  /// The 1Password or Enpass import.
  static const String import = 'import';

  /// Pairing another desktop machine.
  static const String pair = 'pair';
}

/// [TomSecretsPreferences] in memory.
final class TomSecretsMemoryPreferences implements TomSecretsPreferences {
  /// Preferences starting with [values].
  TomSecretsMemoryPreferences([Map<String, String> values = const {}])
    : _values = Map.of(values);

  final Map<String, String> _values;

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
  }
}

/// [TomSecretsCaptureGuard] of a platform that cannot exclude a window.
final class TomSecretsNoCaptureGuard implements TomSecretsCaptureGuard {
  /// The guard.
  const TomSecretsNoCaptureGuard();

  @override
  bool get supported => false;

  @override
  Future<bool> setExcluded(bool excluded) async => false;
}

/// The camera reading a QR code (part-mobile: the desktop's pairing code,
/// a TOTP secret's code), on a host that has one.
abstract interface class TomSecretsCodeScanner {
  /// Shows the camera, titled [title], until a QR code is read: answers its
  /// text, or null when the user closed it (or the camera was refused).
  Future<String?> scan(BuildContext context, {required String title});
}

/// Where a desktop reads a QR code from besides an image file (a TOTP's
/// setup code): a picture on the clipboard and a capture of the screen
/// through the system's own picker. The image is handed over in memory and
/// never written to a file by the app.
abstract interface class TomSecretsQrSources {
  /// The picture on the clipboard, or null when it holds none.
  Future<TomSecretsQrImage?> clipboardImage();

  /// Whether this desktop can capture the screen (macOS 14 and later,
  /// Windows 10 1903 and later, Linux with the screenshot portal).
  bool get canCaptureScreen;

  /// A capture of the window or screen the user picks in the system's
  /// picker, or null when cancelled. Throws [TomSecretsQrException] when
  /// the system refuses (no permission, no picker).
  Future<TomSecretsQrImage?> captureScreen();
}

/// Everything the app's host provides.
final class TomSecretsHost {
  /// A host; only [service] is required.
  const TomSecretsHost({
    required this.service,
    this.tray,
    this.window,
    this.notifier,
    this.loginItem,
    this.staleLoginItems,
    this.captureGuard = const TomSecretsNoCaptureGuard(),
    required this.preferences,
    this.keyFiles,
    this.files,
    this.printer,
    this.openUrl,
    this.pairingAddresses,
    this.demoToken,
    this.createDemo,
    this.leaveDemo,
    this.setUpAgain,
    this.pairingAllowsLoopback = false,
    this.pairingDiscovery,
    this.clipboard = const TomFlutterClipboardPort(),
    this.startedHidden = false,
    this.firstRunActions = const {},
    this.integrationPaths,
    this.osUnlock,
    this.sessionEvents,
    this.systemVaultsReadOnly = false,
    this.shell,
    this.clipboardClearAfter,
    this.scanner,
    this.qrSources,
    this.attachmentsShare = false,
    this.unlockFooter,
    this.entryRequests,
    this.inviteLinks,
    this.autofill,
    this.windowsPasskeys,
    this.breachCheck,
    this.keyboard,
    this.hotkeys,
    this.macOS = false,
    this.sendsShares = true,
    this.handheld = false,
    this.mailboxRelayFor,
    this.serviceInstaller,
    this.serviceHosts,
    this.askServiceAtStart = false,
    this.alertState,
    this.ownerKeychain,
    this.oidcIssuerCheck,
  });

  /// A host with the service only, for tests and a host without desktop
  /// capabilities.
  factory TomSecretsHost.headless(TomSecretsServiceHost service) =>
      TomSecretsHost(
        service: service,
        preferences: TomSecretsMemoryPreferences(),
      );

  /// The system's password AutoFill (macOS: the credential provider's
  /// snapshot and QuickType identities), or null where there is none.
  final TomSecretsAutofillPort? autofill;

  /// **[C]** The Windows passkey plugin (Windows 11: the plugin beside
  /// the service in the app's MSIX package), or null elsewhere.
  final TomSecretsWindowsPasskeysPort? windowsPasskeys;

  /// The breach check the health report asks (part-password-manager,
  /// DP-39); null: the Have I Been Pwned range API over a client of the
  /// app's own.
  final TomSecretsBreachCheck? breachCheck;

  /// The keyboard auto-type types with (part-password-manager, DP-41), or
  /// null where the app has none (the phone).
  final TomSecretsKeyboard? keyboard;

  /// The global hotkeys of quick access and auto-type, or null.
  final TomSecretsHotkeys? hotkeys;

  /// **[C]** Builds the relay server a shared vault's mailbox is on (a test
  /// hands in its own); null: `TomSecretsServerRelay` (part-relay).
  final TomSecretsRelay Function(TomSecretsRelayId id)? mailboxRelayFor;

  /// Whether the app runs on macOS (the default hotkeys use Cmd).
  final bool macOS;

  /// **[C]** Whether this device sends shares (single-entry exports,
  /// part-sharing): the desktop app does; a phone only receives them
  /// (BP-32).
  final bool sendsShares;

  /// Whether the app runs on a phone or tablet (the mobile app): the texts
  /// say "device" for "machine", and what only a desktop has is not shown
  /// (auto-type, the browser extension's and git's proposals).
  final bool handheld;

  /// The secrets service; with [serviceHosts] the host of the kind the
  /// start-up choice takes first (it is not used then).
  final TomSecretsServiceHost service;

  /// The services the app chooses from at start-up (the desktop: its own
  /// service and this machine's running one), or null: [service] alone.
  final TomSecretsServiceHosts? serviceHosts;

  /// Whether this start shows the choice of the service whatever is
  /// remembered (Shift, Alt on Windows, held at the start).
  final bool askServiceAtStart;

  /// **[C]** Where the alerts on unusual use keep what was told and
  /// decided (protocol.md 7.8; the desktop: `alerts.json` beside the pin
  /// file, shared with `tsm alerts`), or null where this device computes
  /// no alerts (the phone): then Clients has no Alerts.
  final TomSecretsAlertState? alertState;

  /// **[D]** The keychain the owner key of tsm servers is kept in (the
  /// app's own item, beside its admin keys), or null where the host keeps
  /// none (the phone, a test): the Servers screen then makes or imports no
  /// key.
  final Future<TomSecretStore?> Function()? ownerKeychain;

  /// **[D]** Checks an OIDC issuer's discovery before the Servers screen
  /// adds a trust of the tenant key service (protocol.md 6.33); null: over
  /// HTTP (`tomSecretsCheckOidcIssuer`). Throws
  /// `TomSecretsOidcIssuerRefused`.
  final Future<void> Function(String issuer)? oidcIssuerCheck;

  /// Installs the service on its own, or null where the host has
  /// no install (the phone, a test).
  final TomSecretsServiceInstaller? serviceInstaller;

  /// The tray icon, where the platform has one.
  final TomSecretsTray? tray;

  /// The window.
  final TomSecretsWindowHost? window;

  /// System notifications.
  final TomSecretsNotifier? notifier;

  /// Start at login.
  final TomSecretsLoginItem? loginItem;

  /// The login items of the product's other builds, offered for removal.
  final TomSecretsStaleLoginItems? staleLoginItems;

  /// Screen-capture exclusion.
  final TomSecretsCaptureGuard captureGuard;

  /// The device's preferences.
  final TomSecretsPreferences preferences;

  /// The key-file picker of the unlock screen; without one only a password
  /// is asked for.
  final TomKeyFilePicker? keyFiles;

  /// Attachments: picking and saving files.
  final TomSecretsFiles? files;

  /// The print path (the emergency sheet), where the platform has one.
  final TomSecretsPrinter? printer;

  /// Opens a web page in the system browser (GitHub's token pages); answers
  /// whether it was opened. Without one the app shows the address to copy.
  final Future<bool> Function(Uri url)? openUrl;

  /// The addresses a pairing window listens on; null: this machine's LAN and
  /// VPN addresses (`tomSecretsPairingAddresses`).
  final Future<List<InternetAddress>> Function()? pairingAddresses;

  /// The public demo vault's GitHub token ("Try the demo vault"); null: read
  /// from the vault itself on GitHub (`tomSecretsDemoVaultToken`).
  final Future<String> Function()? demoToken;

  /// Writes a demo vault of the user's own with the demo repository's token
  /// for a device, answering its locator; null: on GitHub
  /// (`tomSecretsCreateDemoVault`).
  final Future<String> Function(String token, String device)? createDemo;

  /// Moves this machine's demo setup aside once its service stopped
  /// ("Leave the demo vault"): the next start finds no bootstrap and the
  /// First run opens. Answers where the setup went; null where the device
  /// leaves the demo otherwise (the phone: "Set this device up again").
  final Future<String> Function()? leaveDemo;

  /// Moves this machine's setup aside once its service stopped ("Set this
  /// machine up again…", tsm_ux16): the data folder to a folder beside it
  /// (nothing deleted), this setup's keychain items removed, the instance
  /// tokens of [relays] (the relay ids of Sharing › Relays) among them.
  /// The next start finds no bootstrap and the First run opens. Answers
  /// where the setup went; null where a device is set up again otherwise
  /// (the phone).
  final Future<String> Function(List<String> relays)? setUpAgain;

  /// Whether a pairing window may listen on loopback: tests only.
  final bool pairingAllowsLoopback;

  /// mDNS for pairing on the LAN (advertising an open window, finding one
  /// by its code's number), or null where the host has none (the address
  /// is typed then).
  final TomSecretsPairingDiscovery? pairingDiscovery;

  /// The clipboard protected values are copied to.
  final TomClipboardPort clipboard;

  /// Whether the app was started at login, hidden in the tray.
  final bool startedHidden;

  /// What the First run wizard's last step can start, by the ids of
  /// [TomSecretsFirstRunActions]; an offer without one is shown as not
  /// available yet.
  final Map<String, TomSecretsFirstRunAction> firstRunActions;

  /// Where the developer-tool and browser integrations write
  /// (part-os-integration, part-browser, Settings › Integrations): the
  /// user's home folder, `tsm`'s executable (the helper link goes beside
  /// it) and the browser host's (the browsers' manifests name it); null
  /// hides them.
  final ({String home, String? tsmExecutable, String? browserHostExecutable})?
  integrationPaths;

  /// The OS unlock (Touch ID, Windows Hello), or null where the platform has
  /// none (Linux, DP-70): then the master password is the only unlock.
  final TomSecretsOsUnlockHost? osUnlock;

  /// The desktop session's screen lock and sleep, or null.
  final TomSecretsSessionEvents? sessionEvents;

  /// Whether system vaults are read-only on this host (mobile, BP-40).
  final bool systemVaultsReadOnly;

  /// How long a copied value stays on the clipboard, asked at every copy (a
  /// setting the user may change); null: 30 seconds.
  final Duration Function()? clipboardClearAfter;

  /// The camera's QR reader (the mobile app), or null.
  final TomSecretsCodeScanner? scanner;

  /// The desktop's QR sources besides an image file (the clipboard, the
  /// screen), or null: a TOTP's QR code is then read from the camera
  /// ([scanner]) or an image file ([files]) only.
  final TomSecretsQrSources? qrSources;

  /// Whether [files]' save hands a file to the share sheet (the mobile
  /// app: an attachment is opened in another app) rather than to a save
  /// dialog.
  final bool attachmentsShare;

  /// Entries asked for from outside (`--show-entry`, the browser host's
  /// `openApp`): the vault browser shows each once the vaults are open; null:
  /// none come.
  final TomSecretsEntryRequests? entryRequests;

  /// **[D]** Invitation links (`tsm-invite:`) the OS opened: each opens "Add
  /// a realm" at the invitation once the app is unlocked; null: none come.
  final TomSecretsInviteLinks? inviteLinks;

  /// Shown below the unlock screen's form, or null (the mobile app: setting
  /// the device up again when its GitHub token was refused).
  final Widget Function(BuildContext context)? unlockFooter;

  /// The screen shown once unlocked, in place of the desktop's main shell
  /// (the mobile app's adaptive shell), or null.
  final Widget Function(BuildContext context, TomProtectedClipboard clipboard)?
  shell;
}
