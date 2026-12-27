// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The first screen of a phone that is not set up: pairing with a desktop
/// app — its Pairing screen's QR code scanned (DP-56), or its code typed
/// with the address (over the VPN) or without it (on the same network the
/// open window is found by its announcement), or through a GitHub
/// repository the desktop's pairing also waits on (part-relay, with the
/// phone's own token for it; the address first when there is one) — or the
/// primary set up by hand: the place checked first, an existing vault
/// opened, a free place offered a new vault made here, and every place that
/// cannot be used said why.
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomScope, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        tomSecretsId,
        tomSecretsRef,
        tomSecretsUiScope,
        TomSecretsLanguagePicker,
        TomSecretsLanguage,
        tomSecretsUiText,
        tomSecretsRelayFailureText,
        tomSecretsGraded,
        tomSecretsLiteral,
        tomSecretsText,
        TomSecretsActions,
        TomSecretsTextRef,
        TomSecretsSpacing,
        TomSecretsCodeScanner,
        TomSecretsDemoVaultException,
        TomSecretsErrorText,
        TomSecretsPairingDiscovery,
        TomSecretsPairingInvitation,
        TomSecretsPasswordInput,
        tomSecretsCreateDemoVault,
        tomSecretsDemoVaultPassword,
        tomSecretsDemoVaultToken,
        tomSecretsFindPairingWindow,
        tomSecretsMinimumPasswordLength;

import 'mobile_setup.dart';

/// What a pairing gave the phone: the giver's name, the bundle, and the
/// tokens the phone brought itself (a pairing through a relay).
typedef TomSecretsMobileReceived = ({
  String giver,
  TomSecretsPairingBundle bundle,
  Map<String, String> ownTokens,
  // [C] This phone's slot secret (base64), or null.
  String? slotSecret,
  // [D] This phone's own record of the giver's server realm (its store
  // keys), or null when the realm is no server realm.
  TomSecretsServerRealm? serverRealm,
});

/// Receives a pairing: the address and code of the giving desktop, or the
/// relay its pairing waits on with this phone's token for it, this
/// device's name; answers what it gave. A test hands in its own.
typedef TomSecretsMobileReceive =
    Future<TomSecretsMobileReceived> Function({
      String? address,
      int? port,
      TomSecretsRelayId? relay,
      String? relayToken,
      required TomSecretsPairingCode code,
      required String device,
    });

/// The real pairing: `tomSecretsReceivePairingForSetup` (which refuses a
/// bundle without the primary or its token): at [address]:[port] when
/// given, else (or when nothing answers there) through [relay]: a relay
/// server, or a GitHub repository reached with [relayToken] ([relayFor]
/// builds it; a test hands in its own). The phone keeps no trust material:
/// it approves nothing and is not an approval link's peer; only its slot
/// secret is kept, in the keychain.
Future<TomSecretsMobileReceived> tomSecretsMobileReceive({
  String? address,
  int? port,
  TomSecretsRelayId? relay,
  String? relayToken,
  required TomSecretsPairingCode code,
  required String device,
  TomSecretsRelay Function(TomSecretsRelayId id, String? token, String device)?
  relayFor,
}) async {
  if (address != null && port != null) {
    try {
      final receipt = await tomSecretsReceivePairingForSetup(
        address: address,
        port: port,
        code: code,
        device: device,
      );
      return (
        giver: receipt.giver,
        bundle: receipt.bundle,
        ownTokens: const <String, String>{},
        slotSecret: receipt.trust.slotSecretBase64,
        serverRealm: receipt.serverRealmRecord,
      );
    } on TomSecretsPairingException catch (e) {
      // Not reachable there: the relay next (part-relay: the network first).
      if (relay == null || e.failure != TomSecretsPairingFailure.closed) {
        rethrow;
      }
    }
  }
  if (relay == null ||
      (tomSecretsRelayNeedsToken(relay) && (relayToken ?? '').isEmpty)) {
    throw ArgumentError(
      'an address and port, or a relay (GitHub with its token)',
    );
  }
  final needsToken = tomSecretsRelayNeedsToken(relay);
  final build =
      relayFor ??
      (id, token, device) =>
          tomSecretsRelayFor(id, token: token, device: device);
  final receipt = await tomSecretsReceivePairingForSetup(
    relay: build(relay, needsToken ? relayToken : null, device),
    ownTokens: needsToken ? {relay.address: relayToken!} : const {},
    code: code,
    device: device,
  );
  return (
    giver: receipt.giver,
    bundle: receipt.bundle,
    ownTokens: receipt.ownTokens,
    slotSecret: receipt.trust.slotSecretBase64,
    serverRealm: receipt.serverRealmRecord,
  );
}

