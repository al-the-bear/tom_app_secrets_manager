// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The approval prompt (part-app, Screens › Approval prompt; protocol.md
/// 7.2): which host asks, who is asking there (the executable or the
/// interpreter with its script, its folder and parent, as that host's
/// service measured them), which secrets (by reference and resolved entry),
/// and the choices once, always, always for this folder, or never, with the
/// scope (this reference, the store, everything) and the pin (DP-17).
///
/// An ssh-agent signature (protocol.md 7.6) shows the key, the destination
/// host and what the signature is for; a lasting answer may hold only for
/// that host. A confirmation (a forwarded agent, or a key or vault that asks
/// for it) is answered for this signature only.
///
/// A helper's pick prompt (git's credential helper, protocol.md 5.5) lists
/// the logins of the host for the user to pick one: once, or always (the
/// pick remembered as a grant), or never (nothing given).
///
/// A browser prompt (the browser extension's first lookup that no grant
/// covers, protocol.md 5.5, DP-44) lists the page's logins: once (for ten
/// minutes), always (for this browser only, the scope these logins, their
/// vaults or all, preset to all) or never. **[C]** The same prompt asks for
/// a page's passkeys (protocol.md 5.8).
///
/// **[C]** A new passkey (protocol.md 5.8): a site creates a passkey
/// through the browser extension; "Save in Tom Secrets Manager" makes it
/// and keeps it in the site's login, "Not now" lets the browser offer its
/// own.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsDevelopmentRelaxation;

import '../state/clients.dart' show tomSecretsTsmGetChain;
import '../state/text_ref.dart';
import '../state/service_connection.dart';
import '../widgets/actions.dart';
import '../widgets/development_checks.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'realms_view.dart' show TomSecretsRealmLabel;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Shows the prompt [approvalId] as a dialog on top; it closes itself when
/// the prompt is answered elsewhere or ends.
Future<void> tomSecretsShowApprovalPrompt(
  BuildContext context,
  String approvalId,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return TomDialogs.showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeNotifierProvider.value(
      value: connection,
      child: TomSecretsApprovalPromptDialog(approvalId: approvalId),
    ),
  );
}

/// The dialog of one prompt.
class TomSecretsApprovalPromptDialog extends TomStatefulWidget {
  /// The dialog of [approvalId].
  TomSecretsApprovalPromptDialog({super.key, required this.approvalId});

  /// The prompt.
  final String approvalId;

  @override
  State<TomSecretsApprovalPromptDialog> createState() => _PromptState();
}

