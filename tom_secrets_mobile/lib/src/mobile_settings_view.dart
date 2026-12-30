// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mobile app's settings: the biometric unlock, the refresh interval,
/// the lock and clipboard timeouts, the Android Autofill service, this
/// device's setup.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import 'mobile_autofill.dart';
import 'mobile_documents.dart';
import 'mobile_engine.dart';
import 'mobile_settings_index.dart';

/// The settings view.
class TomSecretsMobileSettingsView extends TomStatefulWidget {
  /// The settings of [engine]; [onForget] forgets this device's setup.
  TomSecretsMobileSettingsView({
    super.key,
    required this.engine,
    this.onForget,
    this.autofill,
    this.onHealth,
  });

  /// The engine.
  final TomSecretsMobileEngine engine;

  /// The Android Autofill service's platform side, or null where there is
  /// none (iOS).
  final TomSecretsAutofillPlatform? autofill;

  /// Opens the Health screen, or null.
  final void Function()? onHealth;

  /// Forgets the setup (back to the setup screen), or null.
  final Future<void> Function()? onForget;

  @override
  State<TomSecretsMobileSettingsView> createState() => _SettingsState();
}

/// An option of a choice: its `Option` element and parameters.
typedef _Option = (String id, Map<String, Object?> params);

class _SettingsState extends TomState<TomSecretsMobileSettingsView> {
  late final _actions = TomSecretsActions(widget.constructionScope);

  TomSecretsMobileSettings get _settings => widget.engine.settings;

  // The settings search (tsm_ux5): a field of its own above the list,
  // the phone having no top bar search. Its index read in the phone's
  // scope.
  late final TomSecretsSettingsSearch _search = widget.constructionScope
      .runInScope(
        () => TomSecretsSettingsSearch(tomSecretsMobileSettingsEntries()),
      );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Whether the Autofill service is the device's, as last asked (null:
  /// the device has none).
  bool? _autofillOn;

  @override
  void initState() {
    super.initState();
    unawaited(_readAutofill());
  }

  Future<void> _readAutofill() async {
    final on = await widget.autofill?.serviceEnabled();
    if (mounted) setState(() => _autofillOn = on);
  }

  Future<void> _set(String key, int value) async {
    if (key == TomSecretsMobileKeys.refreshMinutes) {
      await widget.engine.request('settings.set', {
        'device': {'refreshMinutes': value},
      });
    } else {
      await _settings.set(key, value);
    }
    if (mounted) setState(() {});
  }