/// Called once the phone is set up; [unlockWith] is the master password of
/// a primary just made here, which the app unlocks with at once.
typedef TomSecretsMobileOnSetUp = void Function({String? unlockWith});

/// The setup screen; [onSetUp] runs once the phone is set up. Its texts are
/// the phone package's (`setup.*`), read under the scope it is constructed
/// in; the fields of tom_secrets_ui it shows are constructed in that
/// package's mount.
class TomSecretsMobileSetupScreen extends TomStatefulWidget {
  /// The screen writing into [setup].
  TomSecretsMobileSetupScreen({
    super.key,
    required this.setup,
    required this.onSetUp,
    this.receive = tomSecretsMobileReceive,
    this.scanner,
    this.discovery,
    this.ownAddresses = tomSecretsPairingAddresses,
    this.demoToken = tomSecretsDemoVaultToken,
  });

  /// Where the setup is kept.
  final TomSecretsMobileSetup setup;

  /// Called once the phone is set up.
  final TomSecretsMobileOnSetUp onSetUp;

  /// How a pairing is received.
  final TomSecretsMobileReceive receive;

  /// The camera reading the desktop's QR code, or null (typed only).
  final TomSecretsCodeScanner? scanner;

  /// mDNS finding the desktop's open window by the code's number, or null.
  final TomSecretsPairingDiscovery? discovery;

  /// This device's addresses (the one nearest the desktop's is taken).
  final Future<List<InternetAddress>> Function() ownAddresses;

  /// The public demo vault's GitHub token, read from the vault itself.
  final Future<String> Function() demoToken;

  @override
  State<TomSecretsMobileSetupScreen> createState() => _SetupState();
}

/// The gap above a text field that follows another: its floating label
/// stays clear of the outline above.
const double _fieldGap = 12;

/// A problem shown on the screen: a text of the phone package, or of
/// tom_secrets_ui ([ui], rendered under its mount).
typedef _Problem = ({TomSecretsTextRef text, bool ui});

/// [text], a text of the phone package (or a literal), as a problem.
_Problem _phone(TomSecretsTextRef text) => (text: text, ui: false);

