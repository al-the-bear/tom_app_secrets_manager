// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// What the app shows before the vaults: attaching to the service, starting
/// it, claiming it, and the Unlock screen (part-app, "How it works with the
/// service" and Screens › Unlock).
library;

import '../widgets/password_input.dart';

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart'
    show
        TomSecretsAdminException,
        tomSecretsKeyChangedAdvice,
        tomSecretsUntrustedAdvice;

import '../ports/desktop_ports.dart';
import '../state/os_unlock.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import 'pin_fields.dart' show tomSecretsPinMinLength;
import 'realms_view.dart' show TomSecretsRealmStrip;
import '../widgets/service_back.dart';
import '../widgets/set_up_again.dart';
import '../widgets/style.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../package_scope.dart';

/// A centred card with a title, text and actions.
class TomSecretsGateCard extends TomStatelessWidget {
  /// A card titled by the `Text` element [titleId] (its `label`, rendered
  /// with [titleParams]), constructed in the caller's scope.
  TomSecretsGateCard({
    super.key,
    required this.titleId,
    this.titleParams,
    this.icon = Icons.lock_outline,
    required this.children,
  });

  /// The id of the title's `Text` element.
  final String titleId;

  /// The parameters of the title.
  final Map<String, Object?>? titleParams;

  /// The icon above it.
  final IconData icon;

  /// The content.
  final List<Widget> children;

