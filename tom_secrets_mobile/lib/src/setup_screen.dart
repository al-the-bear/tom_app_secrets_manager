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

import 'package:flutter/material.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        tomSecretsUiScope,
        tomSecretsUiText,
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
  );
}

/// Called once the phone is set up; [unlockWith] is the master password of
/// a primary just made here, which the app unlocks with at once.
typedef TomSecretsMobileOnSetUp = void Function({String? unlockWith});

/// The setup screen; [onSetUp] runs once the phone is set up.
class TomSecretsMobileSetupScreen extends StatefulWidget {
  /// The screen writing into [setup].
  const TomSecretsMobileSetupScreen({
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

class _SetupState extends State<TomSecretsMobileSetupScreen> {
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
  String? _error;
  String? _received;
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

  Future<void> _pair() async {
    final device = _device.text.trim();
    if (device.isEmpty) {
      setState(() => _error = 'Name this device (e.g. "iphone").');
      return;
    }
    final TomSecretsPairingCode code;
    try {
      code = TomSecretsPairingCode.parse(_code.text);
    } on FormatException catch (e) {
      setState(() => _error = e.message);
      return;
    }
    TomSecretsRelayId? relay;
    final relayText = _relay.text.trim();
    if (relayText.isNotEmpty) {
      try {
        relay = TomSecretsRelayId.parse(relayText);
      } on FormatException catch (e) {
        setState(() => _error = e.message);
        return;
      }
      if (tomSecretsRelayNeedsToken(relay) && _relayToken.text.trim().isEmpty) {
        setState(
          () => _error =
              'Pairing through GitHub needs this device\'s token for '
              '${relay!.address} first (contents read and write).',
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
          setState(() => _error = tomSecretsUiText(found.problem!));
          return;
        }
        _address.text = found.typed!;
      }
      (String, int)? at;
      if (_address.text.trim().isNotEmpty || relay == null) {
        try {
          at = tomSecretsParsePairingAddress(_address.text);
        } on FormatException catch (e) {
          setState(() => _error = e.message);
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
      );
      setState(
        () => _received =
            'Received from ${receipt.giver}: '
            '${[for (final v in receipt.bundle.vaults) v.name].join(', ')}.',
      );
      widget.onSetUp();
    } on TomSecretsRelayException catch (e) {
      setState(
        () => _error =
            'The relay ${e.relay} failed: ${e.message}. Pair on the same '
            'network or over the VPN, or open a new pairing on the desktop.',
      );
    } on TomSecretsPairingException catch (e) {
      setState(
        () => _error = switch (e.failure) {
          TomSecretsPairingFailure.wrongCode =>
            'Wrong code: the desktop closed its pairing window. Open a new '
                'one there and type its new code.',
          TomSecretsPairingFailure.declined =>
            'The desktop declined: nothing was received.',
          TomSecretsPairingFailure.refused => 'Not set up: ${e.message}.',
          _ => 'The pairing failed: ${e.message}',
        },
      );
    } on Object catch (e) {
      setState(() => _error = 'The pairing failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The desktop's QR code read by the camera: its address (the one
  /// nearest this device), code and relay fill the fields.
  Future<void> _scan(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(context, title: 'Scan the desktop\'s code');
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
      setState(
        () => _error = 'That is not a desktop\'s pairing code: ${e.message}.',
      );
    }
  }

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
          setState(
            () => _error =
                'The file at ${_locator.text.trim()} is not a vault: name '
                'another file, or remove that one from the repository.',
          );
      }
    } on Object catch (e) {
      setState(() => _error = _problemOf(e));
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
      setState(() => _error = tomSecretsUiText(e.text));
    } on Object catch (e) {
      setState(() => _error = _problemOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A new vault made at the free place, then unlocked with its password.
  Future<void> _create() async {
    final password = _password.text;
    if (password.length < tomSecretsMinimumPasswordLength) {
      setState(
        () => _error =
            'The master password needs at least '
            '$tomSecretsMinimumPasswordLength characters.',
      );
      return;
    }
    if (password != _repeat.text) {
      setState(() => _error = 'The two passwords differ.');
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
      setState(() => _error = _problemOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// What the user is told for [e] from a setup by hand.
  static String _problemOf(Object e) => switch (e) {
    TomSecretsFirstRunException(:final message) => message,
    TomSecretsLocatorException(:final message) =>
      'That is not a vault location: $message',
    ArgumentError(:final message) => '$message',
    _ => 'The setup failed: $e',
  };

  /// The location or the token changed: what was checked no longer holds.
  void _placeChanged() {
    if (_offerCreate) setState(() => _offerCreate = false);
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      appBar: AppBar(title: const Text('Set up Tom Secrets Manager')),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(TomSecretsSpacing.l),
          children: [
            const Text(
              'The vaults stay on GitHub; this device fetches them into its '
              'memory when you unlock and keeps no copy. Its keys come from '
              'your desktop app by pairing; the master password never '
              'travels: you type it here once.',
            ),
            SizedBox(height: TomSecretsSpacing.l),
            SegmentedButton<bool>(
              key: const Key('tsm-mobile-setup-mode'),
              segments: const [
                ButtonSegment(value: false, label: Text('Pair with a desktop')),
                ButtonSegment(value: true, label: Text('By hand')),
              ],
              selected: {_byHand},
              onSelectionChanged: (s) => setState(() => _byHand = s.single),
            ),
            SizedBox(height: TomSecretsSpacing.l),
            TextField(
              key: const Key('tsm-mobile-setup-device'),
              controller: _device,
              decoration: const InputDecoration(
                labelText: 'This device\'s name',
                hintText: 'iphone',
              ),
            ),
            if (!_byHand) ...[
              SizedBox(height: TomSecretsSpacing.s),
              const Text(
                'On the desktop: Pairing › "Pair a device". Scan the QR code '
                'it shows, or type its code: on the same network the code '
                'alone finds it; over the VPN type the address too.',
              ),
              if (widget.scanner case final scanner?) ...[
                SizedBox(height: TomSecretsSpacing.s),
                OutlinedButton.icon(
                  key: const Key('tsm-mobile-setup-scan'),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                  label: const Text('Scan the desktop\'s code'),
                  onPressed: _busy ? null : () => _scan(scanner),
                ),
                if (_scanned)
                  Text(
                    !_relay.text.startsWith('github:')
                        ? 'Read from the desktop\'s code: tap Pair.'
                        : 'Read from the desktop\'s code: it also pairs '
                              'through ${_relay.text}. Paste this device\'s '
                              'token for that repository, then tap Pair.',
                    key: const Key('tsm-mobile-setup-scanned'),
                  ),
              ],
              const SizedBox(height: _fieldGap),
              TextField(
                key: const Key('tsm-mobile-setup-address'),
                controller: _address,
                keyboardType: TextInputType.url,
                decoration: InputDecoration(
                  labelText: widget.discovery == null
                      ? 'Address'
                      : 'Address (not needed on the same network)',
                  hintText: '10.8.0.2:47900',
                ),
              ),
              const SizedBox(height: _fieldGap),
              TextField(
                key: const Key('tsm-mobile-setup-code'),
                controller: _code,
                decoration: const InputDecoration(labelText: 'Code'),
              ),
              const SizedBox(height: _fieldGap),
              TextField(
                key: const Key('tsm-mobile-setup-relay'),
                controller: _relay,
                autocorrect: false,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Relay (optional)',
                  hintText: 'tsm:https://relay.example',
                  helperText:
                      'When the desktop names one and this device is neither '
                      'on its network nor on the VPN: tsm:https://…, '
                      'github:owner/repo or wormhole:ws://….',
                  helperMaxLines: 3,
                ),
              ),
              if (_relay.text.trim().startsWith('github:')) ...[
                const SizedBox(height: _fieldGap),
                // tom_secrets_ui's field, constructed in its mount (`ui`).
                tomSecretsUiScope.runInScope(
                  () => TomSecretsPasswordInput(
                    fieldKey: const Key('tsm-mobile-setup-relay-token'),
                    controller: _relayToken,
                    decoration: const InputDecoration(
                      labelText:
                          'This device\'s GitHub token for that repository',
                      helperText:
                          'A fine-grained token (contents read and write); it '
                          'also opens the vaults there.',
                      helperMaxLines: 3,
                    ),
                  ),
                ),
              ],
              SizedBox(height: TomSecretsSpacing.l),
              FilledButton(
                key: const Key('tsm-mobile-setup-pair'),
                onPressed: _busy ? null : _pair,
                child: const Text('Pair'),
              ),
            ] else ...[
              SizedBox(height: TomSecretsSpacing.s),
              const Text(
                'A primary vault without a key file or outer encryption: its '
                'location and a fine-grained GitHub token for its repository '
                '(contents read and write). When no vault is there yet, a new '
                'one can be made here.',
              ),
              const SizedBox(height: _fieldGap),
              TextField(
                key: const Key('tsm-mobile-setup-locator'),
                controller: _locator,
                autocorrect: false,
                onChanged: (_) => _placeChanged(),
                decoration: const InputDecoration(
                  labelText: 'Primary vault',
                  hintText: 'github:owner/repository/primary.kdbx',
                ),
              ),
              const SizedBox(height: _fieldGap),
              // tom_secrets_ui's field, constructed in its mount (`ui`).
              tomSecretsUiScope.runInScope(
                () => TomSecretsPasswordInput(
                  fieldKey: const Key('tsm-mobile-setup-token'),
                  controller: _token,
                  onChanged: (_) => _placeChanged(),
                  decoration: const InputDecoration(labelText: 'GitHub token'),
                ),
              ),
              SizedBox(height: TomSecretsSpacing.l),
              if (!_offerCreate)
                FilledButton(
                  key: const Key('tsm-mobile-setup-save'),
                  onPressed: _busy ? null : _setUpByHand,
                  child: const Text('Set up'),
                )
              else ...[
                Text(
                  'There is no vault at ${_locator.text.trim()} yet. Create '
                  'a new vault here: choose its master password. It opens '
                  'the vault on every device; nobody can recover it.',
                  key: const Key('tsm-mobile-setup-free'),
                ),
                const SizedBox(height: _fieldGap),
                // tom_secrets_ui's field, constructed in its mount (`ui`).
                tomSecretsUiScope.runInScope(
                  () => TomSecretsPasswordInput(
                    fieldKey: const Key('tsm-mobile-setup-password'),
                    controller: _password,
                    decoration: const InputDecoration(
                      labelText: 'Master password',
                      helperText:
                          'At least $tomSecretsMinimumPasswordLength characters.',
                    ),
                  ),
                ),
                const SizedBox(height: _fieldGap),
                // tom_secrets_ui's field, constructed in its mount (`ui`).
                tomSecretsUiScope.runInScope(
                  () => TomSecretsPasswordInput(
                    fieldKey: const Key('tsm-mobile-setup-repeat'),
                    controller: _repeat,
                    decoration: const InputDecoration(
                      labelText: 'The master password again',
                    ),
                  ),
                ),
                SizedBox(height: TomSecretsSpacing.l),
                FilledButton(
                  key: const Key('tsm-mobile-setup-create'),
                  onPressed: _busy ? null : _create,
                  child: const Text('Create a new vault here'),
                ),
              ],
            ],
            if (_busy)
              Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.l),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_received != null) Text(_received!),
            if (error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.m),
                // An error can be copied (tsm_ux15).
                child: TomSecretsErrorText(
                  error,
                  textKey: const Key('tsm-mobile-setup-error'),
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
                    const Text(
                      'Just looking? One tap gives you a demo vault of your '
                      'own on GitHub: demo entries to browse, edit and add '
                      'to. Anything stored there is public.',
                    ),
                    SizedBox(height: TomSecretsSpacing.s),
                    FilledButton.tonalIcon(
                      key: const Key('tsm-mobile-setup-demo'),
                      onPressed: _busy ? null : _tryDemo,
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: const Text('Try the demo vault'),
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
}