  /// A KDBX file picked, named and opened with its password, then listed in
  /// the primary (`TomSecretsMobileEngine.addDocumentVault`).
  Future<void> _addFileVault() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final session = context.read<TomSecretsSession>();
    final picked = await widget.engine.documents!.pickVault();
    if (picked == null || !mounted) return;
    final dot = picked.name.lastIndexOf('.');
    final answer =
        await TomDialogs.showDialog<({String name, String password})>(
          context: context,
          builder: (_) => _AddFileVaultDialog(
            fileName: picked.name,
            suggestedName:
                (dot > 0 ? picked.name.substring(0, dot) : picked.name)
                    .toLowerCase()
                    .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-'),
          ),
        );
    if (answer == null || answer.name.isEmpty) return;
    final vaultName = answer.name;
    final secret = answer.password;
    final scope = widget.constructionScope;
    try {
      await widget.engine.addDocumentVault(
        name: vaultName,
        document: picked,
        password: secret,
      );
      // The screens open the new vault with the others.
      await session.load();
      messenger?.showSnackBar(
        TomSnackBar(
          tomId: 'settings.vaults.fileVaultAddedMessage',
          scope: scope,
          params: {'file': picked.name, 'vault': vaultName},
        ),
      );
    } on TomSecretsAdminException catch (e) {
      // The engine's refusal, worded by tom_secrets_ui under its mount.
      messenger?.showSnackBar(
        TomSnackBar(
          scope: scope,
          content: Text(tomSecretsUiText(tomSecretsDescribeAdminError(e))),
        ),
      );
    } on TomSecretsDocumentException catch (e) {
      // The phone's own text, or the platform's words (data) as a literal.
      messenger?.showSnackBar(
        TomSnackBar(
          scope: scope,
          content: Text(scope.runInScope(() => tomSecretsText(e.text))),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  /// A choice of [key]: the tile [tileId] titles it, the select [selectId]
  /// (its hint read with [selectParams]) offers [options], each shown as
  /// [option] answers.
  Widget _choice({
    required String tileId,
    required String selectId,
    required String key,
    required int value,
    required List<int> options,
    required _Option Function(int) option,
    required Map<String, Object?> selectParams,
  }) => TomSecretsSetting(
    id: key,
    // Padded so stacked dropdowns stand the spacing scale apart (tsm_ux6).
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xs),
      child: TomListTile(
        tomId: tileId,
        trailing: TomDropdownButton<int>(
          tomId: selectId,
          params: selectParams,
          key: Key('tsm-mobile-setting-$key'),
          value: options.contains(value) ? value : null,
          items: [
            for (final o in options)
              if (option(o) case (final id, final params))
                TomDropdownMenuItem(
                  tomId: id,
                  value: o,
                  child: TomText(tomId: id, params: params),
                ),
          ],
          onChanged: (v) {
            if (v != null) unawaited(_set(key, v));
          },
        ),
      ),
    ),
  );

  /// The option of [minutes] minutes.
  static _Option _minutes(int minutes) =>
      (tomSecretsId('settings.refresh.minutesOption'), {'minutes': minutes});

  /// The option of [seconds] seconds: at once, in seconds, in minutes.
  static _Option _seconds(int seconds) => switch (seconds) {
    0 => (tomSecretsId('settings.refresh.atOnceOption'), const {}),
    < 60 => (
      tomSecretsId('settings.refresh.secondsOption'),
      {'seconds': seconds},
    ),
    _ => (
      tomSecretsId('settings.refresh.minutesOption'),
      {'minutes': seconds ~/ 60},
    ),
  };

  /// The parameters of a seconds select's hint (the value it holds).
  static Map<String, Object?> _secondsHint(int seconds) => {
    'seconds': seconds,
    'minutes': seconds >= 60 ? seconds ~/ 60 : null,
  };

  Future<void> _forget(Future<void> Function() forget) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'settings.device.forgetDialog',
        content: TomText(tomId: 'settings.device.forgetQuestionText'),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _actions.trigger(
              'common.cancelButton',
              () => Navigator.of(context).pop(false),
            ),
          ),
          TomFilledButton(
            tomId: 'settings.device.forgetConfirmButton',
            onPressed: _actions.trigger(
              'settings.device.forgetConfirmButton',
              () => Navigator.of(context).pop(true),
            ),
          ),
        ],
      ),
    );
    if (sure == true) await forget();
  }

  @override
  Widget buildContent(BuildContext context) {
    final os = context.watch<TomSecretsOsUnlock>();
    // The OS unlock's name, a text of tom_secrets_ui, is a parameter of the
    // phone's sentences.
    final method = tomSecretsUiText(os.label);
    final list = ListView(
      key: const Key('tsm-mobile-settings'),
      children: [
        // tom_secrets_ui's widgets, constructed in its mount (`ui`).
        tomSecretsUiScope.runInScope(
          () => TomSecretsSettingsSearchHeader(
            guide: tomSecretsMobileUserGuide,
            openUrl: context.read<TomSecretsHost>().openUrl,
          ),
        ),
        // This app: its language (tsm_i18n12), switched at once; none
        // where no language is installed (the screen shown alone).
        // tom_secrets_ui's picker, constructed in its mount (`ui`).
        if (TomSecretsLanguage.current != null) ...[
          TomSecretsSetting(
            id: 'language',
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: TomSecretsSpacing.l,
                vertical: TomSecretsSpacing.s,
              ),
              child: tomSecretsUiScope.runInScope(TomSecretsLanguagePicker.new),
            ),
          ),
          const Divider(),
        ],
        // The setup assistant, read-only on the phone: copying only
        // (tsm_next11b); tom_secrets_ui's, constructed in its mount.
        TomSecretsSetting(
          id: 'setup-assistant',
          child: TomListTile(
            tomId: 'settings.help.setupAssistantTile',
            key: const Key('tsm-mobile-setup-assistant'),
            leading: const Icon(Icons.assistant_rounded),
            onTap: _actions.trigger(
              'settings.help.setupAssistantTile',
              () => tomSecretsUiScope.runInScope(
                () => showTomSecretsSetupAssistant(
                  context,
                  readOnly: true,
                  canOpenScreens: false,
                ),
              ),
            ),
          ),
        ),
        const Divider(),
        TomSecretsSetting(
          id: 'biometric',
          child: TomSwitchListTile(
            tomId: 'settings.unlock.biometricSwitch',
            params: {'method': method},
            key: const Key('tsm-mobile-setting-biometric'),
            subtitle: TomText(
              tomId: 'settings.unlock.biometricWarningText',
              params: {
                'method': method,
                'offered': os.offered,
                'gateOnly': os.gateOnly,
              },
              key: const Key('tsm-mobile-setting-biometric-warning'),
            ),
            value: os.offered && _settings.biometric,
            onChanged: !os.offered || os.busy
                ? null
                : (on) async {
                    await _settings.setBiometric(on);
                    await os.setSaved(on);
                    if (mounted) setState(() {});
                  },
          ),
        ),
        if (os.message case final m?)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.l),
            child: Text(tomSecretsUiText(m)),
          ),
        const Divider(),
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal: TomSecretsSpacing.l,
            vertical: TomSecretsSpacing.xs,
          ),
          child: tomSecretsUiScope.runInScope(
            TomSecretsRefreshWhileOpenField.new,
          ),
        ),
        _choice(
          tileId: tomSecretsId('settings.refresh.backgroundTile'),
          selectId: tomSecretsId('settings.refresh.backgroundSelect'),
          key: TomSecretsMobileKeys.refreshMinutes,
          value: _settings.refreshMinutes,
          options: const [5, 15, 30, 60],
          option: _minutes,
          selectParams: {'minutes': _settings.refreshMinutes},
        ),
        _choice(
          tileId: tomSecretsId('settings.refresh.lockTile'),
          selectId: tomSecretsId('settings.refresh.lockSelect'),
          key: TomSecretsMobileKeys.lockSeconds,
          value: _settings.lockSeconds,
          options: const [0, 30, 60, 300],
          option: _seconds,
          selectParams: _secondsHint(_settings.lockSeconds),
        ),
        _choice(
          tileId: tomSecretsId('settings.refresh.clipboardTile'),
          selectId: tomSecretsId('settings.refresh.clipboardSelect'),
          key: TomSecretsMobileKeys.clipboardSeconds,
          value: _settings.clipboardSeconds,
          options: const [15, 30, 60, 120],
          option: _seconds,
          selectParams: _secondsHint(_settings.clipboardSeconds),
        ),
        const Divider(),
        if (widget.onHealth case final open?)
          TomSecretsSetting(
            id: 'health',
            child: TomListTile(
              tomId: 'settings.passwords.healthTile',
              key: const Key('tsm-mobile-health'),
              leading: const Icon(Icons.health_and_safety_outlined),
              onTap: _actions.trigger('settings.passwords.healthTile', open),
            ),
          ),
        TomSecretsSetting(
          id: 'breach-check',
          child: TomSwitchListTile(
            tomId: 'settings.passwords.breachCheckSwitch',
            key: const Key('tsm-mobile-breach-check'),
            value: context.watch<TomSecretsHealth>().breachEnabled,
            onChanged: (on) =>
                context.read<TomSecretsHealth>().setBreachEnabled(on),
          ),
        ),
        const Divider(),
        TomSecretsSetting(
          id: 'shares',
          child: TomListTile(
            tomId: 'settings.passwords.sharesTile',
            key: const Key('tsm-mobile-shares'),
            leading: const Icon(Icons.move_to_inbox_outlined),
            onTap: _actions.trigger(
              'settings.passwords.sharesTile',
              () => tomSecretsOpenMobileShares(context),
            ),
          ),
        ),
        if (widget.autofill != null && _autofillOn != null) ...[
          const Divider(),
          TomSecretsSetting(
            id: 'autofill',
            child: TomListTile(
              tomId: 'settings.passwords.autofillTile',
              params: {'on': _autofillOn!},
              key: const Key('tsm-mobile-autofill'),
              leading: const Icon(Icons.password_rounded),
              trailing: _autofillOn!
                  ? const Icon(Icons.check_circle_outline_rounded)
                  : TomTextButton(
                      tomId: 'settings.passwords.autofillOnButton',
                      key: const Key('tsm-mobile-autofill-on'),
                      onPressed: _actions.trigger(
                        'settings.passwords.autofillOnButton',
                        () async {
                          await widget.autofill!.openSettings();
                          await _readAutofill();
                        },
                      ),
                    ),
            ),
          ),
          TomSecretsSetting(
            id: 'passkey-rule',
            child: TomListTile(
              tomId: 'settings.passwords.passkeyRuleTile',
              key: const Key('tsm-mobile-passkey-rule'),
              dense: true,
              leading: const Icon(Icons.key_rounded),
            ),
          ),
        ],
        const Divider(),
        TomSecretsSetting(
          id: 'vaults',
          child: ListTile(
            title: TomText(
              tomId: 'settings.vaults.vaultsText',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ),
        for (final MapEntry(key: name, value: locator)
            in widget.engine.locators.entries)
          TomSecretsSetting(
            id: 'vaults',
            child: ListTile(
              key: Key('tsm-mobile-vault-locator-$name'),
              dense: true,
              leading: Icon(
                locator.startsWith('file:')
                    ? Icons.description_outlined
                    : Icons.cloud_outlined,
              ),
              // The vault's name, data.
              title: Text(name),
              subtitle: TomText(
                tomId: 'settings.vaults.locatorText',
                params: {
                  'locator': locator,
                  'unreachable':
                      context
                          .watch<TomSecretsServiceConnection>()
                          .stores[name]
                          ?.state ==
                      'unavailable',
                },
              ),
            ),
          ),
        if (widget.engine.documents != null)
          TomSecretsSetting(
            id: 'add-file-vault',
            child: TomListTile(
              tomId: 'settings.vaults.addFileVaultTile',
              key: const Key('tsm-mobile-add-file-vault'),
              leading: const Icon(Icons.note_add_outlined),
              onTap: _actions.trigger(
                'settings.vaults.addFileVaultTile',
                _addFileVault,
              ),
            ),
          ),
        TomSecretsSetting(
          id: 'show-product',
          child: TomSwitchListTile(
            tomId: 'settings.vaults.showProductSwitch',
            key: const Key('tsm-mobile-show-product'),
            value: context.watch<TomSecretsSession>().showProductGroups,
            onChanged: (on) =>
                context.read<TomSecretsSession>().showProductGroups = on,
          ),
        ),
        const Divider(),
        TomSecretsSetting(
          id: 'device',
          child: TomListTile(
            tomId: 'settings.device.deviceTile',
            params: {
              'device': widget.engine.device,
              'primary': widget.engine.primaryLocator,
            },
          ),
        ),
        // Its key for its slot in the vaults with per-device keys, which a
        // desktop sets by hand when the phone's record has none.
        TomSecretsSetting(
          id: 'device-key',
          // tom_secrets_ui's tile, constructed in its mount (`ui`).
          child: tomSecretsUiScope.runInScope(TomSecretsDeviceKeyTile.new),
        ),
        TomSecretsSetting(
          id: 'kept',
          child: TomListTile(tomId: 'settings.device.keptTile'),
        ),
        if (widget.onForget case final forget?)
          TomSecretsSetting(
            id: 'forget',
            child: TomListTile(
              tomId: 'settings.device.forgetTile',
              key: const Key('tsm-mobile-forget'),
              leading: const Icon(Icons.restart_alt_rounded),
              onTap: _actions.trigger(
                'settings.device.forgetTile',
                () => _forget(forget),
              ),
            ),
          ),
        const Divider(),
        // The quick-unlock PIN, held in the engine's memory (part-app,
        // Unlocking).
        Padding(
          padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.l),
          child: tomSecretsUiScope.runInScope(
            () => TomSecretsUnlockSettings(showBiometric: false),
          ),
        ),
      ],
    );
    return Column(
      children: [
        tomSecretsUiScope.runInScope(
          () => TomSecretsSettingsSearchField(search: _search),
        ),
        Expanded(
          child: TomSecretsSettingsScope(search: _search, child: list),
        ),
      ],
    );
  }
}