  @override
  Widget buildContent(BuildContext context) => Scaffold(
    body: Center(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(TomSecretsSpacing.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(TomSecretsSpacing.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: TomSecretsAvatar(
                      icon: icon,
                      colour: tomSecretsSeed,
                      size: 56,
                    ),
                  ),
                  SizedBox(height: TomSecretsSpacing.m),
                  TomText(
                    tomId: titleId,
                    params: titleParams,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  SizedBox(height: TomSecretsSpacing.l),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// [text] ending as a sentence, its first letter a capital.
String _sentence(String text) {
  if (text.isEmpty) return text;
  final t = '${text[0].toUpperCase()}${text.substring(1)}';
  return RegExp(r'[.!?]$').hasMatch(t) ? t : '$t.';
}

/// Attaching, no service, starting, a start that failed, a dropped
/// connection, an endpoint that is not this user's service.
class TomSecretsConnectionScreen extends TomStatelessWidget {
  /// The screen.
  TomSecretsConnectionScreen({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final c = context.watch<TomSecretsServiceConnection>();
    final unpinned =
        c.phase == TomSecretsConnectionPhase.untrusted &&
        c.untrustedReason == 'unpinned' &&
        c.untrustedWords != null &&
        c.canTrustService;
    final (titleId, textId, textParams, busy) = switch (c.phase) {
      TomSecretsConnectionPhase.connecting => (
        tomSecretsId('gate.connection.connectingTitleText'),
        tomSecretsId('gate.connection.connectingText'),
        null,
        true,
      ),
      TomSecretsConnectionPhase.starting => (
        tomSecretsId('gate.connection.startingTitleText'),
        tomSecretsId('gate.connection.startingText'),
        null,
        true,
      ),
      TomSecretsConnectionPhase.noService => (
        tomSecretsId('gate.connection.noServiceTitleText'),
        tomSecretsId('gate.connection.noServiceText'),
        null,
        false,
      ),
      TomSecretsConnectionPhase.dropped => (
        tomSecretsId('gate.connection.droppedTitleText'),
        tomSecretsId('gate.connection.droppedText'),
        null,
        false,
      ),
      TomSecretsConnectionPhase.cannotStart => (
        tomSecretsId('gate.connection.cannotStartTitleText'),
        tomSecretsId('gate.connection.cannotStartText'),
        <String, Object?>{'message': c.message ?? ''},
        false,
      ),
      TomSecretsConnectionPhase.startFailed => (
        tomSecretsId('gate.connection.startFailedTitleText'),
        tomSecretsId('gate.connection.startFailedText'),
        <String, Object?>{'message': c.message ?? ''},
        false,
      ),
      // A service this app has not met: its words, to compare.
      TomSecretsConnectionPhase.untrusted when unpinned => (
        tomSecretsId('gate.connection.unpinnedTitleText'),
        tomSecretsId('gate.connection.unpinnedText'),
        null,
        false,
      ),
      // What is wrong, then what to do; never a password field.
      TomSecretsConnectionPhase.untrusted => (
        tomSecretsId('gate.connection.untrustedTitleText'),
        tomSecretsId('gate.connection.untrustedText'),
        <String, Object?>{
          'message': _sentence(c.message ?? ''),
          'advice': tomSecretsUntrustedAdvice(c.untrustedReason),
        },
        false,
      ),
      TomSecretsConnectionPhase.keyChanged => (
        tomSecretsId('gate.connection.keyChangedTitleText'),
        tomSecretsId('gate.connection.keyChangedText'),
        <String, Object?>{
          'pinned': c.changedKey.pinned,
          'presented': c.changedKey.presented,
          'advice': tomSecretsKeyChangedAdvice,
        },
        false,
      ),
      _ => (
        tomSecretsId('gate.connection.otherTitleText'),
        tomSecretsId('gate.connection.otherText'),
        null,
        false,
      ),
    };
    final refused =
        c.phase == TomSecretsConnectionPhase.untrusted ||
        c.phase == TomSecretsConnectionPhase.keyChanged;
    final startable =
        c.phase != TomSecretsConnectionPhase.cannotStart && !refused;
    return TomSecretsGateCard(
      titleId: titleId,
      icon: unpinned
          ? Icons.fingerprint
          : refused
          ? Icons.gpp_bad_outlined
          : Icons.dns_outlined,
      children: [
        TomText(
          tomId: textId,
          params: textParams,
          key: const Key('tsm-service-gate-text'),
          textAlign: TextAlign.center,
        ),
        if (unpinned) ...[
          SizedBox(height: TomSecretsSpacing.m),
          SelectableText(
            c.untrustedWords!,
            key: const Key('tsm-service-words'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          SizedBox(height: TomSecretsSpacing.m),
          TomText(
            tomId: 'gate.connection.compareWordsText',
            textAlign: TextAlign.center,
          ),
        ],
        SizedBox(height: TomSecretsSpacing.l),
        if (busy)
          const Center(child: CircularProgressIndicator())
        else ...[
          if (unpinned)
            TomFilledButton(
              tomId: 'gate.connection.trustButton',
              key: const Key('tsm-trust-service'),
              onPressed: actions.trigger(
                'gate.connection.trustButton',
                c.trustService,
              ),
            ),
          if (c.phase == TomSecretsConnectionPhase.keyChanged &&
              c.canTrustService)
            TomOutlinedButton(
              tomId: 'gate.connection.forgetPinButton',
              key: const Key('tsm-forget-pin'),
              onPressed: actions.trigger(
                'gate.connection.forgetPinButton',
                c.forgetServicePin,
              ),
            ),
          if (startable)
            TomFilledButton(
              tomId: 'gate.connection.startButton',
              key: const Key('tsm-start-service'),
              onPressed: actions.trigger(
                'gate.connection.startButton',
                c.startService,
              ),
            ),
          SizedBox(height: TomSecretsSpacing.s),
          TomOutlinedButton(
            tomId: 'gate.connection.retryButton',
            key: const Key('tsm-retry'),
            onPressed: actions.trigger(
              'gate.connection.retryButton',
              c.connect,
            ),
          ),
        ],
        TomSecretsServiceBackActions(),
      ],
    );
  }
}

/// Taking over a service this app holds no key for (DP-16).
class TomSecretsClaimScreen extends TomStatefulWidget {
  /// The screen; [keyFiles] picks a key file.
  TomSecretsClaimScreen({super.key, this.keyFiles});

  /// The host's key-file picker.
  final TomKeyFilePicker? keyFiles;

  @override
  State<TomSecretsClaimScreen> createState() => _ClaimScreenState();
}

class _ClaimScreenState extends TomState<TomSecretsClaimScreen> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TomKeyStepController _key = TomKeyStepController();
  TomSecretsAdminException? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _key.addListener(_rebuild);
  }

  void _rebuild() => setState(() {});

  /// Takes the service over and, when it is locked, unlocks it with the
  /// same master password: one entry for both (the claim proved it). The
  /// password lives in this call only; the field is cleared after it.
  Future<void> _claim() async {
    final material = _key.material;
    final password = material.passphrase;
    if (password == null) return;
    // Read before the claim: attached, the gate replaces this screen.
    final c = context.read<TomSecretsServiceConnection>();
    final os = context.read<TomSecretsOsUnlock>();
    setState(() => _busy = true);
    try {
      await c.claim(password, keyFile: material.keyFileBytes);
      if (c.phase == TomSecretsConnectionPhase.attached && c.locked) {
        await _unlockAfterClaim(c, os, password, material.keyFileBytes);
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      // Unmounted, the field went with this screen.
      if (mounted) {
        _key.passphrase.clear();
        setState(() => _busy = false);
      }
    }
  }

  /// The unlock that follows a claim, as the Unlock screen's: the OS
  /// unlock's token kept, the PIN typed once more after a restart. One the
  /// service refuses (a repository key from the emergency sheet missing,
  /// a GitHub token expired) leaves the Unlock screen to ask for what it
  /// needs, with the service taken over.
  static Future<void> _unlockAfterClaim(
    TomSecretsServiceConnection c,
    TomSecretsOsUnlock os,
    String password,
    Uint8List? keyFile,
  ) async {
    try {
      await c.unlock(password, keyFile: keyFile);
    } on TomSecretsAdminException {
      return;
    }
    await os.keep(remember: false);
    if (c.quickUnlock.pinToRearm) c.askPin(TomSecretsPinStep.rearm);
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomSecretsGateCard(
    titleId: tomSecretsId('gate.claim.titleText'),
    icon: Icons.admin_panel_settings_outlined,
    children: [
      TomText(
        tomId: 'gate.claim.warningText',
        key: const Key('tsm-claim-warning'),
      ),
      SizedBox(height: TomSecretsSpacing.l),
      tomSecretsInPackageScope(
        'tom_credentials_ui',
        () => TomKeyFields(
          controller: _key,
          keyPrefix: 'tsm-claim',
          keyFiles: widget.keyFiles,
          pickerContext: context,
          offersRemember: false,
          autofocus: true,
          onSubmitted: _actions.trigger('gate.claim.claimButton', _claim),
        ),
      ),
      if (_error case final error?) ...[
        SizedBox(height: TomSecretsSpacing.s),
        TomSecretsErrorText(
          tomSecretsText(tomSecretsDescribeAdminError(error)),
          textKey: const Key('tsm-claim-error'),
        ),
      ],
      SizedBox(height: TomSecretsSpacing.l),
      TomFilledButton(
        tomId: 'gate.claim.claimButton',
        key: const Key('tsm-claim'),
        onPressed: _busy || _key.material.passphrase == null
            ? null
            : _actions.trigger('gate.claim.claimButton', _claim),
      ),
      TomSecretsServiceBackActions(),
    ],
  );
}

/// The Unlock screen: the master password and the key file (BP-8: each file
/// with a password of its own is opened afterwards, on the vault browser).
class TomSecretsUnlockScreen extends TomStatefulWidget {
  /// The screen; [keyFiles] picks a key file.
  TomSecretsUnlockScreen({super.key, this.keyFiles});

  /// The host's key-file picker.
  final TomKeyFilePicker? keyFiles;

  @override
  State<TomSecretsUnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends TomState<TomSecretsUnlockScreen> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TomKeyStepController _key = TomKeyStepController();
  final TextEditingController _pin = TextEditingController();

  /// The emergency sheet's repository key (or recovery key), asked for once
  /// the service answered `needs_key` (the device lost it from its
  /// keychain).
  final TextEditingController _repositoryKey = TextEditingController();
  bool _needsRepositoryKey = false;
  TomSecretsAdminException? _error;

  /// The primary did not open with the keys this machine holds
  /// (`needs_key`, or a wrong key file it holds no other of): "Set this
  /// machine up again…" is offered.
  bool _keysLost = false;

  /// The primary's repository (`owner/name`) whose token GitHub refused at
  /// the unlock (`token_expired`, reason `no_copy`): a new one can be given
  /// here, before the unlock (protocol.md 6.3, `token.set` while locked).
  String? _tokenRepository;
  bool _busy = false;
  bool _remember = false;

  /// "Use the master password" while a PIN would unlock.
  bool _usePassword = false;

  /// "Use a PIN next time".
  bool _pinNext = false;

  @override
  void initState() {
    super.initState();
    _key.addListener(_rebuild);
    // A kept unlock (lock mode (c), a saved master password) is tried at
    // once: the OS prompt, then the vaults open (part-os-unlock).
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final os = context.read<TomSecretsOsUnlock>();
      await os.refresh();
      if (mounted && os.offered && os.usable != null) await _osUnlock();
    });
  }

  void _rebuild() => setState(() {});

  Future<void> _osUnlock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.read<TomSecretsOsUnlock>().unlock();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _unlock() async {
    final material = _key.material;
    final password = material.passphrase;
    if (password == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final os = context.read<TomSecretsOsUnlock>();
      final c = context.read<TomSecretsServiceConnection>();
      // Asked before the unlock: the gate shows the PIN step at once.
      if (_pinNext) c.askPin(TomSecretsPinStep.choose);
      try {
        final repositoryKey = _repositoryKey.text.trim();
        await c.unlock(
          password,
          keyFile: material.keyFileBytes,
          repositoryKey: _needsRepositoryKey && repositoryKey.isNotEmpty
              ? repositoryKey
              : null,
        );
      } on Object {
        c.askPin(null);
        rethrow;
      }
      // Unlocked, the gate may have replaced this screen already: its
      // fields went with it.
      if (mounted) {
        _key.passphrase.clear();
        _repositoryKey.clear();
      }
      _needsRepositoryKey = false;
      // The biometric after a lock (the quick unlock's token) or
      // "remember" (the bundle) goes into the gated store.
      await os.keep(remember: _remember);
      // After a restart the PIN is typed once more: no PIN is kept.
      if (!_pinNext && c.quickUnlock.pinToRearm) {
        c.askPin(TomSecretsPinStep.rearm);
      }
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          if (e.kind == 'denied' && e.details['reason'] == 'needs_key') {
            _needsRepositoryKey = true;
          }
          _keysLost =
              e.kind == 'denied' &&
              (e.details['reason'] == 'needs_key' ||
                  (e.details['reason'] == 'bad_password' &&
                      e.details['keyFileHeld'] == false));
          final repository = e.details['repository'];
          _tokenRepository =
              e.kind == 'token_expired' &&
                  e.details['reason'] == 'no_copy' &&
                  repository is String
              ? repository
              : null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for a new GitHub token for [_tokenRepository], has the service
  /// check and keep it (`token.set`), then unlocks again with the master
  /// password still typed.
  Future<void> _newToken() async {
    final repository = _tokenRepository;
    if (repository == null) return;
    final c = context.read<TomSecretsServiceConnection>();
    final field = TextEditingController();
    TomSecretsAdminException? problem;
    var sending = false;
    final scope = ScopeCapture(scope: widget.constructionScope);
    final saved = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: scope.wrap2((BuildContext context, StateSetter setDialog) {
          final actions = TomSecretsActions();
          Future<void> save() async {
            final token = field.text.trim();
            if (token.isEmpty || sending) return;
            setDialog(() {
              sending = true;
              problem = null;
            });
            try {
              await c.request('token.set', {
                'repository': repository,
                'token': token,
              });
              if (context.mounted) Navigator.of(context).pop(true);
            } on TomSecretsAdminException catch (e) {
              setDialog(() {
                sending = false;
                problem = e;
              });
            }
          }

          return TomAlertDialog(
            tomId: 'gate.newToken.tokenDialog',
            key: const Key('tsm-unlock-token-dialog'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(
                  tomId: 'gate.newToken.explanationText',
                  params: {'repository': repository},
                ),
                SizedBox(height: TomSecretsSpacing.m),
                TomSecretsPasswordInput(
                  tomId: 'gate.newToken.tokenField',
                  fieldKey: const Key('tsm-unlock-token-field'),
                  controller: field,
                  autofocus: true,
                  onSubmitted: (_) =>
                      actions.trigger('gate.newToken.saveButton', save)(),
                ),
                if (problem case final p?) ...[
                  SizedBox(height: TomSecretsSpacing.s),
                  Text(
                    tomSecretsText(tomSecretsDescribeAdminError(p)),
                    key: const Key('tsm-unlock-token-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TomTextButton(
                tomId: 'common.cancelButton',
                onPressed: sending
                    ? null
                    : actions.trigger(
                        'common.cancelButton',
                        () => Navigator.of(context).pop(false),
                      ),
              ),
              TomFilledButton(
                tomId: 'gate.newToken.saveButton',
                key: const Key('tsm-unlock-token-save'),
                onPressed: sending
                    ? null
                    : actions.trigger('gate.newToken.saveButton', save),
              ),
            ],
          );
        }),
      ),
    );
    field.dispose();
    if (saved != true || !mounted) return;
    setState(() {
      _tokenRepository = null;
      _error = null;
    });
    await _unlock();
  }

  Future<void> _unlockWithPin() async {
    final pin = _pin.text;
    if (pin.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final c = context.read<TomSecretsServiceConnection>();
    try {
      await c.unlockWithPin(pin);
      // Unlocked, the gate may have replaced this screen already.
      if (mounted) _pin.clear();
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        _pin.clear();
        setState(() {
          _error = e;
          // Nothing left for the PIN to open: the master password.
          if (e.details['reason'] != 'bad_pin') _usePassword = true;
        });
      }
      unawaited(c.refreshStatus().catchError((Object _) {}));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _pin.dispose();
    _repositoryKey.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final os = context.watch<TomSecretsOsUnlock>();
    final kept = os.offered && os.usable != null;
    final quick = c.quickUnlock;
    final withPin = quick.pinArmed && !_usePassword;
    if (withPin) return _pinCard(c, os, kept);
    return TomSecretsGateCard(
      titleId: tomSecretsId('gate.unlock.titleText'),
      children: [
        // [D] The realm unlocked, another chosen (protocol.md 6.15).
        TomSecretsRealmStrip(),
        if (kept) ...[
          TomFilledButton(
            tomId: 'gate.unlock.osUnlockButton',
            params: {'label': tomSecretsText(os.label)},
            key: const Key('tsm-unlock-os'),
            onPressed: _busy
                ? null
                : _actions.trigger('gate.unlock.osUnlockButton', _osUnlock),
            icon: Icon(tomSecretsOsUnlockIcon(os.name ?? '')),
          ),
          SizedBox(height: TomSecretsSpacing.m),
          TomText(
            tomId: 'gate.unlock.orPasswordText',
            textAlign: TextAlign.center,
          ),
          SizedBox(height: TomSecretsSpacing.s),
        ],
        if (os.note case final note? when os.offered)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            child: Text(
              tomSecretsText(note),
              key: const Key('tsm-unlock-os-note'),
              textAlign: TextAlign.center,
            ),
          ),
        if (os.message case final message?)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            child: Text(
              tomSecretsText(message),
              key: const Key('tsm-unlock-os-message'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (c.unlockNeeded)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            child: TomText(
              tomId: 'gate.unlock.unlockNeededText',
              key: const Key('tsm-unlock-needed'),
              textAlign: TextAlign.center,
            ),
          ),
        tomSecretsInPackageScope(
          'tom_credentials_ui',
          () => TomKeyFields(
            controller: _key,
            keyPrefix: 'tsm-unlock',
            keyFiles: widget.keyFiles,
            pickerContext: context,
            offersRemember: false,
            autofocus: !kept,
            onSubmitted: _actions.trigger('gate.unlock.unlockButton', _unlock),
          ),
        ),
        if (!quick.pinOn)
          TomCheckboxListTile(
            tomId: 'gate.unlock.pinNextCheckbox',
            key: const Key('tsm-unlock-pin-next'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _pinNext,
            onChanged: (v) => setState(() => _pinNext = v ?? false),
          ),
        if (os.offered && os.offersQuick)
          TomCheckboxListTile(
            tomId: 'gate.unlock.biometricCheckbox',
            params: {'label': tomSecretsText(os.label)},
            key: const Key('tsm-unlock-biometric'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: os.quickOn,
            onChanged: (v) => unawaited(os.chooseQuick(v ?? false)),
          ),
        if (os.offered && !os.saved)
          TomCheckboxListTile(
            tomId: 'gate.unlock.rememberCheckbox',
            params: {'label': tomSecretsText(os.label)},
            key: const Key('tsm-unlock-remember'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _remember,
            onChanged: (v) => setState(() => _remember = v ?? false),
            subtitle: TomText(
              tomId: 'gate.unlock.rememberWarningText',
              params: {
                'label': tomSecretsText(os.label),
                'handheld': context.read<TomSecretsHost>().handheld,
                'gateOnly': os.gateOnly,
              },
              key: const Key('tsm-unlock-remember-warning'),
            ),
          ),
        if (quick.pinArmed)
          TomTextButton(
            tomId: 'gate.unlock.usePinButton',
            key: const Key('tsm-unlock-use-pin'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'gate.unlock.usePinButton',
                    () => setState(() => _usePassword = false),
                  ),
          ),
        if (_needsRepositoryKey)
          TomSecretsPasswordInput(
            tomId: 'gate.unlock.repositoryKeyField',
            fieldKey: const Key('tsm-unlock-repository-key'),
            controller: _repositoryKey,
            decoration: InputDecoration(helperMaxLines: 3),
            onSubmitted: (_) =>
                _actions.trigger('gate.unlock.unlockButton', _unlock)(),
          ),
        if (_error case final error?) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(tomSecretsDescribeAdminError(error)),
            textKey: const Key('tsm-unlock-error'),
          ),
        ],
        if (_keysLost && tomSecretsMaySetUpAgain(context)) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'gate.unlock.keysLostText',
            key: const Key('tsm-unlock-keys-lost'),
          ),
          TomOutlinedButton(
            tomId: 'gate.unlock.setUpAgainButton',
            key: const Key('tsm-unlock-set-up-again'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'gate.unlock.setUpAgainButton',
                    () => tomSecretsSetUpAgain(context),
                  ),
          ),
        ],
        if (_tokenRepository != null) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomOutlinedButton(
            tomId: 'gate.unlock.newTokenButton',
            key: const Key('tsm-unlock-new-token'),
            onPressed: _busy
                ? null
                : _actions.trigger('gate.unlock.newTokenButton', _newToken),
          ),
        ],
        SizedBox(height: TomSecretsSpacing.l),
        TomFilledButton(
          tomId: 'gate.unlock.unlockButton',
          key: const Key('tsm-unlock'),
          onPressed: _busy || _key.material.passphrase == null
              ? null
              : _actions.trigger('gate.unlock.unlockButton', _unlock),
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
        ),
        ?context.read<TomSecretsHost>().unlockFooter?.call(context),
        TomSecretsServiceBackActions(),
      ],
    );
  }

  /// The quick unlock: the biometric, the PIN, or "Use the master
  /// password".
  Widget _pinCard(
    TomSecretsServiceConnection c,
    TomSecretsOsUnlock os,
    bool kept,
  ) {
    final quick = c.quickUnlock;
    final texts = TomTexts(widget.constructionScope);
    return TomSecretsGateCard(
      titleId: tomSecretsId('gate.unlock.titleText'),
      children: [
        // [D] The realm unlocked, another chosen (protocol.md 6.15).
        TomSecretsRealmStrip(),
        if (kept) ...[
          TomFilledButton(
            tomId: 'gate.unlock.osUnlockButton',
            params: {'label': tomSecretsText(os.label)},
            key: const Key('tsm-unlock-os'),
            onPressed: _busy
                ? null
                : _actions.trigger('gate.unlock.osUnlockButton', _osUnlock),
            icon: Icon(tomSecretsOsUnlockIcon(os.name ?? '')),
          ),
          SizedBox(height: TomSecretsSpacing.m),
          TomText(tomId: 'gate.unlock.orPinText', textAlign: TextAlign.center),
          SizedBox(height: TomSecretsSpacing.s),
        ],
        if (os.note case final note? when os.offered)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            child: Text(
              tomSecretsText(note),
              key: const Key('tsm-unlock-os-note'),
              textAlign: TextAlign.center,
            ),
          ),
        if (os.message case final message?)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            child: Text(
              tomSecretsText(message),
              key: const Key('tsm-unlock-os-message'),
              textAlign: TextAlign.center,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (c.unlockNeeded)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.m),
            child: TomText(
              tomId: 'gate.unlock.unlockNeededText',
              key: const Key('tsm-unlock-needed'),
              textAlign: TextAlign.center,
            ),
          ),
        TomSecretsPasswordInput(
          tomId: 'gate.unlock.pinField',
          fieldKey: const Key('tsm-unlock-pin'),
          controller: _pin,
          autofocus: !kept,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) =>
              _actions.trigger('gate.unlock.pinUnlockButton', _unlockWithPin)(),
        ),
        if (quick.attemptsLeft < 5)
          Padding(
            padding: EdgeInsets.only(top: TomSecretsSpacing.s),
            child: Text(
              texts.count('gate.unlock.pinAttemptsMessage', quick.attemptsLeft),
              key: const Key('tsm-unlock-pin-attempts'),
            ),
          ),
        if (_error case final error?) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsErrorText(
            tomSecretsText(tomSecretsDescribeAdminError(error)),
            textKey: const Key('tsm-unlock-error'),
          ),
        ],
        SizedBox(height: TomSecretsSpacing.l),
        TomFilledButton(
          tomId: 'gate.unlock.pinUnlockButton',
          key: const Key('tsm-unlock-with-pin'),
          onPressed: _busy || _pin.text.isEmpty
              ? null
              : _actions.trigger('gate.unlock.pinUnlockButton', _unlockWithPin),
        ),
        TomTextButton(
          tomId: 'gate.unlock.usePasswordButton',
          key: const Key('tsm-unlock-use-password'),
          onPressed: _busy
              ? null
              : _actions.trigger(
                  'gate.unlock.usePasswordButton',
                  () => setState(() {
                    _usePassword = true;
                    _error = null;
                  }),
                ),
        ),
        ?context.read<TomSecretsHost>().unlockFooter?.call(context),
        TomSecretsServiceBackActions(),
      ],
    );
  }
}

/// The icon of the OS unlock named [label]: a face for Face ID, else the
/// fingerprint (Touch ID, a fingerprint reader, Windows Hello).
IconData tomSecretsOsUnlockIcon(String label) =>
    label.toLowerCase().contains('face')
    ? Icons.face_unlock_outlined
    : Icons.fingerprint_rounded;

/// Asks for the password (and key file) of [store], a file with a password
/// of its own (BP-8), and opens it.
Future<void> tomSecretsUnlockStoreDialog(
  BuildContext context,
  String store, {
  TomKeyFilePicker? keyFiles,
}) => TomDialogs.showDialog<void>(
  context: context,
  builder: (_) => _UnlockStoreDialog(
    store: store,
    keyFiles: keyFiles,
    connection: context.read<TomSecretsServiceConnection>(),
    pickerContext: context,
  ),
);

class _UnlockStoreDialog extends TomStatefulWidget {
  _UnlockStoreDialog({
    required this.store,
    required this.keyFiles,
    required this.connection,
    required this.pickerContext,
  });

  final String store;
  final TomKeyFilePicker? keyFiles;
  final TomSecretsServiceConnection connection;
  final BuildContext pickerContext;

  @override
  State<_UnlockStoreDialog> createState() => _UnlockStoreDialogState();
}

class _UnlockStoreDialogState extends TomState<_UnlockStoreDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TomKeyStepController _key = TomKeyStepController();
  TomSecretsAdminException? _error;

  @override
  void initState() {
    super.initState();
    _key.addListener(() => setState(() {}));
  }

  Future<void> _open() async {
    final material = _key.material;
    final password = material.passphrase;
    if (password == null) return;
    try {
      await widget.connection.unlockStore(
        widget.store,
        password,
        keyFile: material.keyFileBytes,
      );
      if (mounted) Navigator.of(context).pop();
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'gate.openStore.storeDialog',
    params: {'store': widget.store},
    content: SizedBox(
      width: 400,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TomText(
            tomId: 'gate.openStore.ownPasswordText',
            params: {'store': widget.store},
          ),
          SizedBox(height: TomSecretsSpacing.m),
          tomSecretsInPackageScope(
            'tom_credentials_ui',
            () => TomKeyFields(
              controller: _key,
              keyPrefix: 'tsm-store',
              keyFiles: widget.keyFiles,
              pickerContext: widget.pickerContext,
              offersRemember: false,
              autofocus: true,
              onSubmitted: _actions.trigger('gate.openStore.openButton', _open),
            ),
          ),
          if (_error case final error?)
            TomSecretsErrorText(
              tomSecretsText(tomSecretsDescribeAdminError(error)),
            ),
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _actions.trigger(
          'common.cancelButton',
          () => Navigator.of(context).pop(),
        ),
      ),
      TomFilledButton(
        tomId: 'gate.openStore.openButton',
        onPressed: _key.material.passphrase == null
            ? null
            : _actions.trigger('gate.openStore.openButton', _open),
      ),
    ],
  );
}

/// An admin error as the user reads it, a reference to its `Message`
/// element in `adminErrors` (resolved by whoever shows it, i18n.md § 5);
/// never a value. Where the service's own message says what to do, it is
/// shown as it came (a literal, § 9), and an error no element names shows
/// its kind, reason and message as parameters.
TomSecretsTextRef tomSecretsDescribeAdminError(TomSecretsAdminException e) =>
    switch ((e.kind, e.details['reason'])) {
      ('denied', 'bad_password') when e.details['keyFileHeld'] == false =>
        tomSecretsRef('adminErrors.badPasswordKeyFileMessage'),
      ('denied', 'bad_password') => tomSecretsRef(
        'adminErrors.badPasswordMessage',
      ),
      ('denied', 'needs_key') => tomSecretsRef('adminErrors.needsKeyMessage'),
      ('denied', 'bad_pin') => tomSecretsRef(
        'adminErrors.badPinMessage',
        params: {'attemptsLeft': e.details['attemptsLeft']},
      ),
      ('denied', 'pin_wiped') => tomSecretsRef('adminErrors.pinWipedMessage'),
      ('denied', 'quick_expired') => tomSecretsRef(
        'adminErrors.quickExpiredMessage',
      ),
      ('denied', 'no_quick_unlock') => tomSecretsRef(
        'adminErrors.noQuickUnlockMessage',
      ),
      ('denied', 'rekeyed') => tomSecretsRef('adminErrors.rekeyedMessage'),
      // The only malformed PIN a screen sends is one too short (the app
      // encodes what is typed as UTF-8).
      ('malformed', 'pin') => tomSecretsRef(
        'adminErrors.pinMalformedMessage',
        params: {'min': tomSecretsPinMinLength},
      ),
      ('denied', 'password_first') => tomSecretsRef(
        'adminErrors.passwordFirstMessage',
      ),
      ('denied', 'wrong_executable') => tomSecretsRef(
        'adminErrors.wrongExecutableMessage',
      ),
      ('denied', 'history_rewritten') => tomSecretsRef(
        'adminErrors.historyRewrittenMessage',
      ),
      ('denied', 'stale_base') => tomSecretsRef('adminErrors.staleBaseMessage'),
      // Where there is no copy to serve (the mobile app holds none): the
      // refusal says what to do itself.
      ('offline', 'no_copy') ||
      ('token_expired', 'no_copy') => tomSecretsLiteral(e.message),
      ('offline', _) => tomSecretsRef('adminErrors.offlineMessage'),
      ('token_expired', _) => tomSecretsRef('adminErrors.tokenExpiredMessage'),
      ('denied', 'token_refused') => tomSecretsRef(
        'adminErrors.tokenRefusedMessage',
      ),
      ('denied', 'token_no_access') => tomSecretsRef(
        'adminErrors.tokenNoAccessMessage',
      ),
      ('denied', 'token_read_only') => tomSecretsRef(
        'adminErrors.tokenReadOnlyMessage',
      ),
      // The phone's memory guard: its message says what to do.
      ('unavailable', 'kdf_memory') => tomSecretsLiteral(e.message),
      ('not_running', _) => tomSecretsRef('adminErrors.notRunningMessage'),
      (final kind, final reason?) => tomSecretsRef(
        'adminErrors.otherWithReasonMessage',
        params: {'kind': kind, 'reason': reason, 'message': e.message},
      ),
      (final kind, _) => tomSecretsRef(
        'adminErrors.otherMessage',
        params: {'kind': kind, 'message': e.message},
      ),
    };

/// The host's preferences, for widgets below the root.
TomSecretsPreferences tomSecretsPreferencesOf(BuildContext context) =>
    context.read<TomSecretsHost>().preferences;