class _PromptState extends TomState<TomSecretsApprovalPromptDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  String _decision = 'once';
  String _secret = 'ref';
  String _pin = 'hash';
  TextEditingController? _folder;
  bool _sshHost = true;
  bool _withParent = false;
  // Preselected: a program a systemd unit started keeps its grant only
  // inside that unit (protocol.md 7.3); unticking is allowed.
  bool _unit = true;
  bool _podImage = true;
  bool _podProgram = false;
  bool _podSigner = false;
  String? _picked;
  // The vault a new passkey goes into, when no vault holds its site.
  String? _vault;
  bool _sending = false;
  TomSecretsAdminException? _error;
  bool _closing = false;
  bool _browserDefaults = false;
  bool _developmentDefaults = false;

  @override
  void dispose() {
    _folder?.dispose();
    super.dispose();
  }

  /// Closes this dialog once: after an answer, or when the prompt ended
  /// elsewhere. A dialog still shown while it closes may see its prompt end
  /// (the service's `approval_closed` follows the answer); a second pop
  /// then would take the route below it, the main window, and leave the
  /// window black (tsm_bug1). Only this dialog's own route is ever popped.
  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).removeRoute(route);
    }
  }

  Future<void> _answer(TomSecretsServiceConnection c) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    final prompt = c.prompt(widget.approvalId);
    final ssh = prompt?.ssh;
    final picking = prompt?.pick != null;
    final lasting =
        _decision != 'once' && !(prompt?.confirmOnly ?? false) && !picking;
    try {
      await c.approve(
        widget.approvalId,
        decision: _decision,
        secret: _secret,
        folder: _decision == 'folder' ? _folder!.text.trim() : null,
        pin: lasting ? _pin : null,
        sshHost: lasting && _sshHost && ssh?.hostKeyFingerprint != null,
        // A browser prompt's lasting answer names the browser by itself.
        withParent:
            lasting &&
            _withParent &&
            _decision != 'folder' &&
            !(prompt?.browser ?? false),
        pick: picking && _decision != 'never' ? _picked : null,
        unit: lasting && _unit && _decision != 'never' && prompt?.unit != null,
        podImage: _podImage,
        podProgram: _podProgram,
        podSigner: _podSigner && (prompt?.podSigner != null),
        store: (prompt?.passkeyNeedsVault ?? false) && _decision == 'once'
            ? _vault
            : null,
      );
      _close();
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e;
      });
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final prompt = c.prompt(widget.approvalId);
    if (prompt == null) {
      // Answered on another device, timed out or abandoned.
      if (!_closing) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _close());
      }
      return const SizedBox.shrink();
    }
    String text(String id, String key, [Map<String, Object?>? params]) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);
    _folder ??= TextEditingController(text: prompt.suggestedFolder);
    final ssh = prompt.ssh;
    final confirmOnly = prompt.confirmOnly;
    final pick = prompt.pick;
    // The service's own tsm names who receives the values; when it could
    // not, nothing lasting can be granted (protocol.md 7.3).
    final ownTsm = prompt.productTsm && !prompt.helper;
    final tsmUnbound = ownTsm && _tsmReceiver(prompt) == null;
    if ((confirmOnly || tsmUnbound) &&
        _decision != 'once' &&
        _decision != 'never') {
      _decision = 'once';
    }
    if (ownTsm && _decision == 'folder') _decision = 'once';
    if (pick != null) {
      if (_decision == 'folder') _decision = 'once';
      _picked ??= pick.firstOrNull?.entryId;
    }
    final browser = prompt.browser;
    final passkeyCreate = prompt.passkeyCreate;
    final generate = prompt.generate;
    // Windows' passkey dialog, asking through the passkey plugin.
    final windows = prompt.windowsPasskeyPlugin;
    if (browser && !_browserDefaults) {
      // DP-44: one grant per browser for its logins; the host is the
      // product's own executable, updated with it, so not pinned.
      _browserDefaults = true;
      _secret = 'all';
      _pin = 'off';
    }
    final development = prompt.development;
    if (development.isNotEmpty && !_developmentDefaults) {
      // Development secrets: the vault's relaxed checks preset the answer.
      _developmentDefaults = true;
      if (development.contains(TomSecretsDevelopmentRelaxation.pins)) {
        _pin = 'off';
      }
      if (development.contains(
            TomSecretsDevelopmentRelaxation.folderDecision,
          ) &&
          !ownTsm &&
          !confirmOnly &&
          pick == null &&
          !browser) {
        _decision = 'folder';
      }
    }
    // `exe-from` names an executable with its parent (not a script).
    // The service's own tsm is always granted for who receives the values.
    final canWithParent =
        prompt.parentExe != null && prompt.script == null && !prompt.productTsm;
    final theme = Theme.of(context);
    final label = theme.textTheme.labelMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    // A line of a section: its name (the `Text` element [nameId]) and its
    // value, data as the service measured it.
    Widget line(String nameId, String? value) => value == null || value.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 92,
                  child: TomText(tomId: nameId, style: label),
                ),
                Expanded(
                  child: SelectableText(
                    value,
                    style: TextStyle(
                      fontFamily: tomSecretsMonospace().fontFamily,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          );
    // An SSH signature's destination: its names, else its host key.
    final destination = ssh == null
        ? null
        : text(tomSecretsId('approval.ssh.destinationMessage'), 'text', {
            'names': ssh.hostNames,
            'hostKey': ssh.hostKeyFingerprint,
          });
    final actions = [
      TomTextButton(
        tomId: 'approval.decision.laterButton',
        key: const Key('tsm-approval-later'),
        onPressed: _sending
            ? null
            : _actions.trigger(
                'approval.decision.laterButton',
                () => Navigator.of(context).pop(),
              ),
      ),
      if (_decision == 'never')
        TomFilledButton(
          tomId: 'approval.decision.refuseButton',
          key: const Key('tsm-approval-answer'),
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
          ),
          onPressed: _sending
              ? null
              : _actions.trigger(
                  'approval.decision.refuseButton',
                  () => _answer(c),
                ),
        )
      else
        TomFilledButton(
          tomId: 'approval.decision.allowButton',
          key: const Key('tsm-approval-answer'),
          onPressed:
              _sending ||
                  (prompt.passkeyNeedsVault &&
                      _decision == 'once' &&
                      _vault == null)
              ? null
              : _actions.trigger(
                  'approval.decision.allowButton',
                  () => _answer(c),
                ),
        ),
    ];
    return TomAlertDialog(
      tomId: 'approval.promptDialog',
      key: const Key('tsm-approval-prompt'),
      titlePadding: EdgeInsets.fromLTRB(
        TomSecretsSpacing.lx,
        TomSecretsSpacing.l,
        TomSecretsSpacing.lx,
        TomSecretsSpacing.xs,
      ),
      title: Row(
        children: [
          Icon(Icons.how_to_reg_rounded, color: theme.colorScheme.primary),
          SizedBox(width: TomSecretsSpacing.s),
          Expanded(child: _title(prompt, theme.textTheme.titleMedium)),
          // [D] The realm that asks, on a device with several (protocol.md
          // 6.15).
          if (context.read<TomSecretsServiceConnection>().hasRealms) ...[
            TomSecretsRealmLabel(
              prompt.realm ??
                  context.read<TomSecretsServiceConnection>().defaultRealmName,
            ),
            SizedBox(width: TomSecretsSpacing.xs),
          ],
          TomSecretsChip(
            prompt.host,
            colour: tomSecretsVaultColour(prompt.host),
            icon: Icons.computer_rounded,
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (prompt.linked)
                TomText(
                  tomId: 'approval.header.linkedText',
                  params: {'host': prompt.host},
                  key: const Key('tsm-approval-remote-host'),
                  style: label,
                ),
              TomSecretsSection(
                title: text(
                  tomSecretsId('approval.program.whoSection'),
                  'title',
                ),
                icon: Icons.terminal_rounded,
                children: [
                  // A program in a pod (a node service, protocol.md 6.29):
                  // the pod names it; its paths are its container's.
                  if (prompt.pod case final pod?) ...[
                    line(
                      tomSecretsId('approval.lines.podText'),
                      '${pod['namespace']}/${pod['pod']} '
                      '(${pod['container']})',
                    ),
                    line(
                      tomSecretsId('approval.lines.serviceAccountText'),
                      pod['serviceAccount'] as String?,
                    ),
                    line(
                      tomSecretsId('approval.lines.imageText'),
                      [
                        pod['image'],
                        pod['imageDigest'],
                      ].whereType<String>().join(' @ '),
                    ),
                  ],
                  // A program in a Docker container (a Docker host's
                  // service, protocol.md 6.34): its Compose service names
                  // it; its paths are its container's.
                  if (prompt.container case final c?) ...[
                    line(
                      tomSecretsId('approval.lines.composeServiceText'),
                      '${c['host']}/${c['project']}/${c['service']}',
                    ),
                    line(
                      tomSecretsId('approval.lines.containerText'),
                      c['name'] as String?,
                    ),
                    line(
                      tomSecretsId('approval.lines.imageText'),
                      [
                        c['image'],
                        c['imageDigest'],
                      ].whereType<String>().join(' @ '),
                    ),
                  ],
                  line(
                    prompt.script != null
                        ? tomSecretsId('approval.lines.interpreterText')
                        : tomSecretsId('approval.lines.executableText'),
                    prompt.script != null
                        ? (prompt.interpreter ?? prompt.exe)
                        : prompt.exe,
                  ),
                  line(
                    tomSecretsId('approval.lines.scriptText'),
                    prompt.script,
                  ),
                  line(
                    tomSecretsId('approval.lines.argumentsText'),
                    prompt.args.join(' '),
                  ),
                  line(tomSecretsId('approval.lines.folderText'), prompt.cwd),
                  line(
                    tomSecretsId('approval.lines.startsText'),
                    prompt.command,
                  ),
                  if (prompt.envProfile case final profile?) ...[
                    line(
                      tomSecretsId('approval.lines.profileText'),
                      profile.ref,
                    ),
                    line(
                      tomSecretsId('approval.lines.dimensionsText'),
                      profile.dims.entries
                          .map((e) => '${e.key}=${e.value}')
                          .join(', '),
                    ),
                  ],
                  line(
                    tomSecretsId('approval.lines.startedByText'),
                    prompt.parentExe,
                  ),
                  line(
                    tomSecretsId('approval.lines.whichRunsText'),
                    prompt.parentScript,
                  ),
                  line(
                    tomSecretsId('approval.lines.whichWasStartedByText'),
                    prompt.launcherExe,
                  ),
                  if (ownTsm &&
                      prompt.args.firstOrNull != 'run' &&
                      _tsmReceiver(prompt) != null)
                    line(
                      tomSecretsId('approval.lines.chainText'),
                      tomSecretsText(
                        tomSecretsTsmGetChain(
                          caller: _tsmReceiver(prompt)!,
                          launcher: prompt.launcherExe,
                        ),
                      ),
                    ),
                  line(
                    tomSecretsId('approval.lines.systemdUnitText'),
                    prompt.unit,
                  ),
                  // [D] Why the program says it reads (protocol.md 5.2):
                  // its own word, shown, never deciding.
                  if (generate == null)
                    KeyedSubtree(
                      key: const Key('tsm-approval-purpose'),
                      child: line(
                        tomSecretsId('approval.lines.purposeText'),
                        prompt.purpose,
                      ),
                    ),
                  // [D] A fingerprint request (protocol.md 5.12): the
                  // value stays in the service.
                  if (prompt.fingerprint case final f?)
                    TomText(
                      tomId: f.compare
                          ? tomSecretsId(
                              'approval.program.fingerprintCompareText',
                            )
                          : tomSecretsId('approval.program.fingerprintText'),
                      params: {'context': f.context},
                      key: const Key('tsm-approval-fingerprint'),
                      style: TextStyle(color: theme.colorScheme.tertiary),
                    ),
                  if (prompt.remote)
                    TomText(
                      tomId: 'approval.program.remoteText',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (development.isNotEmpty)
                    Text(
                      tomSecretsDevelopmentLine(development),
                      key: const Key('tsm-approval-development'),
                      style: TextStyle(color: theme.colorScheme.tertiary),
                    ),
                  // The asking device's security profile (protocol.md
                  // 6.12): a development profile is named.
                  if (prompt.profile != 'production')
                    TomText(
                      tomId: 'approval.program.profileText',
                      params: {'host': prompt.host, 'profile': prompt.profile},
                      key: const Key('tsm-approval-profile'),
                      style: TextStyle(color: theme.colorScheme.tertiary),
                    ),
                ],
              ),
              if (pick != null)
                TomSecretsSection(
                  key: const Key('tsm-approval-pick'),
                  title: text(
                    tomSecretsId('approval.pick.loginSection'),
                    'title',
                    {'url': prompt.url},
                  ),
                  icon: Icons.person_search_rounded,
                  children: [
                    RadioGroup<String>(
                      groupValue: _picked,
                      onChanged: (v) => setState(() => _picked = v),
                      child: Column(
                        children: [
                          for (final p in pick)
                            TomRadioListTile<String>(
                              tomId: 'approval.pick.loginRadio',
                              params: {
                                'title': p.title,
                                'userName': p.userName,
                                'url': p.matchedUrl,
                              },
                              key: Key('tsm-approval-pick-${p.entryId}'),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: p.entryId,
                            ),
                        ],
                      ),
                    ),
                  ],
                )
              else if (passkeyCreate != null)
                TomSecretsSection(
                  key: const Key('tsm-approval-passkey-create'),
                  title: text(
                    tomSecretsId('approval.passkey.newSection'),
                    'title',
                  ),
                  icon: Icons.key_rounded,
                  children: [
                    line(
                      tomSecretsId('approval.lines.siteText'),
                      passkeyCreate.rpId,
                    ),
                    line(
                      tomSecretsId('approval.lines.userText'),
                      passkeyCreate.userName,
                    ),
                    line(
                      tomSecretsId('approval.lines.pageText'),
                      passkeyCreate.url,
                    ),
                    line(
                      windows
                          ? tomSecretsId('approval.lines.startedByText')
                          : tomSecretsId('approval.lines.browserText'),
                      prompt.parentExe,
                    ),
                    if (passkeyCreate.home case final home?)
                      TomText(
                        tomId: 'approval.passkey.intoHomeText',
                        params: {'vault': home},
                        style: label,
                      )
                    else if (!prompt.passkeyNeedsVault)
                      TomText(
                        tomId: 'approval.passkey.newLoginText',
                        params: {'vault': passkeyCreate.vaults.firstOrNull},
                        style: label,
                      )
                    else
                      TomText(
                        tomId: 'approval.passkey.chooseVaultText',
                        style: label,
                      ),
                    if (prompt.passkeyNeedsVault)
                      RadioGroup<String>(
                        groupValue: _vault,
                        onChanged: (choice) => setState(() => _vault = choice),
                        child: Column(
                          key: const Key('tsm-approval-passkey-vaults'),
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (final v in passkeyCreate.vaults)
                              TomRadioListTile<String>(
                                tomId: 'approval.passkey.vaultRadio',
                                params: {'vault': v},
                                key: Key('tsm-approval-passkey-vault-$v'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                value: v,
                              ),
                          ],
                        ),
                      ),
                  ],
                )
              else if (generate != null)
                TomSecretsSection(
                  key: const Key('tsm-approval-generate'),
                  title: text(
                    generate.replace
                        ? tomSecretsId('approval.generate.replaceSection')
                        : tomSecretsId('approval.generate.newSection'),
                    'title',
                  ),
                  icon: Icons.auto_awesome_rounded,
                  children: [
                    line(
                      tomSecretsId('approval.lines.entryText'),
                      '${generate.store}/${generate.path}',
                    ),
                    line(
                      tomSecretsId('approval.lines.kindText'),
                      generate.kind,
                    ),
                    if (generate.dimensions.isNotEmpty)
                      line(
                        tomSecretsId('approval.lines.dimensionsText'),
                        [
                          for (final MapEntry(:key, :value)
                              in generate.dimensions.entries)
                            '$key:$value',
                        ].join(', '),
                      ),
                    line(
                      tomSecretsId('approval.lines.purposeText'),
                      generate.purpose,
                    ),
                    TomText(
                      tomId: 'approval.generate.noValueText',
                      key: const Key('tsm-approval-generate-note'),
                      style: label,
                    ),
                    if (generate.replace)
                      TomText(
                        tomId: 'approval.generate.replaceText',
                        key: const Key('tsm-approval-generate-replace'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                  ],
                )
              else if (browser)
                TomSecretsSection(
                  key: const Key('tsm-approval-browser'),
                  title: prompt.passkey
                      ? text(
                          tomSecretsId('approval.browser.passkeysSection'),
                          'title',
                          {'site': prompt.site},
                        )
                      : text(
                          tomSecretsId('approval.browser.loginsSection'),
                          'title',
                          {'site': prompt.site},
                        ),
                  icon: Icons.language_rounded,
                  children: [
                    line(tomSecretsId('approval.lines.pageText'), prompt.url),
                    line(
                      windows
                          ? tomSecretsId('approval.lines.startedByText')
                          : tomSecretsId('approval.lines.browserText'),
                      prompt.parentExe,
                    ),
                    line(
                      tomSecretsId('approval.lines.extensionText'),
                      prompt.browserExtension,
                    ),
                    for (final r in prompt.resolved)
                      line(
                        prompt.passkey
                            ? tomSecretsId('approval.lines.passkeyText')
                            : tomSecretsId('approval.lines.loginText'),
                        '${r.store}/${r.path}',
                      ),
                  ],
                )
              else if (ssh == null)
                TomSecretsSection(
                  title: text(
                    tomSecretsId('approval.secrets.whichSection'),
                    'title',
                  ),
                  icon: Icons.key_rounded,
                  children: [
                    // [D] A profile's variables are the references asked
                    // for (protocol.md 5.9).
                    if (prompt.envProfile case final profile?)
                      TomText(
                        tomId: 'approval.secrets.profileVariablesText',
                        key: const Key('tsm-approval-profile-variables'),
                        params: {'profile': profile.ref},
                      ),
                    for (final ref in prompt.refs)
                      line(tomSecretsId('approval.lines.referenceText'), ref),
                    for (final r in prompt.resolved)
                      line(
                        tomSecretsId('approval.lines.entryText'),
                        '${r.store}/${r.path} (${r.kind})',
                      ),
                  ],
                )
              else
                TomSecretsSection(
                  key: const Key('tsm-approval-ssh'),
                  title: text(tomSecretsId('approval.ssh.keySection'), 'title'),
                  icon: Icons.vpn_key_rounded,
                  children: [
                    line(
                      tomSecretsId('approval.lines.keyText'),
                      ssh.title ?? ssh.keyFingerprint,
                    ),
                    for (final r in prompt.resolved)
                      line(
                        tomSecretsId('approval.lines.entryText'),
                        '${r.store}/${r.path}',
                      ),
                    line(
                      tomSecretsId('approval.lines.fingerprintText'),
                      '${ssh.keyType} ${ssh.keyFingerprint}',
                    ),
                    line(
                      tomSecretsId('approval.lines.forHostText'),
                      destination,
                    ),
                    if (ssh.hostNames.isNotEmpty)
                      line(
                        tomSecretsId('approval.lines.hostKeyText'),
                        ssh.hostKeyFingerprint,
                      ),
                    line(
                      tomSecretsId('approval.lines.purposeText'),
                      switch (ssh.purpose) {
                        'userauth' => text(
                          tomSecretsId('approval.ssh.logInMessage'),
                          'text',
                        ),
                        'sshsig' when ssh.namespace == 'git' => text(
                          tomSecretsId('approval.ssh.signGitMessage'),
                          'text',
                        ),
                        'sshsig' => text(
                          tomSecretsId('approval.ssh.signMessage'),
                          'text',
                          {'namespace': ssh.namespace},
                        ),
                        _ => text(
                          tomSecretsId('approval.ssh.signMessage'),
                          'text',
                        ),
                      },
                    ),
                    if (ssh.forwarded)
                      TomText(
                        tomId: 'approval.ssh.forwardedText',
                        key: const Key('tsm-approval-ssh-forwarded'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                  ],
                ),
              TomSecretsSection(
                title: text(
                  tomSecretsId('approval.decision.answerSection'),
                  'title',
                ),
                icon: Icons.rule_rounded,
                children: [
                  Wrap(
                    spacing: TomSecretsSpacing.s,
                    runSpacing: TomSecretsSpacing.s,
                    children: [
                      for (final (value, id)
                          in generate != null
                              ? [
                                  (
                                    'once',
                                    generate.replace
                                        ? tomSecretsId(
                                            'approval.decision.replaceChip',
                                          )
                                        : tomSecretsId(
                                            'approval.decision.createChip',
                                          ),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId(
                                      'approval.decision.refuseItChip',
                                    ),
                                  ),
                                ]
                              : passkeyCreate != null
                              ? [
                                  (
                                    'once',
                                    tomSecretsId('approval.decision.saveChip'),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId(
                                      'approval.decision.notNowChip',
                                    ),
                                  ),
                                ]
                              : browser && windows
                              ? [
                                  (
                                    'once',
                                    tomSecretsId(
                                      'approval.decision.thisTimeChip',
                                    ),
                                  ),
                                  (
                                    'always',
                                    tomSecretsId(
                                      'approval.decision.alwaysChip',
                                    ),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId('approval.decision.neverChip'),
                                  ),
                                ]
                              : browser
                              ? [
                                  (
                                    'once',
                                    tomSecretsId(
                                      'approval.decision.thisTimeChip',
                                    ),
                                  ),
                                  (
                                    'always',
                                    tomSecretsId(
                                      'approval.decision.alwaysBrowserChip',
                                    ),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId('approval.decision.neverChip'),
                                  ),
                                ]
                              : pick != null
                              ? [
                                  (
                                    'once',
                                    tomSecretsId(
                                      'approval.decision.thisTimeChip',
                                    ),
                                  ),
                                  (
                                    'always',
                                    tomSecretsId(
                                      'approval.decision.alwaysLoginChip',
                                    ),
                                  ),
                                  (
                                    'confirm',
                                    tomSecretsId(
                                      'approval.decision.confirmEachUseChip',
                                    ),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId('approval.decision.noneChip'),
                                  ),
                                ]
                              : confirmOnly
                              ? ssh != null
                                    ? [
                                        (
                                          'once',
                                          tomSecretsId(
                                            'approval.decision.allowSignatureChip',
                                          ),
                                        ),
                                        (
                                          'never',
                                          tomSecretsId(
                                            'approval.decision.refuseItChip',
                                          ),
                                        ),
                                      ]
                                    : [
                                        (
                                          'once',
                                          tomSecretsId(
                                            'approval.decision.allowUseChip',
                                          ),
                                        ),
                                        (
                                          'never',
                                          tomSecretsId(
                                            'approval.decision.refuseItChip',
                                          ),
                                        ),
                                      ]
                              : tsmUnbound
                              ? [
                                  (
                                    'once',
                                    tomSecretsId('approval.decision.onceChip'),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId('approval.decision.neverChip'),
                                  ),
                                ]
                              : ownTsm
                              ? [
                                  (
                                    'once',
                                    tomSecretsId('approval.decision.onceChip'),
                                  ),
                                  (
                                    'always',
                                    tomSecretsId(
                                      'approval.decision.alwaysChip',
                                    ),
                                  ),
                                  (
                                    'confirm',
                                    tomSecretsId(
                                      'approval.decision.confirmEachUseChip',
                                    ),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId('approval.decision.neverChip'),
                                  ),
                                ]
                              : [
                                  (
                                    'once',
                                    tomSecretsId('approval.decision.onceChip'),
                                  ),
                                  (
                                    'always',
                                    tomSecretsId(
                                      'approval.decision.alwaysChip',
                                    ),
                                  ),
                                  (
                                    'confirm',
                                    tomSecretsId(
                                      'approval.decision.confirmEachUseChip',
                                    ),
                                  ),
                                  (
                                    'folder',
                                    tomSecretsId(
                                      'approval.decision.folderChip',
                                    ),
                                  ),
                                  (
                                    'never',
                                    tomSecretsId('approval.decision.neverChip'),
                                  ),
                                ])
                        TomChoiceChip(
                          tomId: id,
                          key: Key('tsm-approval-decision-$value'),
                          selected: _decision == value,
                          onSelected: (_) => setState(() => _decision = value),
                        ),
                    ],
                  ),
                  if (_decision == 'folder')
                    TomTextField(
                      tomId: 'approval.decision.folderField',
                      key: const Key('tsm-approval-folder'),
                      controller: _folder,
                      decoration: const InputDecoration(isDense: true),
                    ),
                  if (confirmOnly && passkeyCreate == null && generate == null)
                    ssh == null
                        ? TomText(
                            tomId: 'approval.notes.confirmSecretText',
                            key: const Key('tsm-approval-confirm-only'),
                            style: label,
                          )
                        : ssh.forwarded
                        ? TomText(
                            tomId: 'approval.notes.confirmForwardedText',
                            key: const Key('tsm-approval-confirm-only'),
                            style: label,
                          )
                        : TomText(
                            tomId: 'approval.notes.confirmKeyText',
                            key: const Key('tsm-approval-confirm-only'),
                            style: label,
                          ),
                  if (browser && _decision == 'once')
                    windows
                        ? TomText(
                            tomId: 'approval.notes.windowsOnceText',
                            key: const Key('tsm-approval-browser-once'),
                            style: label,
                          )
                        : prompt.passkey
                        ? TomText(
                            tomId: 'approval.notes.passkeysOnceText',
                            key: const Key('tsm-approval-browser-once'),
                            style: label,
                          )
                        : TomText(
                            tomId: 'approval.notes.loginsOnceText',
                            key: const Key('tsm-approval-browser-once'),
                            style: label,
                          ),
                  if (browser && _decision != 'once')
                    windows
                        ? TomText(
                            tomId: 'approval.notes.windowsLastingText',
                            key: const Key('tsm-approval-browser-lasting'),
                            style: label,
                          )
                        : TomText(
                            tomId: 'approval.notes.browserLastingText',
                            params: {'browser': prompt.parentExe},
                            key: const Key('tsm-approval-browser-lasting'),
                            style: label,
                          ),
                  if (pick != null && _decision == 'always')
                    TomText(
                      tomId: 'approval.notes.pickAlwaysText',
                      key: const Key('tsm-approval-pick-always'),
                      style: label,
                    ),
                  if (_decision == 'confirm')
                    pick != null
                        ? TomText(
                            tomId: 'approval.notes.pickConfirmEachUseText',
                            key: const Key('tsm-approval-confirm-each-use'),
                            style: label,
                          )
                        : TomText(
                            tomId: 'approval.notes.confirmEachUseText',
                            key: const Key('tsm-approval-confirm-each-use'),
                            style: label,
                          ),
                  if (ownTsm &&
                      (tsmUnbound ||
                          _decision != 'once' && _decision != 'never'))
                    _tsmScope(
                      prompt,
                      key: const Key('tsm-approval-tsm-scope'),
                      style: label,
                    ),
                  if (prompt.helper &&
                      prompt.launcherExe != null &&
                      _decision != 'once' &&
                      _decision != 'never')
                    TomText(
                      tomId: 'approval.notes.helperChainText',
                      params: {
                        'program': prompt.parentExe,
                        'launcher': prompt.launcherExe,
                      },
                      key: const Key('tsm-approval-chain'),
                      style: label,
                    ),
                  if (_decision != 'once' && !confirmOnly && pick == null) ...[
                    SizedBox(height: TomSecretsSpacing.s),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TomText(
                          tomId: 'approval.decision.coversText',
                          style: label,
                        ),
                        TomSegmentedButton<String>(
                          tomId: 'approval.decision.coversSelect',
                          key: const Key('tsm-approval-secret'),
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: browser
                              ? [
                                  ButtonSegment(
                                    value: 'ref',
                                    label: TomText(
                                      tomId: tomSecretsId(
                                        'approval.decision.theseLoginsOption',
                                      ),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: 'store',
                                    label: TomText(
                                      tomId: tomSecretsId(
                                        'approval.decision.theirVaultsOption',
                                      ),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: 'all',
                                    label: TomText(
                                      tomId: tomSecretsId(
                                        'approval.decision.allLoginsOption',
                                      ),
                                    ),
                                  ),
                                ]
                              : ssh == null
                              ? [
                                  ButtonSegment(
                                    value: 'ref',
                                    label: TomText(
                                      tomId: tomSecretsId(
                                        'approval.decision.thisReferenceOption',
                                      ),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: 'store',
                                    label: TomText(
                                      tomId: 'approval.decision.storeOption',
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: 'all',
                                    label: TomText(
                                      tomId: 'approval.decision.allOption',
                                    ),
                                  ),
                                ]
                              : [
                                  ButtonSegment(
                                    value: 'ref',
                                    label: TomText(
                                      tomId: 'approval.decision.thisKeyOption',
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: 'store',
                                    label: TomText(
                                      tomId: tomSecretsId(
                                        'approval.decision.vaultKeysOption',
                                      ),
                                    ),
                                  ),
                                  ButtonSegment(
                                    value: 'all',
                                    label: TomText(
                                      tomId: 'approval.decision.allKeysOption',
                                    ),
                                  ),
                                ],
                          selected: {_secret},
                          onSelectionChanged: (s) =>
                              setState(() => _secret = s.single),
                        ),
                      ],
                    ),
                    if (ssh?.hostKeyFingerprint != null)
                      TomCheckboxListTile(
                        tomId: 'approval.decision.sshHostCheckbox',
                        params: {'destination': destination},
                        key: const Key('tsm-approval-ssh-host'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _sshHost,
                        onChanged: (v) => setState(() => _sshHost = v == true),
                      ),
                    if (canWithParent && _decision != 'folder' && !browser)
                      TomCheckboxListTile(
                        tomId: 'approval.decision.withParentCheckbox',
                        params: {'program': prompt.parentExe},
                        key: const Key('tsm-approval-with-parent'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _withParent,
                        onChanged: (v) =>
                            setState(() => _withParent = v == true),
                      ),
                    if (prompt.unit != null && _decision != 'never')
                      TomCheckboxListTile(
                        tomId: 'approval.decision.unitCheckbox',
                        params: {'unit': prompt.unit},
                        key: const Key('tsm-approval-unit'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _unit,
                        onChanged: (v) => setState(() => _unit = v == true),
                      ),
                    if (prompt.workload case final pod?
                        when _decision != 'never') ...[
                      // [D] The image is signed (protocol.md 6.31): any image
                      // that signer signs, not this digest.
                      if (prompt.podSigner case final signer?)
                        TomCheckboxListTile(
                          tomId: 'approval.decision.podSignerCheckbox',
                          params: {'signer': signer.split('|').first},
                          key: const Key('tsm-approval-pod-signer'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _podSigner,
                          onChanged: (v) =>
                              setState(() => _podSigner = v == true),
                        ),
                      if (pod['imageDigest'] case final String digest)
                        TomCheckboxListTile(
                          tomId: 'approval.decision.podImageCheckbox',
                          params: {'digest': _shortDigest(digest)},
                          key: const Key('tsm-approval-pod-image'),
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          value: _podImage,
                          onChanged: (v) =>
                              setState(() => _podImage = v == true),
                        ),
                      TomCheckboxListTile(
                        tomId: 'approval.decision.podProgramCheckbox',
                        key: const Key('tsm-approval-pod-program'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _podProgram,
                        onChanged: (v) =>
                            setState(() => _podProgram = v == true),
                      ),
                    ],
                    // A pod's or container's grant pins its image, not a
                    // file of the host.
                    if (prompt.workload == null)
                      TomCheckboxListTile(
                        tomId: 'approval.decision.pinCheckbox',
                        key: const Key('tsm-approval-pin'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _pin == 'hash',
                        onChanged: (v) =>
                            setState(() => _pin = v == true ? 'hash' : 'off'),
                      ),
                    // [D] A signed program (protocol.md 7.3): any build its
                    // signer signs, in place of this file's hash.
                    if (prompt.workload == null && prompt.signer != null)
                      TomCheckboxListTile(
                        tomId: 'approval.decision.signerCheckbox',
                        key: const Key('tsm-approval-signer'),
                        params: {'signer': prompt.signer!['label']},
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _pin == 'signer',
                        onChanged: (v) => setState(
                          () => _pin = v == true ? 'signer' : 'hash',
                        ),
                      ),
                    if (prompt.wantClientToken && _decision == 'always')
                      TomText(
                        tomId: 'approval.notes.clientTokenText',
                        style: label,
                      ),
                  ],
                  if (prompt.approvalCode != null)
                    TomText(
                      tomId: 'approval.notes.approvalCodeText',
                      params: {'code': prompt.approvalCode},
                      style: label,
                    ),
                ],
              ),
              if (_error case final error?)
                TomSecretsErrorText(
                  error.kind == 'not_found'
                      ? text(tomSecretsId('approval.endedMessage'), 'text')
                      : tomSecretsText(tomSecretsDescribeAdminError(error)),
                ),
            ],
          ),
        ),
      ),
      actions: actions,
    );
  }
}

/// The prompt's title: what is asked, and, for a request of another
/// machine (answered over the approval link), that machine first.
/// Constructed in a widget's `buildContent`.
Widget _title(TomSecretsApprovalPrompt prompt, TextStyle? style) {
  const key = Key('tsm-approval-title');
  final host = prompt.linked ? prompt.host : null;
  if (prompt.passkeyCreate case final create?) {
    return TomText(
      tomId: 'approval.header.savePasskeyText',
      params: {'host': host, 'site': create.rpId},
      key: key,
      style: style,
    );
  }
  if (prompt.generate case final g?) {
    return TomText(
      tomId: g.replace
          ? tomSecretsId('approval.header.replaceGeneratedText')
          : tomSecretsId('approval.header.generateText'),
      params: {'host': host, 'entry': '${g.store}/${g.path}'},
      key: key,
      style: style,
    );
  }
  final params = {'host': host};
  if (prompt.browser && prompt.windowsPasskeyPlugin) {
    return TomText(
      tomId: 'approval.header.windowsPasskeysText',
      params: params,
      key: key,
      style: style,
    );
  }
  if (prompt.browser) {
    return prompt.passkey
        ? TomText(
            tomId: 'approval.header.extensionPasskeysText',
            params: params,
            key: key,
            style: style,
          )
        : TomText(
            tomId: 'approval.header.extensionLoginsText',
            params: params,
            key: key,
            style: style,
          );
  }
  if (prompt.pick != null) {
    return TomText(
      tomId: 'approval.header.toolLoginText',
      params: params,
      key: key,
      style: style,
    );
  }
  if (prompt.ssh != null) {
    return prompt.confirmOnly
        ? TomText(
            tomId: 'approval.header.confirmSshText',
            params: params,
            key: key,
            style: style,
          )
        : TomText(
            tomId: 'approval.header.useSshText',
            params: params,
            key: key,
            style: style,
          );
  }
  // A value request: the secret it names.
  return TomText(
    tomId: 'approval.header.secretsText',
    params: {
      'host': host,
      'first': prompt.refs.firstOrNull,
      'more': prompt.refs.length > 1 ? prompt.refs.length - 1 : null,
    },
    key: key,
    style: style,
  );
}

/// The program the service's own `tsm` hands the values to: the command
/// `tsm run` starts, or the caller of `tsm get`; null when it was not named.
String? _tsmReceiver(TomSecretsApprovalPrompt prompt) =>
    prompt.args.firstOrNull == 'run'
    ? prompt.command
    : prompt.parentScript ?? prompt.parentExe;

/// What a lasting grant of the service's own `tsm` holds for: the program
/// it hands the values to (protocol.md 7.3). Constructed in a widget's
/// `buildContent`.
Widget _tsmScope(
  TomSecretsApprovalPrompt prompt, {
  Key? key,
  TextStyle? style,
}) {
  final receiver = _tsmReceiver(prompt);
  final run = prompt.args.firstOrNull == 'run';
  if (receiver == null) {
    return run
        ? TomText(
            tomId: 'approval.reasons.runUnnamedText',
            key: key,
            style: style,
          )
        : TomText(
            tomId: 'approval.reasons.getUnnamedText',
            key: key,
            style: style,
          );
  }
  if (run) {
    return TomText(
      tomId: 'approval.notes.runHoldsText',
      params: {'folder': prompt.cwd, 'command': receiver},
      key: key,
      style: style,
    );
  }
  final launcher = prompt.launcherExe;
  return launcher == null
      ? TomText(
          tomId: 'approval.notes.getHoldsUnreadText',
          params: {'caller': receiver},
          key: key,
          style: style,
        )
      : TomText(
          tomId: 'approval.notes.getHoldsText',
          params: {'caller': receiver, 'launcher': launcher},
          key: key,
          style: style,
        );
}

/// `sha256:` and the first 12 hex digits of an image digest.
String _shortDigest(String digest) =>
    digest.length > 19 ? digest.substring(0, 19) : digest;
