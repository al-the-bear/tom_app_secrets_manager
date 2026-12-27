// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mobile app's composition: the setup screen until the phone is set
/// up, then the shared app (`tom_secrets_ui`) over the in-app engine, with
/// the mobile shell, system vaults read-only, the biometric unlock and the
/// mobile clipboard.
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:tom_basics/utilities.dart'
    show TomClipboardPort, TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_core_storage/settings.dart'
    show TomGatedSecretStore, TomSecretStore;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsBreachCheck, TomSecretsStore, tomSecretsPairingAddresses;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'mobile_autofill.dart';
import 'mobile_autofill_view.dart';
import 'mobile_documents.dart';
import 'mobile_engine.dart';
import 'mobile_realms.dart';
import 'mobile_host.dart';
import 'mobile_lifecycle.dart';
import 'mobile_passkeys.dart';
import 'mobile_ports.dart';
import 'mobile_setup.dart';
import 'mobile_shell.dart';
import 'setup_screen.dart';

/// The app.
class TomSecretsMobileApp extends TomStatefulWidget {
  /// The app over [preferences], [keychain] and [gated] (the biometric
  /// store) on [platform] (`ios`, `android`); [clipboard], [httpClient],
  /// [githubBaseUrl] and [receive] are for tests. Constructed in the scope
  /// the phone package is mounted under (`tomSecretsMobileScope`), where it
  /// reads its texts.
  TomSecretsMobileApp({
    super.key,
    required this.preferences,
    required this.keychain,
    required this.platform,
    this.gated,
    this.biometricLabel,
    this.clipboard,
    this.httpClient,
    this.githubBaseUrl,
    this.receive,
    this.profileExpiry = tomSecretsMobileProfileExpiry,
    this.scanner,
    this.discovery,
    this.ownAddresses,
    this.demoToken,
    this.documents,
    this.kdfMemoryLimit = TomSecretsMobileEngine.defaultKdfMemoryLimit,
    this.autofill,
    this.autofillUnlock,
    this.passkeyUnlock,
    this.assetLinks,
    this.breachCheck,
    this.inviteLinks,
  });

  /// **[D]** Invitation links (`tsm-invite:`) the OS opened: each opens
  /// "Add a realm" at the invitation once the phone is unlocked; null: none.
  final TomSecretsInviteLinks? inviteLinks;

  /// The device preferences.
  final TomSecretsPreferences preferences;

  /// The keychain of the keys and tokens.
  final TomSecretStore keychain;

  /// `ios` or `android`.
  final String platform;

  /// The biometric store of the OS unlock, or null without one.
  final TomGatedSecretStore? gated;

  /// The biometric check's name (Face ID, Touch ID, fingerprint), as the
  /// texts word it where it is handed over; null: the app's own word for
  /// biometrics.
  final String? biometricLabel;

  /// The clipboard port; default the app's channel.
  final TomClipboardPort? clipboard;

  /// The HTTP client to GitHub.
  final http.Client? httpClient;

  /// GitHub's API base URL.
  final String? githubBaseUrl;

  /// How a pairing is received.
  final TomSecretsMobileReceive? receive;

  /// When this build stops starting (iOS), read once at the start.
  final Future<DateTime?> Function() profileExpiry;

  /// The camera's QR reader (the desktop's pairing code, TOTP secrets), or
  /// null.
  final TomSecretsCodeScanner? scanner;

  /// mDNS finding the desktop's open pairing window, or null.
  final TomSecretsPairingDiscovery? discovery;

  /// This device's addresses; default its network interfaces'.
  final Future<List<InternetAddress>> Function()? ownAddresses;

  /// The public demo vault's GitHub token; default read from the vault
  /// itself on GitHub ([tomSecretsDemoVaultToken]).
  final Future<String> Function()? demoToken;

  /// The phone's documents (`file:` vaults, attachments), or null.
  final TomSecretsDocuments? documents;

  /// The most memory a vault's key derivation may take on this device.
  final int kdfMemoryLimit;

  /// The Android Autofill service's channel to the running app (answering
  /// from its memory, the proposals of `onSaveRequest`), or null.
  final TomSecretsAutofillPlatform? autofill;

  /// Set when the app runs as the service's unlock (`autofillMain`): it
  /// unlocks on an engine of its own, answers the request and ends.
  final TomSecretsAutofillUnlockPlatform? autofillUnlock;

  /// **[C]** Set when the app runs as the Credential Manager provider's
  /// unlock (`passkeyMain`): it unlocks on an engine of its own, answers
  /// the passkey request and ends.
  final TomSecretsPasskeyUnlockPlatform? passkeyUnlock;