/// The name and password of a file added as a vault.
class _AddFileVaultDialog extends TomStatefulWidget {
  _AddFileVaultDialog({required this.fileName, required this.suggestedName});

  final String fileName;
  final String suggestedName;

  @override
  State<_AddFileVaultDialog> createState() => _AddFileVaultDialogState();
}

class _AddFileVaultDialogState extends TomState<_AddFileVaultDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _name = TextEditingController(text: widget.suggestedName);
  final _password = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    // tom_secrets_ui's field takes its label as a String: the phone's
    // element read here, in the phone's scope.
    final passwordLabel = TomCtr.text(
      TomCtr.resolvePath('settings.fileVault.passwordField', TomScope.current),
      'label',
    );
    return TomAlertDialog(
      tomId: 'settings.fileVault.addDialog',
      params: {'file': widget.fileName},
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TomTextField(
            tomId: 'settings.fileVault.nameField',
            key: const Key('tsm-mobile-file-vault-name'),
            controller: _name,
          ),
          // Clear of the next field's floating label.
          SizedBox(height: TomSecretsSpacing.m),
          // tom_secrets_ui's field, constructed in its mount (`ui`), under
          // the phone element's grade.
          tomSecretsGraded(
            'settings.fileVault.passwordField',
            context,
            () => tomSecretsUiScope.runInScope(
              () => TomSecretsPasswordInput(
                fieldKey: const Key('tsm-mobile-file-vault-password'),
                controller: _password,
                decoration: InputDecoration(labelText: passwordLabel),
              ),
            ),
          ),
        ],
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
          tomId: 'settings.fileVault.addButton',
          key: const Key('tsm-mobile-file-vault-add'),
          onPressed: _actions.trigger(
            'settings.fileVault.addButton',
            () => Navigator.of(
              context,
            ).pop((name: _name.text.trim(), password: _password.text)),
          ),
        ),
      ],
    );
  }
}

/// **[C]** Opens the phone's Shares page (part-sharing): the Shares section
/// of the desktop, "Import a share…" and the inbox; a phone receives shares
/// only (BP-32). The page reads its title under [scope], by default the
/// scope of the Tom widget above [context] (the phone's).
Future<void> tomSecretsOpenMobileShares(
  BuildContext context, {
  TomScope? scope,
}) => Navigator.of(context).push(
  TomPageRoute<void>(
    scope: scope ?? tomSecretsScopeOf(context),
    builder: (_) => Scaffold(
      key: const Key('tsm-mobile-shares-page'),
      appBar: AppBar(title: TomText(tomId: 'settings.shares.titleText')),
      body: ListView(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        // tom_secrets_ui's section, constructed in its mount (`ui`).
        children: [tomSecretsUiScope.runInScope(TomSecretsSharesSection.new)],
      ),
    ),
  ),
);
