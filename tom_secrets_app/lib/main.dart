// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Tom Secrets Manager's desktop app: the composition root (part-app).
///
/// One instance per user (a second launch brings the window to the front);
/// started at login with `--hidden` it starts in the tray (DP-30). The host's
/// capabilities come from `tom_secrets_desktop`, the screens from
/// `tom_secrets_ui`.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAlertState,
        TomSecretsDataDirectoryException,
        tomSecretsAlertStateFile,
        tomSecretsDataDirectory,
        tomSecretsPrepareDataDirectory;
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'src/app_version.dart';

/// The app's name, in the window title, the tray and notifications.
const String appName = 'Tom Secrets Manager';

/// [body] run in the scope tom_secrets_desktop is mounted under
/// (`tomSecretsDesktopScope`): what it constructs reads its texts there.
T inDesktop<T>(T Function() body) => tomSecretsDesktopScope.runInScope(body);

Future<void> main(List<String> args) async {
  // The self-check of the app's own service (`--check-service <data
  // directory>`): no window, its result written there.
  // The desktop's components read their texts in the scope tom_secrets_desktop
  // is mounted under (`desktop`, buildkit.yaml).
  if (await inDesktop(() => tomSecretsRunServiceCheck(args))) exit(0);
  WidgetsFlutterBinding.ensureInitialized();
  // The texts and the UI authorization, before the first widget (i18n.md
  // § 8, ui_authorization.md § 7): assembled by `buildkit :tom-resources`.
  await tomSecretsInstallAppResources('tom_secrets_app');
  // The theme resource, with the user's overrides file laid over it
  // (tsm_i18n3): before the first widget builds its theme.
  tomSecretsInstallTheme(
    await tomSecretsLoadTheme(overrides: await tomSecretsReadThemeOverrides()),
  );
  // `--remove-login-item`: another build asks this one to remove its own
  // login item (a build removes only its own registration), then it ends.
  if (args.contains(tomSecretsRemoveLoginItemArgument)) {
    try {
      await TomSecretsDesktopLoginItem(appName: appName).setEnabled(false);
    } on Object {
      // Not registered: nothing to remove.
    }
    exit(0);
  }
  final hidden = args.contains(tomSecretsHiddenArgument);
  // Shift (Alt on Windows) held at the start, or `--choose-service`: the
  // choice of the service, whatever is remembered.
  final keys = HardwareKeyboard.instance;
  final askService =
      args.contains(tomSecretsChooseServiceArgument) ||
      (Platform.isWindows ? keys.isAltPressed : keys.isShiftPressed);
  final data = tomSecretsDataDirectory(environment: Platform.environment);
  // The app's own files (its preferences, the one-instance port) go there:
  // the folder is the user's alone first (0700, files 0600; Windows the
  // user-only ACL).
  try {
    await tomSecretsPrepareDataDirectory(data);
  } on TomSecretsDataDirectoryException {
    // Why it goes on: the service refuses to start in the same folder, and
    // the connect screen shows that refusal with its reason.
  }
  // The device's own preferences, and the language kept there (else the
  // system's, tsm_i18n12) installed before the first window.
  final preferences = await TomSecretsFilePreferences.open(
    File('$data${Platform.pathSeparator}app-preferences.json'),
  );
  await TomSecretsLanguage(
    app: 'tom_secrets_app',
    preferences: preferences,
    preferenceKey: TomSecretsLanguage.desktopPreferenceKey,
  ).start();

  // `--show-entry <store>/~<uuid>`: the browser host's openApp (part-browser)
  // asks for an entry; a running app is told it and comes to the front.
  final at = args.indexOf(tomSecretsShowEntryArgument);
  final entry = at >= 0 && at + 1 < args.length ? args[at + 1] : null;
  final entryRequests = TomSecretsEntryRequests();
  if (entry != null) entryRequests.request(entry);
  // [D] A requested entry's link the OS opened (`tsm-entry:`, protocol.md
  // 5.11): the argument on Windows and Linux, the links channel on macOS.
  final entryLink = tomSecretsEntryLinkArgument(args);
  if (entryLink != null) entryRequests.request(entryLink);
  // [D] An invitation link the OS opened (`tsm-invite:`, protocol.md
  // 6.19): the argument on Windows and Linux, the links channel on macOS;
  // a running app is handed it and opens Add a realm at the invitation.
  final inviteLink = tomSecretsInviteLinkArgument(args);
  final inviteLinks = TomSecretsInviteLinks();
  if (inviteLink != null) inviteLinks.request(inviteLink);

  TomSecretsWindowHost? shown;
  // One instance per build: a launch of the same build hands over to the
  // running one; another build (another path or version, an old
  // development build still a login item) is named and may be quit.
  final build = TomSecretsAppBuild.current(tomSecretsAppVersion);
  Future<TomSecretsInstanceClaim> claim() => TomSecretsSingleInstance.claim(
    File('$data${Platform.pathSeparator}app.port'),
    build: build,
    entry: entry ?? inviteLink ?? entryLink,
    onActivate: (asked) {
      unawaited(shown?.show());
      if (asked == null) return;
      if (!inviteLinks.request(asked)) entryRequests.request(asked);
    },
    // Another build asked this one to end (its user chose "Quit it").
    onQuit: () => exit(0),
  );
  var claimed = await claim();
  if (claimed is TomSecretsInstanceHandedOver) exit(0);
  TomSecretsPluginWindow? asked;
  if (claimed case final TomSecretsInstanceOther other) {
    asked = await TomSecretsPluginWindow.create(
      title: appName,
      hideOnClose: false,
    );
    final start = Completer<bool>();
    runApp(
      TomSecretsAppResourcesRoot(
        // The screen is tom_secrets_ui's: constructed in its mount.
        scope: tomSecretsUiScope,
        app: () => MaterialApp(
          title: appName,
          debugShowCheckedModeBanner: false,
          locale: tomSecretsLocale,
          supportedLocales: tomSecretsLocales,
          localizationsDelegates: tomSecretsLocalizationsDelegates,
          theme: tomSecretsTheme(Brightness.light),
          darkTheme: tomSecretsTheme(Brightness.dark),
          home: TomSecretsOtherInstanceScreen(
            path: other.build?.path,
            version: other.build?.version,
            onQuit: () => TomSecretsSingleInstance.quitOther(other),
            onStart: () => start.complete(true),
            onCancel: () => start.complete(false),
          ),
        ),
      ),
    );
    if (!await start.future) exit(0);
    claimed = await claim();
  }
  if (claimed is! TomSecretsInstanceClaimed) exit(0);

  TomSecretsTray? tray;
  try {
    tray = TomSecretsPluginTray();
  } on Object {
    // No tray here (a Linux desktop without a StatusNotifierItem host): the
    // window stays reachable by minimising instead of hiding.
    tray = null;
  }
  // The window of the question above, when it was asked, goes on.
  final TomSecretsPluginWindow window;
  if (asked != null) {
    window = asked..hideOnClose = tray != null;
  } else {
    window = await TomSecretsPluginWindow.create(
      title: appName,
      hidden: hidden && tray != null,
      hideOnClose: tray != null,
    );
  }
  shown = window;
  TomSecretsNotifier? notifier;
  try {
    notifier = await inDesktop(() => TomSecretsPluginNotifier.create(appName));
  } on Object {
    notifier = null;
  }
  // TSM_LOGIN_ITEM=off: a development run neither registers its build as a
  // login item nor keeps one it registered before (DP-30 is the installed
  // app's default).
  TomSecretsLoginItem? loginItem = TomSecretsDesktopLoginItem(appName: appName);
  // The login items of the product's other builds, offered for removal at
  // the start (not on a development run: the installed app is "other" there).
  TomSecretsStaleLoginItems? staleLoginItems = TomSecretsOtherLoginItems(
    appName: appName,
  );
  if (Platform.environment['TSM_LOGIN_ITEM'] == 'off') {
    staleLoginItems = null;
    try {
      await loginItem.setEnabled(false);
    } on Object {
      // Not registered, or the platform refuses: nothing to undo.
    }
    loginItem = null;
  }
  final files = inDesktop(TomSecretsDesktopFiles.new);
  final serviceHost = inDesktop(TomSecretsDesktopServiceHost.new);
  // The texts of the desktop's functions called later (leaving the demo,
  // setting the machine up again).
  final desktopTexts = tomSecretsDesktopTexts();
  // The app's own service (the default), this machine's running one and
  // the remote services paired (protocol.md 6.9), chosen at the start
  // (part-app, "Which service").
  final serviceHosts = TomSecretsDesktopServiceHosts(
    serviceHost,
    remotes: inDesktop(
      () => TomSecretsDesktopRemoteServices(
        preferences: preferences,
        keychain: serviceHost.keychainStore,
      ),
    ),
  );
  // The service installed on its own (tsm install): found first,
  // and this app named in its record so it stays admitted.
  final serviceInstaller = TomSecretsDesktopServiceInstaller(serviceHost)
    ..recordApp();
  final home =
      Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  final host = TomSecretsHost(
    service: serviceHost,
    serviceHosts: serviceHosts,
    askServiceAtStart: askService,
    serviceInstaller: serviceInstaller,
    tray: tray,
    window: window,
    notifier: notifier,
    loginItem: loginItem,
    staleLoginItems: staleLoginItems,
    captureGuard: TomSecretsPlatformCaptureGuard(),
    // The OS unlock (Touch ID, Windows Hello; none on Linux) and the screen
    // lock and sleep it senses for the service (part-os-unlock).
    osUnlock: tomSecretsDesktopOsUnlock(),
    sessionEvents: TomSecretsDesktopSessionEvents(),
    autofill: inDesktop(tomSecretsDesktopAutofill),
    // Windows 11: the passkey plugin in the app's MSIX package, its
    // passkeys' names listed in Windows' passkey dialog.
    // The plugin is the package's (Windows starts it from there), also
    // when the service runs installed on its own.
    windowsPasskeys: inDesktop(
      () => tomSecretsDesktopWindowsPasskeys(
        serviceExecutable: serviceHost.distributionServiceExecutable,
      ),
    ),
    // Auto-type (FFI into the OS; X11 only on Linux, DP-41) and the global
    // hotkeys of quick access and auto-type (part-app).
    keyboard: inDesktop(tomSecretsDesktopKeyboard),
    hotkeys: inDesktop(tomSecretsDesktopHotkeys),
    macOS: Platform.isMacOS,
    preferences: preferences,
    keyFiles: files,
    files: files,
    // A TOTP's QR code from the clipboard's picture or the screen (an image
    // file goes through files).
    qrSources: inDesktop(TomSecretsDesktopQrSources.new),
    printer: const TomSecretsDesktopPrinter(),
    openUrl: tomSecretsDesktopOpenUrl,
    clipboard: tomSecretsDesktopClipboard(),
    // Pairing on the LAN finds the other machine by the code alone.
    pairingDiscovery: const TomSecretsBonsoirPairingDiscovery(),
    startedHidden: hidden,
    // The First run wizard's last step offers the import and pairing
    // another desktop (part-app).
    firstRunActions: {
      TomSecretsFirstRunActions.import: tomSecretsShowImport,
      TomSecretsFirstRunActions.pair: tomSecretsShowPairing,
    },
    // Settings › Integrations writes into this user's tool and browser
    // configuration; the git helper links to the tsm beside the service.
    integrationPaths: home == null
        ? null
        : (
            home: home,
            tsmExecutable: serviceHost.tsmExecutable,
            // The browsers' manifests name the host beside the service.
            browserHostExecutable: serviceHost.browserHostExecutable,
          ),
    entryRequests: entryRequests,
    inviteLinks: inviteLinks,
    // "Leave the demo vault": this machine's demo setup moved aside, the
    // First run next (the service is stopped first by the app).
    leaveDemo: () async => tomSecretsSetDemoAside(
      dataDirectory: data,
      keychain: Platform.isMacOS ? null : await serviceHost.keychainStore(),
      texts: desktopTexts,
    ),
    // "Set this machine up again…" (tsm_ux16): any setup moved aside, its
    // keychain items removed, the First run next (the service is stopped
    // first by the app).
    setUpAgain: (relays) async => tomSecretsSetMachineAside(
      dataDirectory: data,
      keychain: Platform.isMacOS ? null : await serviceHost.keychainStore(),
      relays: relays,
      texts: desktopTexts,
    ),
    // The owner key of tsm servers (protocol.md 6.26): in the app's own
    // keychain item, beside its admin keys and the remote-admin link key.
    ownerKeychain: serviceHost.keychainStore,
    // The alerts on unusual use (protocol.md 7.8): the state beside the
    // pin file, shared with tsm alerts.
    alertState: TomSecretsAlertState(
      File(tomSecretsAlertStateFile(environment: serviceHost.environment)),
    ),
  );
  // [D] The links macOS opens come over the plugin's channel; on Windows
  // and Linux a plain install registers the scheme for itself.
  unawaited(
    TomSecretsDesktopLinks.listen((link) {
      unawaited(shown?.show());
      if (!inviteLinks.request(link)) entryRequests.request(link);
    }),
  );
  unawaited(
    TomSecretsLinkRegistration(appId: 'de.kyaw.tomSecretsApp').ensure(),
  );
  runApp(
    TomSecretsAppResourcesRoot(
      scope: tomSecretsUiScope,
      app: () => TomSecretsApp(host: host),
    ),
  );
}
