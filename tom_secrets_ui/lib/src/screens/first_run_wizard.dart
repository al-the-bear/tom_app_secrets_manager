// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The First run wizard (part-app, Screens › First run; DP-80, DP-83, DP-84,
/// BP-18), opened when the machine is not set up: the primary vault, its
/// protection layers, this machine's settings, then what to do next.
library;

import '../language.dart';
import '../widgets/language_picker.dart';
import '../widgets/password_input.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_credentials_ui/tom_credentials_ui.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import '../state/first_run_model.dart';
import '../state/os_unlock.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/emergency_sheet_offer.dart';
import '../widgets/style.dart';
import '../package_scope.dart';
import 'setup_assistant.dart';

/// The wizard.
class TomSecretsFirstRunWizard extends TomStatefulWidget {
  /// The wizard over [model].
  TomSecretsFirstRunWizard({super.key, required this.model});

  /// Its state.
  final TomSecretsFirstRunModel model;

  @override
  State<TomSecretsFirstRunWizard> createState() => _WizardState();
}

class _WizardState extends TomState<TomSecretsFirstRunWizard> {
  TomSecretsFirstRunModel get m => widget.model;

  late final _actions = TomSecretsActions(widget.constructionScope);

  late final _path = TextEditingController(text: m.localPath);
  late final _owner = TextEditingController(text: m.owner);
  late final _repository = TextEditingController(text: m.repository);
  late final _repositoryPath = TextEditingController(text: m.repositoryPath);
  final _password = TextEditingController();
  final _pairAddress = TextEditingController();
  final _pairCode = TextEditingController();
  final _pairLink = TextEditingController();
  final _pairRelay = TextEditingController();
  final _pairRelayToken = TextEditingController();
  final _pairPassword = TextEditingController();
  final _repeat = TextEditingController();
  final _openKey = TomKeyStepController();
  final _repositoryKey = TextEditingController();
  late final _host = TextEditingController(text: m.host);
  final _environment = TextEditingController();
  late final _idle = TextEditingController(text: '${m.idleMinutes}');

  @override
  void initState() {
    super.initState();
    m.addListener(_rebuild);
    _openKey.addListener(() {
      m.password = _openKey.passphrase.text;
      m.openKeyFile = _openKey.keyFile;
      m.changed();
    });
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    m.removeListener(_rebuild);
    for (final c in [
      _pairAddress,
      _pairCode,
      _pairLink,
      _pairRelay,
      _pairRelayToken,
      _pairPassword,
      _path,
      _owner,
      _repository,
      _repositoryPath,
      _password,
      _repeat,
      _repositoryKey,
      _host,
      _environment,
      _idle,
    ]) {
      c.dispose();
    }
    _openKey.dispose();
    super.dispose();
  }

  TomSecretsHost get _host0 => context.read<TomSecretsHost>();