class _SetupState extends TomState<TomSecretsMobileSetupScreen> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  final _address = TextEditingController();
  final _code = TextEditingController();
  final _relay = TextEditingController();
  final _relayToken = TextEditingController();
  final _device = TextEditingController();
  final _locator = TextEditingController();
  final _token = TextEditingController();
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  bool _byHand = false;
  // The place named by hand is free: a new vault is offered there.
  bool _offerCreate = false;
  bool _busy = false;
  _Problem? _error;
  TomSecretsTextRef? _received;
  bool _scanned = false;

  @override
  void dispose() {
    for (final c in [
      _address,
      _code,
      _relay,
      _relayToken,
      _device,
      _locator,
      _token,
      _password,
      _repeat,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fail(TomSecretsTextRef text) => setState(() => _error = _phone(text));

  Future<void> _pair() async {
    final device = _device.text.trim();
    if (device.isEmpty) {
      _fail(tomSecretsRef('setup.problems.noDeviceMessage'));
      return;
    }
    final TomSecretsPairingCode code;
    try {
      code = TomSecretsPairingCode.parse(_code.text);
    } on FormatException catch (e) {
      // The parser's reason (data).
      _fail(tomSecretsLiteral(e.message));
      return;
    }
    TomSecretsRelayId? relay;
    final relayText = _relay.text.trim();
    if (relayText.isNotEmpty) {
      try {
        relay = TomSecretsRelayId.parse(relayText);
      } on FormatException catch (e) {
        _fail(tomSecretsLiteral(e.message));
        return;
      }
      if (tomSecretsRelayNeedsToken(relay) && _relayToken.text.trim().isEmpty) {
        _fail(
          tomSecretsRef(
            'setup.problems.relayTokenNeededMessage',
            params: {'repository': relay.address},
          ),
        );
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      // No address typed: on the same network the open window is found by
      // the code's number (the desktop announces it); with a relay, the
      // relay is used instead.
      final discovery = widget.discovery;
      if (_address.text.trim().isEmpty && discovery != null && relay == null) {
        final found = await tomSecretsFindPairingWindow(
          discovery,
          code.number,
          await widget.ownAddresses(),
        );
        if (found.problem != null) {
          // A text of tom_secrets_ui.
          setState(() => _error = (text: found.problem!, ui: true));
          return;
        }
        _address.text = found.typed!;
      }
      (String, int)? at;
      if (_address.text.trim().isNotEmpty || relay == null) {
        try {
          at = tomSecretsParsePairingAddress(_address.text);
        } on FormatException catch (e) {
          _fail(tomSecretsLiteral(e.message));
          return;
        }
      }
      final receipt = await widget.receive(
        address: at?.$1,
        port: at?.$2,
        relay: relay,
        relayToken: relay == null || !tomSecretsRelayNeedsToken(relay)
            ? null
            : _relayToken.text.trim(),
        code: code,
        device: device,
      );
      await widget.setup.applyPairing(
        receipt.bundle,
        device: device,
        ownTokens: receipt.ownTokens,
        slotSecret: receipt.slotSecret,
        serverRealm: receipt.serverRealm,
      );
      setState(
        () => _received = tomSecretsRef(
          'setup.pair.receivedMessage',
          params: {
            'giver': receipt.giver,
            'vaults': [for (final v in receipt.bundle.vaults) v.name],
          },
        ),
      );
      widget.onSetUp();
    } on TomSecretsRelayException catch (e) {
      _fail(
        tomSecretsRef(
          'setup.problems.relayFailedMessage',
          // Why, worded by tom_secrets_ui's texts (tsm_i18n14).
          params: {
            'relay': e.relay,
            'message': tomSecretsUiText(tomSecretsRelayFailureText(e)),
          },
        ),
      );
    } on TomSecretsPairingException catch (e) {
      _fail(switch (e.failure) {
        TomSecretsPairingFailure.wrongCode => tomSecretsRef(
          'setup.problems.wrongCodeMessage',
        ),
        TomSecretsPairingFailure.declined => tomSecretsRef(
          'setup.problems.declinedMessage',
        ),
        TomSecretsPairingFailure.refused => tomSecretsRef(
          'setup.problems.refusedMessage',
          params: {'message': e.message},
        ),
        _ => tomSecretsRef(
          'setup.problems.pairingFailedMessage',
          params: {'error': e.message},
        ),
      });
    } on Object catch (e) {
      _fail(
        tomSecretsRef(
          'setup.problems.pairingFailedMessage',
          params: {'error': '$e'},
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The desktop's QR code read by the camera: its address (the one
  /// nearest this device), code and relay fill the fields.
  Future<void> _scan(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(
      context,
      title: _texts.text('setup.pair.scanButton.label'),
    );
    if (text == null || !mounted) return;
    try {
      final invitation = TomSecretsPairingInvitation.parse(text);
      // A pairing on a relay alone (part-relay) has no address: the phone
      // pairs through the relay with its own token.
      final address = invitation.addresses.isEmpty
          ? null
          : invitation.addressFor(await widget.ownAddresses());
      if (!mounted) return;
      setState(() {
        _address.text = address == null
            ? ''
            : address.contains(':')
            ? '[$address]:${invitation.port}'
            : '$address:${invitation.port}';
        _code.text = invitation.code.text;
        _relay.text = invitation.relay?.text ?? '';
        _error = null;
        _scanned = true;
      });
    } on FormatException catch (e) {
      _fail(
        tomSecretsRef(
          'setup.problems.notAPairingCodeMessage',
          params: {'message': e.message},
        ),
      );
    }
  }

  // The device record's name when none is typed: data, not a text.
  String get _deviceName =>
      _device.text.trim().isEmpty ? 'phone' : _device.text.trim();

  /// The place named by hand checked: a vault there is set up (the unlock
  /// opens it), a free place offers a new vault, anything else says why.
  Future<void> _setUpByHand() async {
    setState(() {
      _busy = true;
      _error = null;
      _offerCreate = false;
    });
    try {
      final state = await widget.setup.inspect(
        locator: _locator.text,
        token: _token.text,
      );
      switch (state) {
        case TomSecretsGitHubLocationState.vault:
          await widget.setup.setUpByHand(
            locator: _locator.text,
            token: _token.text,
            device: _deviceName,
          );
          widget.onSetUp();
        case TomSecretsGitHubLocationState.free:
          setState(() => _offerCreate = true);
        case TomSecretsGitHubLocationState.notAVault:
          _fail(
            tomSecretsRef(
              'setup.problems.notAVaultMessage',
              params: {'locator': _locator.text.trim()},
            ),
          );
      }
    } on Object catch (e) {
      _fail(_problemOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Try the demo vault" (store publishing, D8): the demo repository's
  /// token read from its public vault, a demo vault of the user's own
  /// written there, the phone set up with it as by hand, then unlocked with
  /// the public password.
  Future<void> _tryDemo() async {
    setState(() {
      _busy = true;
      _error = null;
      _offerCreate = false;
    });
    try {
      final token = await widget.demoToken();
      final own = await tomSecretsCreateDemoVault(
        token: token,
        device: _deviceName,
        httpClient: widget.setup.httpClient,
        baseUrl: widget.setup.githubBaseUrl,
      );
      await widget.setup.setUpByHand(
        locator: own,
        token: token,
        device: _deviceName,
      );
      widget.onSetUp(unlockWith: tomSecretsDemoVaultPassword);
    } on TomSecretsDemoVaultException catch (e) {
      // A text of tom_secrets_ui.
      setState(() => _error = (text: e.text, ui: true));
    } on Object catch (e) {
      _fail(_problemOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A new vault made at the free place, then unlocked with its password.
  Future<void> _create() async {
    final password = _password.text;
    if (password.length < tomSecretsMinimumPasswordLength) {
      _fail(
        tomSecretsRef(
          'setup.problems.passwordTooShortMessage',
          params: {'minimum': tomSecretsMinimumPasswordLength},
        ),
      );
      return;
    }
    if (password != _repeat.text) {
      _fail(tomSecretsRef('setup.problems.passwordsDifferMessage'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.setup.createPrimary(
        locator: _locator.text,
        token: _token.text,
        device: _deviceName,
        masterPassword: password,
      );
      _password.clear();
      _repeat.clear();
      widget.onSetUp(unlockWith: password);
    } on Object catch (e) {
      _fail(_problemOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// What the user is told for [e] from a setup by hand.
  static TomSecretsTextRef _problemOf(Object e) => switch (e) {
    // The service's wording (data, as tom_secrets_ui shows it).
    TomSecretsFirstRunException(:final message) => tomSecretsLiteral(message),
    TomSecretsLocatorException(:final message) => tomSecretsRef(
      'setup.problems.notALocationMessage',
      params: {'message': message},
    ),
    TomSecretsMobileSetupException(:final text) => text,
    ArgumentError(:final message) => tomSecretsLiteral('$message'),
    _ => tomSecretsRef(
      'setup.problems.setupFailedMessage',
      params: {'error': '$e'},
    ),
  };

  /// The location or the token changed: what was checked no longer holds.
  void _placeChanged() {
    if (_offerCreate) setState(() => _offerCreate = false);
  }

  /// The text [key] of the element [id], read under the current scope (call
  /// it in `buildContent`).
  String _text(String id, String key, [Map<String, Object?>? params]) =>
      TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);

  @override
  Widget buildContent(BuildContext context) {
    final error = switch (_error) {
      null => null,
      (:final text, ui: true) => tomSecretsUiText(text),
      (:final text, ui: false) => tomSecretsText(text),
    };
    final received = _received;
    return Scaffold(
      appBar: AppBar(title: TomText(tomId: 'setup.page.titleText')),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(TomSecretsSpacing.l),
          children: [
            // The language first (tsm_i18n12): the system's preselected;
            // none where no language is installed (the screen shown alone).
            // tom_secrets_ui's picker, constructed in its mount.
            if (TomSecretsLanguage.current != null) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: tomSecretsUiScope.runInScope(
                  () => TomSecretsLanguagePicker(withNote: false),
                ),
              ),
              SizedBox(height: TomSecretsSpacing.m),
            ],
            TomText(tomId: 'setup.page.introText'),
            SizedBox(height: TomSecretsSpacing.l),
            TomSegmentedButton<bool>(
              tomId: 'setup.page.modeSelect',
              key: const Key('tsm-mobile-setup-mode'),
              segments: [
                ButtonSegment(
                  value: false,
                  label: TomText(tomId: 'setup.page.pairOption'),
                ),
                ButtonSegment(
                  value: true,
                  label: TomText(tomId: 'setup.page.byHandOption'),
                ),
              ],
              selected: {_byHand},
              onSelectionChanged: (s) => setState(() => _byHand = s.single),
            ),
            SizedBox(height: TomSecretsSpacing.l),
            TomTextField(
              tomId: 'setup.page.deviceField',
              key: const Key('tsm-mobile-setup-device'),
              controller: _device,
            ),
            if (!_byHand) ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomText(tomId: 'setup.pair.howToText'),
              if (widget.scanner case final scanner?) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomOutlinedButton(
                  tomId: 'setup.pair.scanButton',
                  key: const Key('tsm-mobile-setup-scan'),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'setup.pair.scanButton',
                          () => _scan(scanner),
                        ),
                ),
                if (_scanned)
                  TomText(
                    tomId: 'setup.pair.scannedText',
                    key: const Key('tsm-mobile-setup-scanned'),
                    params: {
                      'github': _relay.text.startsWith('github:'),
                      'relay': _relay.text,
                    },
                  ),
              ],
              const SizedBox(height: _fieldGap),
              TomTextField(
                tomId: 'setup.pair.addressField',
                key: const Key('tsm-mobile-setup-address'),
                params: {'canFind': widget.discovery != null},
                controller: _address,
                keyboardType: TextInputType.url,
              ),
              const SizedBox(height: _fieldGap),
              TomTextField(
                tomId: 'setup.pair.codeField',
                key: const Key('tsm-mobile-setup-code'),
                controller: _code,
              ),
              const SizedBox(height: _fieldGap),
              TomTextField(
                tomId: 'setup.pair.relayField',
                key: const Key('tsm-mobile-setup-relay'),
                controller: _relay,
                autocorrect: false,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(helperMaxLines: 3),
              ),
              if (_relay.text.trim().startsWith('github:')) ...[
                const SizedBox(height: _fieldGap),
                _secretField(
                  context,
                  tomSecretsId('setup.pair.relayTokenField'),
                  label: _text(
                    tomSecretsId('setup.pair.relayTokenField'),
                    'label',
                  ),
                  helper: _text(
                    tomSecretsId('setup.pair.relayTokenField'),
                    'helper',
                  ),
                  helperMaxLines: 3,
                  fieldKey: const Key('tsm-mobile-setup-relay-token'),
                  controller: _relayToken,
                ),
              ],
              SizedBox(height: TomSecretsSpacing.l),
              TomFilledButton(
                tomId: 'setup.pair.pairButton',
                key: const Key('tsm-mobile-setup-pair'),
                onPressed: _busy
                    ? null
                    : _actions.trigger('setup.pair.pairButton', _pair),
              ),
            ] else ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomText(tomId: 'setup.byHand.howToText'),
              const SizedBox(height: _fieldGap),
              TomTextField(
                tomId: 'setup.byHand.locatorField',
                key: const Key('tsm-mobile-setup-locator'),
                controller: _locator,
                autocorrect: false,
                onChanged: (_) => _placeChanged(),
              ),
              const SizedBox(height: _fieldGap),
              _secretField(
                context,
                tomSecretsId('setup.byHand.tokenField'),
                label: _text(tomSecretsId('setup.byHand.tokenField'), 'label'),
                fieldKey: const Key('tsm-mobile-setup-token'),
                controller: _token,
                onChanged: (_) => _placeChanged(),
              ),
              SizedBox(height: TomSecretsSpacing.l),
              if (!_offerCreate)
                TomFilledButton(
                  tomId: 'setup.byHand.setUpButton',
                  key: const Key('tsm-mobile-setup-save'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          'setup.byHand.setUpButton',
                          _setUpByHand,
                        ),
                )
              else ...[
                TomText(
                  tomId: 'setup.byHand.freeText',
                  key: const Key('tsm-mobile-setup-free'),
                  params: {'locator': _locator.text.trim()},
                ),
                const SizedBox(height: _fieldGap),
                _secretField(
                  context,
                  tomSecretsId('setup.byHand.passwordField'),
                  label: _text(
                    tomSecretsId('setup.byHand.passwordField'),
                    'label',
                  ),
                  helper: _text(
                    tomSecretsId('setup.byHand.passwordField'),
                    'helper',
                    {'minimum': tomSecretsMinimumPasswordLength},
                  ),
                  fieldKey: const Key('tsm-mobile-setup-password'),
                  controller: _password,
                ),
                const SizedBox(height: _fieldGap),
                _secretField(
                  context,
                  tomSecretsId('setup.byHand.repeatField'),
                  label: _text(
                    tomSecretsId('setup.byHand.repeatField'),
                    'label',
                  ),
                  fieldKey: const Key('tsm-mobile-setup-repeat'),
                  controller: _repeat,
                ),
                SizedBox(height: TomSecretsSpacing.l),
                TomFilledButton(
                  tomId: 'setup.byHand.createButton',
                  key: const Key('tsm-mobile-setup-create'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger('setup.byHand.createButton', _create),
                ),
              ],
            ],
            if (_busy)
              Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.l),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (received != null) Text(tomSecretsText(received)),
            if (error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.m),
                // An error can be copied (tsm_ux15); tom_secrets_ui's
                // widget, its copy button read in that package's mount.
                child: tomSecretsUiScope.runInScope(
                  () => _InUiScope(
                    child: TomSecretsErrorText(
                      error,
                      textKey: const Key('tsm-mobile-setup-error'),
                    ),
                  ),
                ),
              ),
            SizedBox(height: TomSecretsSpacing.xl),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.m),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TomText(tomId: 'setup.demo.introText'),
                    SizedBox(height: TomSecretsSpacing.s),
                    TomFilledButton(
                      tomId: 'setup.demo.tryButton',
                      key: const Key('tsm-mobile-setup-demo'),
                      tonal: true,
                      onPressed: _busy
                          ? null
                          : _actions.trigger('setup.demo.tryButton', _tryDemo),
                      icon: const Icon(Icons.play_arrow_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// tom_secrets_ui's masked field, constructed in its mount (`ui`, its
  /// reveal button's texts), labelled with the phone's texts ([label],
  /// [helper], read by the caller under the phone's scope) and graded as
  /// the phone's element [id] (call it in `buildContent`).
  Widget _secretField(
    BuildContext context,
    String id, {
    required String label,
    String? helper,
    int? helperMaxLines,
    required Key fieldKey,
    required TextEditingController controller,
    ValueChanged<String>? onChanged,
  }) => tomSecretsGraded(
    id,
    context,
    () => tomSecretsUiScope.runInScope(
      () => TomSecretsPasswordInput(
        fieldKey: fieldKey,
        controller: controller,
        onChanged: onChanged,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          helperMaxLines: helperMaxLines,
        ),
      ),
    ),
  );
}

/// [child], a widget of tom_secrets_ui, under the scope this is constructed
/// in: the widget reads its texts and grades there (`tomSecretsScopeOf`).
class _InUiScope extends TomStatefulWidget {
  _InUiScope({required this.child});

  final Widget child;

  @override
  State<_InUiScope> createState() => _InUiScopeState();
}

class _InUiScopeState extends TomState<_InUiScope> {
  @override
  Widget buildContent(BuildContext context) => widget.child;
}