  /// The Digital Asset Links checker of package matches.
  final TomSecretsAssetLinks? assetLinks;

  /// The breach check of the health report (DP-39); default the Have I Been
  /// Pwned range API over [httpClient].
  final TomSecretsBreachCheck? breachCheck;

  @override
  State<TomSecretsMobileApp> createState() => _MobileAppState();
}

class _MobileAppState extends TomState<TomSecretsMobileApp> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  // The shell's context, where the running app asks which vault a new
  // passkey of a site no vault holds goes into (tsm_ux1).
  final GlobalKey _shellKey = GlobalKey();

  late final TomSecretsMobileSetup _setup = TomSecretsMobileSetup(
    preferences: widget.preferences,
    keychain: widget.keychain,
    platform: widget.platform,
    httpClient: widget.httpClient,
    githubBaseUrl: widget.githubBaseUrl ?? 'https://api.github.com',
  );
  TomSecretsMobileEngine? _engine;

  /// **[D]** The phone's realms over [_engine] (protocol.md 6.15).
  TomSecretsMobileRealms? _realms;
  DateTime? _expiry;
  // The health report's breach check: the given one, else the range API
  // over the app's HTTP client (closed with the app when it made its own).
  late final TomSecretsBreachCheck _breachCheck =
      widget.breachCheck ?? TomSecretsBreachCheck(client: widget.httpClient);
  StreamSubscription<Object?>? _identities;
  late final TomSecretsAssetLinks _links =
      widget.assetLinks ?? TomSecretsAssetLinks(client: widget.httpClient);

  @override
  void initState() {
    super.initState();
    if (_setup.isSetUp) _open();
    unawaited(
      widget.profileExpiry().then((at) {
        if (mounted && at != null) setState(() => _expiry = at);
      }),
    );
  }

  /// An engine of the primary at [primaryLocator] over [preferences] and
  /// [keychain]: the phone's own, or a further realm's.
  TomSecretsMobileEngine _engineOf({
    required String primaryLocator,
    required String device,
    required TomSecretsPreferences preferences,
    required TomSecretStore keychain,
  }) => TomSecretsMobileEngine(
    primaryLocator: primaryLocator,
    device: device,
    platform: widget.platform,
    keychain: keychain,
    preferences: preferences,
    httpClient: widget.httpClient,
    githubBaseUrl: widget.githubBaseUrl ?? 'https://api.github.com',
    documents: widget.documents,
    kdfMemoryLimit: widget.kdfMemoryLimit,
  );

  void _open() {
    _engine = _engineOf(
      primaryLocator: _setup.primaryLocator!,
      device: _setup.device!,
      preferences: widget.preferences,
      keychain: widget.keychain,
    );
    _realms = TomSecretsMobileRealms(
      primary: _engine!,
      preferences: widget.preferences,
      keychain: widget.keychain,
      platform: widget.platform,
      build: _engineOf,
      receive: widget.receive ?? tomSecretsMobileReceive,
    );
    if (widget.autofillUnlock == null && widget.passkeyUnlock == null) {
      _attachAutofill(_engine!);
    }
  }

  /// A primary just made on this phone unlocked with its [password]: the
  /// user typed it twice a moment ago. A failure leaves the unlock screen,
  /// where it is typed again and the reason is shown.
  void _unlockNew(String password) {
    final engine = _engine;
    if (engine == null) return;
    unawaited(
      engine
          .request('unlock', {'password': password})
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  /// The service asks the running app (DP-175): its state, the logins from
  /// the vaults it holds, a login seen submitted (`proposal`).
  void _attachAutofill(TomSecretsMobileEngine engine) {
    final platform = widget.autofill;
    if (platform == null) return;
    final responder = TomSecretsAutofillResponder(
      stores: () => _fillStores(engine),
      links: _links,
    );
    final passkeys = TomSecretsPasskeyAnswerer(links: _links);
    // The provider lists passkeys without unlocking: their identities
    // follow every unlock and change.
    _identities?.cancel();
    // [D] Every realm's unlock, lock and change (protocol.md 6.15).
    _identities = (_realms?.events ?? engine.events).listen((_) {
      final stores = _fillStores(engine);
      if (stores != null) {
        unawaited(
          platform.setPasskeyIdentities(tomSecretsPasskeyIdentities(stores)),
        );
      }
    });
    platform.setHandler((method, arguments) async {
      if (method == 'passkey') {
        return passkeys.answer(
          TomSecretsPasskeyRequest.fromMap(
            arguments as Map<Object?, Object?>? ?? const {},
          ),
          _fillStores(engine),
          (passkey) => engine.keepPasskey(
            passkey,
            choose: (vaults) async {
              final context = _shellKey.currentContext;
              if (context == null) return null;
              return tomSecretsChoosePasskeyVault(
                context,
                rpId: passkey.relyingParty,
                userName: passkey.userName,
                vaults: vaults,
                scope: tomSecretsUiScope,
              );
            },
          ),
        );
      }
      if (method == 'proposal') {
        _deliverProposal(
          engine,
          (arguments as Map<Object?, Object?>).cast<String, Object?>(),
        );
        return null;
      }
      return responder.handle(method, arguments);
    });
    unawaited(
      platform.takeProposal().then((p) {
        if (p != null) _deliverProposal(engine, p);
      }),
    );
  }

  /// **[D]** The open stores of every unlocked realm (protocol.md 6.15),
  /// the phone's own realm first; null while every realm is locked. A new
  /// passkey is kept in the phone's own realm.
  Iterable<TomSecretsStore>? _fillStores(TomSecretsMobileEngine engine) {
    final open = [
      if (engine.autofillStores case final stores?)
        (
          realm: TomSecretsMobileRealms.defaultRealm,
          isDefault: true,
          stores: stores,
        ),
      for (final MapEntry(key: name, value: e)
          in (_realms?.realms ?? const {}).entries)
        if (e.autofillStores case final stores?)
          (realm: name, isDefault: false, stores: stores),
    ];
    return open.isEmpty ? null : TomSecretsFillStores(open);
  }

  /// A login the service saw submitted, handed to the Proposals screen once
  /// the app is unlocked (the lock forgets proposals).
  void _deliverProposal(TomSecretsMobileEngine engine, Map<String, Object?> p) {
    final url = p['url'];
    final userName = p['userName'];
    final password = p['password'];
    if (url is! String || userName is! String || password is! String) return;
    void deliver() => engine.propose(
      url: url,
      userName: userName,
      password: password,
      title: p['title'] as String?,
    );
    if (!engine.isLocked) {
      scheduleMicrotask(deliver);
      return;
    }
    unawaited(
      engine.events
          .firstWhere((e) => e['op'] == 'unlocked')
          .then((_) => scheduleMicrotask(deliver), onError: (_) {}),
    );
  }

  Future<void> _forget() async {
    final engine = _engine;
    unawaited(_identities?.cancel());
    _identities = null;
    unawaited(widget.autofill?.setPasskeyIdentities(const []));
    final realms = _realms;
    setState(() {
      _engine = null;
      _realms = null;
    });
    await (realms?.close() ?? engine?.close());
    await _setup.reset();
  }

  /// From the unlock screen (a refused GitHub token): asks, then forgets the
  /// setup. [context] is tom_secrets_ui's unlock screen's: the dialog reads
  /// the app's texts, in the scope the app was constructed in.
  Future<void> _forgetAsked(BuildContext context) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => widget.constructionScope.runInScope(() {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: 'app.setUpAgain.setUpAgainDialog',
          content: TomText(tomId: 'app.setUpAgain.explanationText'),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.of(context).pop(false),
              ),
            ),
            TomFilledButton(
              tomId: 'app.setUpAgain.confirmButton',
              key: const Key('tsm-mobile-unlock-setup-again-go'),
              onPressed: actions.trigger(
                'app.setUpAgain.confirmButton',
                () => Navigator.of(context).pop(true),
              ),
            ),
          ],
        );
      }),
    );
    if (sure == true) await _forget();
  }

  @override
  void dispose() {
    widget.autofill?.setHandler(null);
    unawaited(_identities?.cancel());
    unawaited(_realms?.close() ?? _engine?.close());
    if (widget.breachCheck == null) _breachCheck.close();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final engine = _engine;
    // tom_secrets_ui calls the unlock footer and the shell later, in its
    // own scope: they construct the app's widgets in the app's.
    final app = ScopeCapture(scope: widget.constructionScope);
    final autofillUnlock = widget.autofillUnlock;
    final passkeyUnlock = widget.passkeyUnlock;
    // The unlock of the Autofill service or of the passkey provider: ends
    // without an answer from Cancel.
    final Future<void> Function()? endUnlock =
        autofillUnlock?.cancel ?? passkeyUnlock?.cancel;
    if (engine == null && endUnlock != null) {
      return MaterialApp(
        // Every screen's and dialog's text can be selected (tsm_ux15).
        builder: tomSecretsSelectableApp,
        title: 'Tom Secrets',
        debugShowCheckedModeBanner: false,
        theme: tomSecretsTheme(Brightness.light),
        darkTheme: tomSecretsTheme(Brightness.dark),
        // The language shown (tsm_i18n12), for Material's own texts too.
        locale: tomSecretsLocale,
        supportedLocales: tomSecretsLocales,
        localizationsDelegates: tomSecretsLocalizationsDelegates,
        home: TomSecretsAutofillMessage.notSetUp(onClose: endUnlock),
      );
    }
    if (engine == null) {
      return MaterialApp(
        // Every screen's and dialog's text can be selected (tsm_ux15).
        builder: tomSecretsSelectableApp,
        title: 'Tom Secrets',
        debugShowCheckedModeBanner: false,
        theme: tomSecretsTheme(Brightness.light),
        darkTheme: tomSecretsTheme(Brightness.dark),
        // The language shown (tsm_i18n12), for Material's own texts too.
        locale: tomSecretsLocale,
        supportedLocales: tomSecretsLocales,
        localizationsDelegates: tomSecretsLocalizationsDelegates,
        home: TomSecretsMobileSetupScreen(
          setup: _setup,
          receive: widget.receive ?? tomSecretsMobileReceive,
          scanner: widget.scanner,
          discovery: widget.discovery,
          ownAddresses: widget.ownAddresses ?? tomSecretsPairingAddresses,
          demoToken: widget.demoToken ?? tomSecretsDemoVaultToken,
          onSetUp: ({unlockWith}) {
            setState(_open);
            if (unlockWith != null) _unlockNew(unlockWith);
          },
        ),
      );
    }
    final settings = engine.settings;
    Duration clearAfter() => Duration(seconds: settings.clipboardSeconds);
    final gated = widget.gated;
    // Read here, in the app's scope (below, tom_secrets_ui's is current).
    final biometricLabel =
        widget.biometricLabel ??
        TomTexts().text('app.osUnlock.biometricsMessage.text');
    return TomSecretsMobileLifecycle(
      key: ObjectKey(engine),
      engine: engine,
      furtherRealms: () => [...?_realms?.realms.values],
      // tom_secrets_ui's screens are constructed in its mount (`ui`).
      child: tomSecretsUiScope.runInScope(
        () => TomSecretsApp(
          host: TomSecretsHost(
            service: TomSecretsMobileServiceHost(engine, channel: _realms),
            preferences: widget.preferences,
            clipboard:
                widget.clipboard ??
                TomSecretsMobileClipboardPort(clearAfter: clearAfter),
            clipboardClearAfter: clearAfter,
            systemVaultsReadOnly: true,
            sendsShares: false,
            handheld: true,
            scanner: widget.scanner,
            inviteLinks: widget.inviteLinks,
            files: widget.documents == null
                ? null
                : TomSecretsMobileFiles(widget.documents!),
            attachmentsShare: true,
            breachCheck: _breachCheck,
            unlockFooter: app.wrap1(
              (BuildContext context) => endUnlock != null
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: TomSecretsAutofillUnlockCancel(
                        onCancel: endUnlock,
                      ),
                    )
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: TomTextButton(
                        tomId: 'app.unlock.setUpAgainButton',
                        key: const Key('tsm-mobile-unlock-setup-again'),
                        icon: const Icon(Icons.restart_alt_rounded),
                        onPressed: _actions.trigger(
                          'app.unlock.setUpAgainButton',
                          () => _forgetAsked(context),
                        ),
                      ),
                    ),
            ),
            osUnlock: gated == null
                ? null
                : TomSecretsOsUnlockHost(
                    store: gated,
                    label: biometricLabel,
                    keepSaved: () => settings.biometric,
                  ),
            shell: app.wrap2(
              (BuildContext context, TomProtectedClipboard clipboard) =>
                  autofillUnlock != null
                  ? TomSecretsAutofillAnswer(
                      engine: engine,
                      platform: autofillUnlock,
                      links: _links,
                    )
                  : passkeyUnlock != null
                  ? TomSecretsPasskeyAnswer(
                      engine: engine,
                      platform: passkeyUnlock,
                      answerer: TomSecretsPasskeyAnswerer(links: _links),
                    )
                  : TomSecretsMobileShell(
                      key: _shellKey,
                      engine: engine,
                      clipboard: clipboard,
                      onForget: _forget,
                      profileExpiry: _expiry,
                      autofill: widget.autofill,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