  /// The chip's caption of step [step] (numbered [number]).
  String _stepLabel(TomSecretsFirstRunStep step, int number) {
    final path = TomCtr.resolvePath(switch (step) {
      TomSecretsFirstRunStep.primary => tomSecretsId(
        'firstRun.steps.vaultText',
      ),
      TomSecretsFirstRunStep.protection => tomSecretsId(
        'firstRun.steps.protectionText',
      ),
      TomSecretsFirstRunStep.machine => tomSecretsId(
        'firstRun.steps.machineText',
      ),
      TomSecretsFirstRunStep.done => tomSecretsId('firstRun.steps.doneText'),
    }, widget.constructionScope);
    return TomCtr.text(path, 'label', {'number': number});
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final steps = [
      (TomSecretsFirstRunStep.primary, Icons.inventory_2_outlined),
      (TomSecretsFirstRunStep.protection, Icons.shield_outlined),
      (TomSecretsFirstRunStep.machine, Icons.computer_outlined),
      (TomSecretsFirstRunStep.done, Icons.check_circle_outline),
    ];
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(TomSecretsSpacing.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Card(
              child: Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        TomSecretsAvatar(
                          icon: Icons.key_rounded,
                          colour: tomSecretsSeed,
                          size: 44,
                        ),
                        SizedBox(width: TomSecretsSpacing.m),
                        Expanded(
                          child: TomText(
                            tomId: 'firstRun.titleText',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: TomSecretsSpacing.l),
                    Row(
                      children: [
                        for (final (i, (step, icon)) in steps.indexed) ...[
                          if (i > 0)
                            Expanded(
                              child: Divider(
                                indent: 4,
                                endIndent: 4,
                                color: i <= m.step.index
                                    ? theme.colorScheme.primary
                                    : null,
                              ),
                            ),
                          TomSecretsChip(
                            i == m.step.index
                                ? _stepLabel(step, i + 1)
                                : '${i + 1}',
                            icon: icon,
                            colour: i == m.step.index
                                ? theme.colorScheme.primary
                                : i < m.step.index
                                ? tomSecretsStatusColour(
                                    TomSecretsStatus.success,
                                  )
                                : theme.colorScheme.outline,
                          ),
                        ],
                      ],
                    ),
                    SizedBox(height: TomSecretsSpacing.l),
                    switch (m.step) {
                      TomSecretsFirstRunStep.primary => _primaryStep(),
                      TomSecretsFirstRunStep.protection => _protectionStep(),
                      TomSecretsFirstRunStep.machine => _machineStep(),
                      TomSecretsFirstRunStep.done => _doneStep(),
                    },
                    if (m.error != null) ...[
                      SizedBox(height: TomSecretsSpacing.m),
                      Container(
                        key: const Key('tsm-fr-error'),
                        padding: EdgeInsets.all(TomSecretsSpacing.ms),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              color: theme.colorScheme.onErrorContainer,
                            ),
                            SizedBox(width: TomSecretsSpacing.s),
                            Expanded(
                              child: Text(
                                tomSecretsText(m.error!),
                                style: TextStyle(
                                  color: theme.colorScheme.onErrorContainer,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    SizedBox(height: TomSecretsSpacing.l),
                    _buttons(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// "Use a PIN after the first unlock" (step 3).
  bool _pinAfter = false;

  /// Opens the vaults: the biometric after a lock kept (when chosen), the
  /// PIN asked for (when chosen), then the shell.
  Future<void> _finish(TomSecretsServiceConnection c) async {
    if (c.phase == TomSecretsConnectionPhase.attached && !c.locked) {
      try {
        await context.read<TomSecretsOsUnlock>().keep();
      } on Object {
        // The master password unlocks; Settings keeps it later.
      }
      if (_pinAfter) c.askPin(TomSecretsPinStep.choose);
    }
    c.endFirstRun();
  }

  Widget _buttons() {
    final c = context.read<TomSecretsServiceConnection>();
    if (m.step == TomSecretsFirstRunStep.done) {
      return TomFilledButton(
        tomId: 'firstRun.navigation.finishButton',
        key: const Key('tsm-fr-finish'),
        params: {'attached': c.phase == TomSecretsConnectionPhase.attached},
        onPressed: _actions.trigger(
          'firstRun.navigation.finishButton',
          () => _finish(c),
        ),
        icon: const Icon(Icons.arrow_forward),
      );
    }
    final blocker = m.blocker;
    final last = m.step == TomSecretsFirstRunStep.machine;
    return Row(
      children: [
        if (m.step != TomSecretsFirstRunStep.primary)
          TomTextButton(
            tomId: 'firstRun.navigation.backButton',
            key: const Key('tsm-fr-back'),
            onPressed: m.busy
                ? null
                : _actions.trigger('firstRun.navigation.backButton', m.back),
          ),
        const Spacer(),
        if (blocker != null)
          Flexible(
            child: Padding(
              padding: EdgeInsets.only(right: TomSecretsSpacing.m),
              child: Text(
                tomSecretsText(blocker),
                key: const Key('tsm-fr-blocker'),
                textAlign: TextAlign.end,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        if (m.busy)
          SizedBox(
            width: TomSecretsSpacing.xl,
            height: TomSecretsSpacing.xl,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        else
          TomFilledButton(
            tomId: last
                ? tomSecretsId('firstRun.navigation.setupButton')
                : tomSecretsId('firstRun.navigation.nextButton'),
            key: Key(last ? 'tsm-fr-setup' : 'tsm-fr-next'),
            onPressed: blocker != null
                ? null
                : last
                ? _actions.trigger('firstRun.navigation.setupButton', m.setUp)
                : _actions.trigger('firstRun.navigation.nextButton', m.next),
          ),
      ],
    );
  }

  // ---- Step 1 ----

  Widget _primaryStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      // The language first (tsm_i18n12): the system's preselected; none
      // where no language is installed (the wizard shown alone).
      if (TomSecretsLanguage.current != null) ...[
        Align(
          alignment: Alignment.centerLeft,
          child: TomSecretsLanguagePicker(withNote: false),
        ),
        SizedBox(height: TomSecretsSpacing.m),
      ],
      _demoCard(),
      SizedBox(height: TomSecretsSpacing.l),
      TomSegmentedButton<bool>(
        tomId: 'firstRun.primary.sourceSelect',
        segments: [
          ButtonSegment(
            value: false,
            icon: const Icon(Icons.inventory_2_outlined),
            label: TomText(
              tomId: 'firstRun.primary.hereOption',
              key: const Key('tsm-fr-here'),
            ),
          ),
          ButtonSegment(
            value: true,
            icon: const Icon(Icons.devices_outlined),
            label: TomText(
              tomId: 'firstRun.primary.pairOption',
              key: const Key('tsm-fr-pair'),
            ),
          ),
        ],
        selected: {m.byPairing},
        onSelectionChanged: (s) {
          _pairPassword.clear();
          m.password = '';
          m.byPairing = s.single;
        },
      ),
      SizedBox(height: TomSecretsSpacing.l),
      if (m.byPairing) _pairingPanel() else _vaultPanel(),
    ],
  );

  /// "Try the demo vault" (store publishing, D8): the public demo vault
  /// set up in one click, its repository and master password filled in.
  Widget _demoCard() {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Row(
          children: [
            Icon(Icons.science_outlined, color: theme.colorScheme.primary),
            SizedBox(width: TomSecretsSpacing.m),
            Expanded(child: TomText(tomId: 'firstRun.primary.demoText')),
            SizedBox(width: TomSecretsSpacing.m),
            TomFilledButton(
              tomId: 'firstRun.primary.demoButton',
              key: const Key('tsm-fr-demo'),
              tonal: true,
              onPressed: m.busy || m.receiving
                  ? null
                  : _actions.trigger('firstRun.primary.demoButton', m.tryDemo),
              icon: const Icon(Icons.play_arrow_rounded),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pairingPanel() {
    final theme = Theme.of(context);
    final receipt = m.receipt;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(
          tomId: 'firstRun.pairing.introText',
          style: theme.textTheme.bodyMedium,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomTextField(
          tomId: 'firstRun.pairing.addressField',
          key: const Key('tsm-fr-pair-address'),
          params: {'canFind': m.canFind},
          controller: _pairAddress,
          enabled: receipt == null && !m.receiving,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.lan_outlined),
          ),
          onChanged: (v) {
            m.pairAddress = v;
            m.changed();
          },
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'firstRun.pairing.codeField',
          key: const Key('tsm-fr-pair-code'),
          controller: _pairCode,
          enabled: receipt == null && !m.receiving,
          autocorrect: false,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.password_outlined),
          ),
          onChanged: (v) {
            m.pairCode = v;
            m.changed();
          },
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'firstRun.pairing.relayField',
          key: const Key('tsm-fr-pair-relay'),
          controller: _pairRelay,
          enabled: receipt == null && !m.receiving,
          autocorrect: false,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.hub_outlined),
          ),
          onChanged: (v) {
            m.pairRelay = v;
            m.changed();
          },
        ),
        if (_pairRelay.text.trim().startsWith('github:')) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsPasswordInput(
            tomId: 'firstRun.pairing.relayTokenField',
            fieldKey: const Key('tsm-fr-pair-relay-token'),
            controller: _pairRelayToken,
            enabled: receipt == null && !m.receiving,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.key_outlined),
            ),
            onChanged: (v) {
              m.pairRelayToken = v;
              m.changed();
            },
          ),
        ],
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'firstRun.pairing.linkField',
          key: const Key('tsm-fr-pair-link'),
          controller: _pairLink,
          enabled: receipt == null && !m.receiving,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.link)),
          onChanged: (v) {
            m.pairLink = v;
            m.changed();
          },
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomTextField(
          tomId: 'firstRun.pairing.hostField',
          key: const Key('tsm-fr-pair-host'),
          controller: _host,
          enabled: receipt == null && !m.receiving,
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.computer_outlined),
          ),
          onChanged: (v) {
            m.host = v.trim();
            m.changed();
          },
        ),
        SizedBox(height: TomSecretsSpacing.m),
        if (receipt == null)
          Align(
            alignment: Alignment.centerLeft,
            child: m.receiving
                ? Padding(
                    padding: EdgeInsets.all(TomSecretsSpacing.s),
                    child: TomText(tomId: 'firstRun.pairing.waitingText'),
                  )
                : TomFilledButton(
                    tomId: 'firstRun.pairing.pairButton',
                    key: const Key('tsm-fr-pair-receive'),
                    tonal: true,
                    icon: const Icon(Icons.download_outlined),
                    onPressed: _actions.trigger(
                      'firstRun.pairing.pairButton',
                      m.receive,
                    ),
                  ),
          )
        else ...[
          Container(
            key: const Key('tsm-fr-pair-received'),
            padding: EdgeInsets.all(TomSecretsSpacing.ms),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(
                  tomId: 'firstRun.pairing.pairedText',
                  params: {
                    'giver': receipt.giver,
                    'through': m.pairedThrough ?? m.pairAddress,
                  },
                  style: theme.textTheme.titleSmall,
                ),
                for (final v in receipt.bundle.vaults)
                  TomText(
                    tomId: 'firstRun.pairing.vaultText',
                    params: {
                      'name': v.name,
                      'primary': v.primary,
                      'locator': v.locator,
                    },
                  ),
                if (receipt.bundle.configYaml != null)
                  TomText(tomId: 'firstRun.pairing.configText'),
                for (final t in receipt.bundle.tokens)
                  TomText(
                    tomId: 'firstRun.pairing.tokenText',
                    params: {'repository': t.repository},
                  ),
                SizedBox(height: TomSecretsSpacing.xs),
                TomText(
                  tomId: 'firstRun.pairing.nothingStoredText',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          SizedBox(height: TomSecretsSpacing.m),
          TomSecretsPasswordInput(
            tomId: 'firstRun.pairing.passwordField',
            fieldKey: const Key('tsm-fr-pair-password'),
            controller: _pairPassword,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.lock_outline),
            ),
            onChanged: (v) {
              m.password = v;
              m.changed();
            },
          ),
        ],
      ],
    );
  }

  Widget _vaultPanel() {
    final files = _host0.files;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(
          tomId: 'firstRun.vault.introText',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomSegmentedButton<bool>(
          tomId: 'firstRun.vault.createSelect',
          segments: [
            ButtonSegment(
              value: true,
              icon: const Icon(Icons.add_circle_outline),
              label: TomText(
                tomId: 'firstRun.vault.createOption',
                key: const Key('tsm-fr-create'),
              ),
            ),
            ButtonSegment(
              value: false,
              icon: const Icon(Icons.folder_open_outlined),
              label: TomText(
                tomId: 'firstRun.vault.openOption',
                key: const Key('tsm-fr-open'),
              ),
            ),
          ],
          selected: {m.create},
          onSelectionChanged: (s) => m.create = s.single,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomSegmentedButton<bool>(
          tomId: 'firstRun.vault.placeSelect',
          segments: [
            ButtonSegment(
              value: false,
              icon: const Icon(Icons.computer_outlined),
              label: TomText(
                tomId: 'firstRun.vault.localOption',
                key: const Key('tsm-fr-local'),
              ),
            ),
            ButtonSegment(
              value: true,
              icon: const Icon(Icons.cloud_outlined),
              label: TomText(
                tomId: 'firstRun.vault.gitHubOption',
                key: const Key('tsm-fr-github'),
              ),
            ),
          ],
          selected: {m.onGitHub},
          onSelectionChanged: (s) => m.onGitHub = s.single,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        if (!m.onGitHub)
          Row(
            children: [
              Expanded(
                child: TomTextField(
                  tomId: 'firstRun.vault.pathField',
                  key: const Key('tsm-fr-path'),
                  controller: _path,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.description_outlined),
                  ),
                  onChanged: (v) {
                    m.localPath = v;
                    m.changed();
                  },
                ),
              ),
              if (files != null) ...[
                SizedBox(width: TomSecretsSpacing.s),
                TomIconButton(
                  tomId: 'firstRun.vault.chooseIconButton',
                  key: const Key('tsm-fr-choose'),
                  icon: const Icon(Icons.folder_outlined),
                  onPressed: _actions.trigger(
                    'firstRun.vault.chooseIconButton',
                    () async {
                      final path = await files.choosePath(
                        save: m.create,
                        suggestedName: 'primary.kdbx',
                      );
                      if (path == null) return;
                      _path.text = path;
                      m.localPath = path;
                      m.changed();
                    },
                  ),
                ),
              ],
            ],
          )
        else
          ..._gitHubFields(),
        SizedBox(height: TomSecretsSpacing.l),
        TomText(
          tomId: 'firstRun.vault.passwordText',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (m.create) ...[
          TomSecretsPasswordInput(
            tomId: 'firstRun.vault.passwordField',
            fieldKey: const Key('tsm-fr-password'),
            controller: _password,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.password)),
            onChanged: (v) {
              m.password = v;
              m.changed();
            },
          ),
          SizedBox(height: TomSecretsSpacing.s),
          TomSecretsPasswordInput(
            tomId: 'firstRun.vault.repeatField',
            fieldKey: const Key('tsm-fr-repeat'),
            controller: _repeat,
            decoration: InputDecoration(prefixIcon: const Icon(Icons.password)),
            onChanged: (v) {
              m.repeat = v;
              m.changed();
            },
          ),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'firstRun.vault.recoveryText',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ] else
          tomSecretsInPackageScope(
            'tom_credentials_ui',
            () => TomKeyFields(
              controller: _openKey,
              keyPrefix: 'tsm-fr-key',
              keyFiles: _host0.keyFiles,
              offersRemember: false,
            ),
          ),
      ],
    );
  }

  List<Widget> _gitHubFields() {
    final check = m.checked;
    String date(DateTime d) => d.toLocal().toString().split(' ').first;
    void repositoryEdited(void Function() set) {
      set();
      m.repositoryChanged();
    }

    return [
      Row(
        children: [
          Expanded(
            child: TomTextField(
              tomId: 'firstRun.vault.ownerField',
              key: const Key('tsm-fr-owner'),
              controller: _owner,
              onChanged: (v) => repositoryEdited(() => m.owner = v),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.sm),
            child: Text('/'),
          ),
          Expanded(
            child: TomTextField(
              tomId: 'firstRun.vault.repositoryField',
              key: const Key('tsm-fr-repository'),
              controller: _repository,
              onChanged: (v) => repositoryEdited(() => m.repository = v),
            ),
          ),
        ],
      ),
      SizedBox(height: TomSecretsSpacing.s),
      TomTextField(
        tomId: 'firstRun.vault.repositoryPathField',
        key: const Key('tsm-fr-repo-path'),
        controller: _repositoryPath,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.description_outlined),
        ),
        onChanged: (v) {
          m.repositoryPath = v;
          m.changed();
        },
      ),
      SizedBox(height: TomSecretsSpacing.s),
      TomText(
        tomId: 'firstRun.vault.gitHubText',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      SizedBox(height: TomSecretsSpacing.s),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TomOutlinedButton(
            tomId: 'firstRun.vault.tokenButton',
            key: const Key('tsm-fr-token'),
            params: {'hasToken': m.hasToken},
            icon: const Icon(Icons.vpn_key_outlined),
            onPressed: _actions.trigger('firstRun.vault.tokenButton', () async {
              final token = await showTomTokenDialog(
                context,
                host: tomSecretsGitHubHost,
              );
              if (token != null) await m.storeToken(token);
            }),
          ),
          TomFilledButton(
            tomId: 'firstRun.vault.checkButton',
            key: const Key('tsm-fr-check'),
            tonal: true,
            icon: const Icon(Icons.verified_outlined),
            onPressed: m.owner.trim().isEmpty || m.repository.trim().isEmpty
                ? null
                : _actions.trigger('firstRun.vault.checkButton', () async {
                    try {
                      await withTomTokenFlow(
                        context,
                        keeper: m,
                        action: m.checkGitHub,
                      );
                    } on TomSecretsFirstRunException catch (e) {
                      m.fail(tomSecretsLiteral(e.message));
                    }
                  }),
          ),
        ],
      ),
      if (check != null) ...[
        SizedBox(height: TomSecretsSpacing.s),
        Row(
          key: const Key('tsm-fr-checked'),
          children: [
            Icon(
              Icons.check_circle,
              color: tomSecretsStatusColour(TomSecretsStatus.success),
              size: 18,
            ),
            SizedBox(width: TomSecretsSpacing.s),
            Expanded(
              child: TomText(
                tomId: 'firstRun.vault.checkedText',
                params: {
                  'owner': m.owner.trim(),
                  'repository': m.repository.trim(),
                  'branch': check.defaultBranch,
                  'expires': m.tokenExpires == null
                      ? null
                      : date(m.tokenExpires!),
                },
              ),
            ),
            if (check.expires == null)
              TomTextButton(
                tomId: 'firstRun.vault.expiryButton',
                key: const Key('tsm-fr-expiry'),
                params: {'hasExpiry': m.tokenExpires != null},
                onPressed: _actions.trigger(
                  'firstRun.vault.expiryButton',
                  () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      firstDate: now,
                      lastDate: now.add(const Duration(days: 366 * 2)),
                      initialDate:
                          m.tokenExpires?.toLocal() ??
                          now.add(const Duration(days: 90)),
                    );
                    if (picked != null) {
                      m.tokenExpires = picked.toUtc();
                      m.changed();
                    }
                  },
                ),
              ),
          ],
        ),
      ],
    ];
  }

  // ---- Step 2 ----

  Future<void> _saveCopy(
    String name,
    List<int> bytes,
    void Function() saved,
  ) async {
    final files = _host0.files;
    if (files == null) return;
    if (await files.save(name, Uint8List.fromList(bytes))) {
      saved();
      m.changed();
    }
  }

  Widget _protectionStep() {
    final theme = Theme.of(context);
    final files = _host0.files;
    if (!m.create) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (m.openIsOuter) ...[
            TomText(
              tomId: 'firstRun.protection.outerText',
              params: {'fileName': m.fileName},
            ),
            SizedBox(height: TomSecretsSpacing.s),
            Row(
              children: [
                Expanded(
                  child: TomSecretsPasswordInput(
                    tomId: 'firstRun.protection.repositoryKeyField',
                    fieldKey: const Key('tsm-fr-repokey'),
                    controller: _repositoryKey,
                    decoration: InputDecoration(
                      prefixIcon: const Icon(
                        Icons.enhanced_encryption_outlined,
                      ),
                    ),
                    onChanged: (v) {
                      m.openRepositoryKey = v;
                      m.changed();
                    },
                  ),
                ),
                if (files != null) ...[
                  SizedBox(width: TomSecretsSpacing.s),
                  TomOutlinedButton(
                    tomId: 'firstRun.protection.loadButton',
                    key: const Key('tsm-fr-repokey-load'),
                    onPressed: _actions.trigger(
                      'firstRun.protection.loadButton',
                      () async {
                        final picked = await files.pick();
                        if (picked == null) return;
                        final text = utf8
                            .decode(picked.bytes, allowMalformed: true)
                            .trim();
                        _repositoryKey.text = text;
                        m.openRepositoryKey = text;
                        m.changed();
                      },
                    ),
                  ),
                ],
              ],
            ),
          ] else
            TomText(
              tomId: 'firstRun.protection.plainText',
              params: {'fileName': m.fileName, 'keyFile': m.openKeyFile?.name},
            ),
        ],
      );
    }
    final keyFileSection = TomCtr.resolvePath(
      'firstRun.protection.keyFileSection',
      TomScope.current,
    );
    final outerSection = TomCtr.resolvePath(
      'firstRun.protection.outerSection',
      TomScope.current,
    );
    final emergencySheetSection = TomCtr.resolvePath(
      'firstRun.protection.emergencySheetSection',
      TomScope.current,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(
          tomId: 'firstRun.protection.introText',
          style: theme.textTheme.bodyMedium,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        TomSecretsSection(
          title: TomCtr.text(keyFileSection, 'title'),
          icon: Icons.key_outlined,
          trailing: TomSwitch(
            tomId: 'firstRun.protection.keyFileSwitch',
            key: const Key('tsm-fr-keyfile-switch'),
            value: m.useKeyFile,
            onChanged: (v) => m.useKeyFile = v,
          ),
          children: [
            TomText(tomId: 'firstRun.protection.keyFileText'),
            if (m.useKeyFile) ...[
              SizedBox(height: TomSecretsSpacing.s),
              _copyRow(
                key: const Key('tsm-fr-keyfile-save'),
                saved: m.keyFileSaved,
                savedId: tomSecretsId('firstRun.protection.keyFileSavedText'),
                unsavedId: tomSecretsId(
                  'firstRun.protection.keyFileUnsavedText',
                ),
                buttonId: tomSecretsId('firstRun.protection.keyFileSaveButton'),
                onSave: files == null
                    ? null
                    : () => _saveCopy(
                        'primary.keyx',
                        m.newKeyFile!,
                        () => m.keyFileSaved = true,
                      ),
              ),
            ],
          ],
        ),
        TomSecretsSection(
          title: TomCtr.text(outerSection, 'title'),
          icon: Icons.enhanced_encryption_outlined,
          trailing: TomSwitch(
            tomId: 'firstRun.protection.outerEncryptionSwitch',
            key: const Key('tsm-fr-outer-switch'),
            value: m.useOuter,
            onChanged: (v) => m.useOuter = v,
          ),
          children: [
            TomText(
              tomId: 'firstRun.protection.outerEncryptionText',
              params: {
                'fileName': m.useOuter ? m.fileName : 'primary.kdbx.tsmx',
              },
            ),
            if (m.useOuter) ...[
              SizedBox(height: TomSecretsSpacing.s),
              TomDropdownButtonFormField<TomSecretsOuterCipher>(
                tomId: 'firstRun.protection.cipherSelect',
                key: const Key('tsm-fr-cipher'),
                value: m.cipher,
                items: [
                  TomDropdownMenuItem(
                    tomId: 'firstRun.protection.xchachaOption',
                    value: TomSecretsOuterCipher.xchacha20Poly1305,
                    child: TomText(tomId: 'firstRun.protection.xchachaOption'),
                  ),
                  TomDropdownMenuItem(
                    tomId: 'firstRun.protection.aesOption',
                    value: TomSecretsOuterCipher.aes256Gcm,
                    child: TomText(tomId: 'firstRun.protection.aesOption'),
                  ),
                ],
                onChanged: (v) {
                  m.cipher = v!;
                  m.changed();
                },
              ),
              SizedBox(height: TomSecretsSpacing.s),
              _copyRow(
                key: const Key('tsm-fr-repokey-save'),
                saved: m.repositoryKeySaved,
                savedId: tomSecretsId(
                  'firstRun.protection.repositoryKeySavedText',
                ),
                unsavedId: tomSecretsId(
                  'firstRun.protection.repositoryKeyUnsavedText',
                ),
                buttonId: tomSecretsId(
                  'firstRun.protection.repositoryKeySaveButton',
                ),
                onSave: files == null
                    ? null
                    : () => _saveCopy(
                        'primary.repository-key.txt',
                        utf8.encode('${m.newRepositoryKey!.toBase64()}\n'),
                        () => m.repositoryKeySaved = true,
                      ),
              ),
            ],
          ],
        ),
        if (m.useKeyFile || m.useOuter)
          TomText(
            tomId: 'firstRun.protection.rotationText',
            params: {'months': tomSecretsPrimaryKeyMonths},
            style: theme.textTheme.bodySmall,
          ),
        if (m.locator != null)
          TomSecretsSection(
            title: TomCtr.text(emergencySheetSection, 'title'),
            icon: Icons.print_outlined,
            children: [
              TomSecretsEmergencySheetOffer(
                sheet: () async => m.emergencySheet,
              ),
            ],
          ),
      ],
    );
  }

  /// A copy's state ([savedId] once [saved], else [unsavedId]) and its
  /// "Save a copy…" button [buttonId].
  Widget _copyRow({
    required Key key,
    required bool saved,
    required String savedId,
    required String unsavedId,
    required String buttonId,
    required Future<void> Function()? onSave,
  }) => Row(
    children: [
      Icon(
        saved ? Icons.check_circle : Icons.warning_amber_rounded,
        size: 18,
        color: tomSecretsStatusColour(
          saved ? TomSecretsStatus.success : TomSecretsStatus.warning,
        ),
      ),
      SizedBox(width: TomSecretsSpacing.s),
      Expanded(child: TomText(tomId: saved ? savedId : unsavedId)),
      if (onSave != null)
        TomOutlinedButton(
          tomId: buttonId,
          key: key,
          onPressed: _actions.trigger(buttonId, onSave),
        ),
    ],
  );

  // ---- Step 3 ----

  /// After a lock: the biometric (where the platform has one) and a PIN
  /// (part-app, Unlocking).
  List<Widget> _quickUnlockChoices() {
    final os = context.watch<TomSecretsOsUnlock>();
    return [
      TomText(
        tomId: 'firstRun.machine.afterLockText',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      if (os.offered && os.offersQuick)
        TomCheckboxListTile(
          tomId: 'firstRun.machine.biometricCheckbox',
          key: const Key('tsm-fr-quick-biometric'),
          params: {'method': tomSecretsText(os.label)},
          contentPadding: EdgeInsets.zero,
          dense: true,
          value: os.quickOn,
          onChanged: (v) => unawaited(os.chooseQuick(v ?? false)),
        ),
      TomCheckboxListTile(
        tomId: 'firstRun.machine.pinCheckbox',
        key: const Key('tsm-fr-pin'),
        contentPadding: EdgeInsets.zero,
        dense: true,
        value: _pinAfter,
        onChanged: (v) => setState(() => _pinAfter = v ?? false),
      ),
    ];
  }

  Widget _machineStep() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TomTextField(
        tomId: 'firstRun.machine.hostField',
        key: const Key('tsm-fr-host'),
        controller: _host,
        // A paired machine keeps the name the other machine recorded.
        enabled: m.receipt == null,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.computer_outlined),
        ),
        onChanged: (v) {
          m.host = v.trim();
          m.changed();
        },
      ),
      SizedBox(height: TomSecretsSpacing.s),
      TomTextField(
        tomId: 'firstRun.machine.environmentField',
        key: const Key('tsm-fr-env'),
        controller: _environment,
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.layers_outlined),
        ),
        onChanged: (v) => m.defaultEnvironment = v,
      ),
      TomSwitchListTile(
        tomId: 'firstRun.machine.servedSwitch',
        key: const Key('tsm-fr-served'),
        contentPadding: EdgeInsets.zero,
        value: m.servesPrimaryOnly,
        onChanged: (v) {
          m.servesPrimaryOnly = v;
          m.changed();
        },
      ),
      SizedBox(height: TomSecretsSpacing.xs),
      TomText(
        tomId: 'firstRun.machine.lockText',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      SizedBox(height: TomSecretsSpacing.s),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TomSegmentedButton<TomSecretsFirstRunLock>(
            tomId: 'firstRun.machine.lockSelect',
            segments: [
              ButtonSegment(
                value: TomSecretsFirstRunLock.idle,
                label: TomText(
                  tomId: 'firstRun.machine.idleOption',
                  key: const Key('tsm-fr-lock-idle'),
                ),
              ),
              ButtonSegment(
                value: TomSecretsFirstRunLock.never,
                label: TomText(
                  tomId: 'firstRun.machine.neverOption',
                  key: const Key('tsm-fr-lock-never'),
                ),
              ),
            ],
            selected: {m.lock},
            onSelectionChanged: (s) {
              m.lock = s.single;
              m.changed();
            },
          ),
          if (m.lock == TomSecretsFirstRunLock.idle)
            SizedBox(
              width: 140,
              child: TomTextField(
                tomId: 'firstRun.machine.idleField',
                key: const Key('tsm-fr-idle'),
                controller: _idle,
                keyboardType: TextInputType.number,
                onChanged: (v) {
                  m.idleMinutes = int.tryParse(v.trim()) ?? 0;
                  m.changed();
                },
              ),
            ),
        ],
      ),
      SizedBox(height: TomSecretsSpacing.s),
      ..._quickUnlockChoices(),
      TomExpansionTile(
        tomId: 'firstRun.machine.advancedTile',
        // The theme's dense list tiles, as ExpansionTile took them.
        dense: true,
        key: const Key('tsm-fr-advanced'),
        tilePadding: EdgeInsets.zero,
        children: [
          TomDropdownButtonFormField<TomSecretsDeviceKeyMode>(
            tomId: 'firstRun.machine.deviceKeySelect',
            key: const Key('tsm-fr-device-key'),
            value: m.deviceKey,
            items: [
              TomDropdownMenuItem(
                tomId: 'firstRun.machine.autoOption',
                value: TomSecretsDeviceKeyMode.auto,
                child: TomText(tomId: 'firstRun.machine.autoOption'),
              ),
              TomDropdownMenuItem(
                tomId: 'firstRun.machine.keychainOption',
                value: TomSecretsDeviceKeyMode.keychain,
                child: TomText(tomId: 'firstRun.machine.keychainOption'),
              ),
              TomDropdownMenuItem(
                tomId: 'firstRun.machine.vaultOption',
                value: TomSecretsDeviceKeyMode.vault,
                child: TomText(tomId: 'firstRun.machine.vaultOption'),
              ),
              TomDropdownMenuItem(
                tomId: 'firstRun.machine.keyfileOption',
                value: TomSecretsDeviceKeyMode.keyfile,
                child: TomText(tomId: 'firstRun.machine.keyfileOption'),
              ),
            ],
            onChanged: (v) {
              m.deviceKey = v!;
              m.changed();
            },
          ),
        ],
      ),
    ],
  );

  // ---- Step 4 ----

  Widget _doneStep() {
    final result = m.result;
    final actions = _host0.firstRunActions;
    final theme = Theme.of(context);
    String date(DateTime d) => d.toLocal().toString().split(' ').first;
    Widget offer(String id, String tileId, IconData icon) {
      final action = actions[id];
      return Card(
        child: TomListTile(
          tomId: tileId,
          key: Key('tsm-fr-offer-$id'),
          enabled: action != null,
          leading: TomSecretsAvatar(
            icon: icon,
            colour: tomSecretsVaultColour(id),
          ),
          subtitle: action == null
              ? TomText(tomId: 'firstRun.done.unavailableText')
              : null,
          trailing: const Icon(Icons.chevron_right),
          onTap: action == null
              ? null
              : _actions.trigger(tileId, () => action(context)),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (result != null) ...[
          Row(
            children: [
              Icon(
                Icons.check_circle,
                color: tomSecretsStatusColour(TomSecretsStatus.success),
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Expanded(
                child: TomText(
                  tomId: 'firstRun.done.setUpText',
                  params: {
                    'created': result.created,
                    'giver': m.receipt?.giver,
                  },
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          SizedBox(height: TomSecretsSpacing.s),
          Text(m.primaryLocatorText ?? '', key: const Key('tsm-fr-summary')),
          if (result.keysDue != null)
            TomText(
              tomId: 'firstRun.done.keysDueText',
              params: {'due': date(result.keysDue!)},
            ),
          if (result.githubTokenExpires != null)
            TomText(
              tomId: 'firstRun.done.tokenExpiresText',
              params: {'expires': date(result.githubTokenExpires!)},
            ),
          SizedBox(height: TomSecretsSpacing.l),
        ],
        TomText(
          tomId: 'firstRun.done.nextText',
          style: theme.textTheme.titleSmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        offer(
          TomSecretsFirstRunActions.import,
          tomSecretsId('firstRun.done.importTile'),
          Icons.move_to_inbox_outlined,
        ),
        offer(
          TomSecretsFirstRunActions.pair,
          tomSecretsId('firstRun.done.pairTile'),
          Icons.devices_outlined,
        ),
        // The setup assistant: every way to go on from here (tsm_next11b).
        Card(
          child: TomListTile(
            tomId: 'firstRun.done.setupAssistantTile',
            key: const Key('tsm-fr-setup-assistant'),
            leading: TomSecretsAvatar(
              icon: Icons.assistant_rounded,
              colour: tomSecretsVaultColour('setup'),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _actions.trigger(
              'firstRun.done.setupAssistantTile',
              () => showTomSecretsSetupAssistant(
                context,
                readOnly: _host0.handheld,
                // Before the shell, a step names its screen.
                canOpenScreens: false,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
