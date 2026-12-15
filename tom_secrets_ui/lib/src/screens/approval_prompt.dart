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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import 'package:tom_secrets_core/tom_secrets_core.dart'
    show TomSecretsDevelopmentRelaxation;

import '../state/clients.dart' show tomSecretsTsmGetChain;
import '../state/service_connection.dart';
import '../widgets/development_checks.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// Shows the prompt [approvalId] as a dialog on top; it closes itself when
/// the prompt is answered elsewhere or ends.
Future<void> tomSecretsShowApprovalPrompt(
  BuildContext context,
  String approvalId,
) {
  final connection = context.read<TomSecretsServiceConnection>();
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => ChangeNotifierProvider.value(
      value: connection,
      child: TomSecretsApprovalPromptDialog(approvalId: approvalId),
    ),
  );
}

/// The dialog of one prompt.
class TomSecretsApprovalPromptDialog extends StatefulWidget {
  /// The dialog of [approvalId].
  const TomSecretsApprovalPromptDialog({super.key, required this.approvalId});

  /// The prompt.
  final String approvalId;

  @override
  State<TomSecretsApprovalPromptDialog> createState() => _PromptState();
}

class _PromptState extends State<TomSecretsApprovalPromptDialog> {
  String _decision = 'once';
  String _secret = 'ref';
  String _pin = 'hash';
  TextEditingController? _folder;
  bool _sshHost = true;
  bool _withParent = false;
  // Preselected: a program a systemd unit started keeps its grant only
  // inside that unit (protocol.md 7.3); unticking is allowed.
  bool _unit = true;
  String? _picked;
  // The vault a new passkey goes into, when no vault holds its site.
  String? _vault;
  bool _sending = false;
  String? _error;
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
        store: (prompt?.passkeyNeedsVault ?? false) && _decision == 'once'
            ? _vault
            : null,
      );
      _close();
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = e.kind == 'not_found'
            ? 'The request ended meanwhile.'
            : tomSecretsDescribeAdminError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final prompt = c.prompt(widget.approvalId);
    if (prompt == null) {
      // Answered on another device, timed out or abandoned.
      if (!_closing) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _close());
      }
      return const SizedBox.shrink();
    }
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
    // Windows' passkey dialog, asking through the passkey plugin.
    final windows = prompt.windowsPasskeyPlugin;
    final startedBy = windows ? 'Started by' : 'Browser';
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
    Widget line(String name, String? value) => value == null || value.isEmpty
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 92, child: Text(name, style: label)),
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
    return AlertDialog(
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
          Expanded(
            child: Text(
              key: const Key('tsm-approval-title'),
              _title(prompt),
              style: theme.textTheme.titleMedium,
            ),
          ),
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
                Text(
                  'The request waits on ${prompt.host}, another machine: '
                  'your answer goes there over the approval link.',
                  key: const Key('tsm-approval-remote-host'),
                  style: label,
                ),
              TomSecretsSection(
                title: 'Who asks',
                icon: Icons.terminal_rounded,
                children: [
                  line(
                    prompt.script != null ? 'Interpreter' : 'Executable',
                    prompt.script != null
                        ? (prompt.interpreter ?? prompt.exe)
                        : prompt.exe,
                  ),
                  line('Script', prompt.script),
                  line('Arguments', prompt.args.join(' ')),
                  line('Folder', prompt.cwd),
                  line('Starts', prompt.command),
                  line('Started by', prompt.parentExe),
                  line('Which runs', prompt.parentScript),
                  line('Which was started by', prompt.launcherExe),
                  if (ownTsm &&
                      prompt.args.firstOrNull != 'run' &&
                      _tsmReceiver(prompt) != null)
                    line(
                      'Chain',
                      tomSecretsTsmGetChain(
                        caller: _tsmReceiver(prompt)!,
                        launcher: prompt.launcherExe,
                      ),
                    ),
                  line('systemd unit', prompt.unit),
                  if (prompt.remote)
                    Text(
                      'It connected from another machine.',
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
                    Text(
                      '${prompt.host} runs the ${prompt.profile} profile: '
                      'its development secrets get relaxed checks, every '
                      'other secret the full ones.',
                      key: const Key('tsm-approval-profile'),
                      style: TextStyle(color: theme.colorScheme.tertiary),
                    ),
                ],
              ),
              if (pick != null)
                TomSecretsSection(
                  key: const Key('tsm-approval-pick'),
                  title: 'Which login for ${prompt.url ?? 'this host'}',
                  icon: Icons.person_search_rounded,
                  children: [
                    RadioGroup<String>(
                      groupValue: _picked,
                      onChanged: (v) => setState(() => _picked = v),
                      child: Column(
                        children: [
                          for (final p in pick)
                            RadioListTile<String>(
                              key: Key('tsm-approval-pick-${p.entryId}'),
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              value: p.entryId,
                              title: Text(p.title),
                              subtitle: Text('${p.userName} · ${p.matchedUrl}'),
                            ),
                        ],
                      ),
                    ),
                  ],
                )
              else if (passkeyCreate != null)
                TomSecretsSection(
                  key: const Key('tsm-approval-passkey-create'),
                  title: 'A new passkey',
                  icon: Icons.key_rounded,
                  children: [
                    line('Site', passkeyCreate.rpId),
                    line('User', passkeyCreate.userName),
                    line('Page', passkeyCreate.url),
                    line(startedBy, prompt.parentExe),
                    Text(
                      passkeyCreate.home != null
                          ? 'It goes into ${passkeyCreate.home}, which holds '
                                'this site: into the login of this user (a '
                                'new login when there is none), and every '
                                'device has it from there.'
                          : !prompt.passkeyNeedsVault
                          ? 'It goes into a new login in '
                                '${passkeyCreate.vaults.firstOrNull ?? 'your '
                                        'vault'}, and every device has it '
                                'from there.'
                          : 'No vault holds a login of this site yet: '
                                'choose the vault it goes into, as a new '
                                'login. Every device has it from there.',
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
                              RadioListTile<String>(
                                key: Key('tsm-approval-passkey-vault-$v'),
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(v),
                                value: v,
                              ),
                          ],
                        ),
                      ),
                  ],
                )
              else if (browser)
                TomSecretsSection(
                  key: const Key('tsm-approval-browser'),
                  title: prompt.passkey
                      ? 'The passkeys of ${prompt.site}'
                      : 'The logins of ${prompt.site}',
                  icon: Icons.language_rounded,
                  children: [
                    line('Page', prompt.url),
                    line(startedBy, prompt.parentExe),
                    line('Extension', prompt.browserExtension),
                    for (final r in prompt.resolved)
                      line(
                        prompt.passkey ? 'Passkey' : 'Login',
                        '${r.store}/${r.path}',
                      ),
                  ],
                )
              else if (ssh == null)
                TomSecretsSection(
                  title: 'Which secrets',
                  icon: Icons.key_rounded,
                  children: [
                    for (final ref in prompt.refs) line('Reference', ref),
                    for (final r in prompt.resolved)
                      line('Entry', '${r.store}/${r.path} (${r.kind})'),
                  ],
                )
              else
                TomSecretsSection(
                  key: const Key('tsm-approval-ssh'),
                  title: 'Which SSH key, for what',
                  icon: Icons.vpn_key_rounded,
                  children: [
                    line('Key', ssh.title ?? ssh.keyFingerprint),
                    for (final r in prompt.resolved)
                      line('Entry', '${r.store}/${r.path}'),
                    line('Fingerprint', '${ssh.keyType} ${ssh.keyFingerprint}'),
                    line('For host', ssh.destinationText),
                    if (ssh.hostNames.isNotEmpty)
                      line('Host key', ssh.hostKeyFingerprint),
                    line('Purpose', ssh.purposeText),
                    if (ssh.forwarded)
                      Text(
                        'It comes over a forwarded agent: a program on '
                        'another machine asks to sign with your key.',
                        key: const Key('tsm-approval-ssh-forwarded'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                  ],
                ),
              TomSecretsSection(
                title: 'Your answer',
                icon: Icons.rule_rounded,
                children: [
                  Wrap(
                    spacing: TomSecretsSpacing.s,
                    runSpacing: TomSecretsSpacing.s,
                    children: [
                      for (final (value, text)
                          in passkeyCreate != null
                              ? const [
                                  ('once', 'Save in Tom Secrets Manager'),
                                  ('never', 'Not now'),
                                ]
                              : browser && windows
                              ? const [
                                  ('once', 'This time'),
                                  ('always', 'Always'),
                                  ('never', 'Never'),
                                ]
                              : browser
                              ? const [
                                  ('once', 'This time'),
                                  ('always', 'Always in this browser'),
                                  ('never', 'Never'),
                                ]
                              : pick != null
                              ? const [
                                  ('once', 'This time'),
                                  ('always', 'Always this login'),
                                  ('confirm', 'Always, confirm each use'),
                                  ('never', 'None'),
                                ]
                              : confirmOnly
                              ? ssh != null
                                    ? const [
                                        ('once', 'Allow this signature'),
                                        ('never', 'Refuse it'),
                                      ]
                                    : const [
                                        ('once', 'Allow this use'),
                                        ('never', 'Refuse it'),
                                      ]
                              : tsmUnbound
                              ? const [('once', 'Once'), ('never', 'Never')]
                              : ownTsm
                              ? const [
                                  ('once', 'Once'),
                                  ('always', 'Always'),
                                  ('confirm', 'Always, confirm each use'),
                                  ('never', 'Never'),
                                ]
                              : const [
                                  ('once', 'Once'),
                                  ('always', 'Always'),
                                  ('confirm', 'Always, confirm each use'),
                                  ('folder', 'Always for this folder'),
                                  ('never', 'Never'),
                                ])
                        ChoiceChip(
                          key: Key('tsm-approval-decision-$value'),
                          label: Text(text),
                          selected: _decision == value,
                          onSelected: (_) => setState(() => _decision = value),
                        ),
                    ],
                  ),
                  if (_decision == 'folder')
                    TextField(
                      key: const Key('tsm-approval-folder'),
                      controller: _folder,
                      decoration: const InputDecoration(
                        labelText: 'Everything below this folder',
                        isDense: true,
                      ),
                    ),
                  if (confirmOnly && passkeyCreate == null)
                    Text(
                      ssh == null
                          ? 'A grant lets this program have this secret '
                                'once you confirm each use.'
                          : ssh.forwarded
                          ? 'A grant lets this key be used over a forwarded '
                                'agent; every such signature is confirmed.'
                          : 'This key (or its vault) asks to confirm every '
                                'signature.',
                      key: const Key('tsm-approval-confirm-only'),
                      style: label,
                    ),
                  if (browser && _decision == 'once')
                    Text(
                      windows
                          ? 'Windows may list these passkeys and sign in '
                                'with them in the next ten minutes.'
                          : prompt.passkey
                          ? 'The extension may list these passkeys and sign '
                                'in with them in the next ten minutes.'
                          : 'The extension may list these logins and fill '
                                'each once in the next ten minutes.',
                      key: const Key('tsm-approval-browser-once'),
                      style: label,
                    ),
                  if (browser && _decision != 'once')
                    Text(
                      windows
                          ? "This holds for Windows' passkey dialog, in every "
                                'browser and app. System vaults are never '
                                'given to it.'
                          : 'This holds for '
                                '${prompt.parentExe ?? 'this browser'} and '
                                'this extension only; another browser or '
                                'extension asks on its own. System vaults '
                                'are never given to a browser.',
                      key: const Key('tsm-approval-browser-lasting'),
                      style: label,
                    ),
                  if (pick != null && _decision == 'always')
                    Text(
                      'The next time this tool asks for this host, it gets '
                      'the login picked without asking.',
                      key: const Key('tsm-approval-pick-always'),
                      style: label,
                    ),
                  if (_decision == 'confirm')
                    Text(
                      pick != null
                          ? 'The next time this tool asks for this host, the '
                                'login picked is offered, and every use asks '
                                'you to confirm it with one click.'
                          : 'Remembered for this program, but every use asks '
                                'you to confirm it with one click.',
                      key: const Key('tsm-approval-confirm-each-use'),
                      style: label,
                    ),
                  if (ownTsm &&
                      (tsmUnbound ||
                          _decision != 'once' && _decision != 'never'))
                    Text(
                      _tsmScope(prompt),
                      key: const Key('tsm-approval-tsm-scope'),
                      style: label,
                    ),
                  if (prompt.helper &&
                      prompt.launcherExe != null &&
                      _decision != 'once' &&
                      _decision != 'never')
                    Text(
                      'This holds only when ${prompt.parentExe} is started by '
                      '${prompt.launcherExe}; started by another program, it '
                      'asks again.',
                      key: const Key('tsm-approval-chain'),
                      style: label,
                    ),
                  if (_decision != 'once' && !confirmOnly && pick == null) ...[
                    SizedBox(height: TomSecretsSpacing.s),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Covers ', style: label),
                        SegmentedButton<String>(
                          key: const Key('tsm-approval-secret'),
                          showSelectedIcon: false,
                          style: const ButtonStyle(
                            visualDensity: VisualDensity.compact,
                          ),
                          segments: browser
                              ? const [
                                  ButtonSegment(
                                    value: 'ref',
                                    label: Text('These logins'),
                                  ),
                                  ButtonSegment(
                                    value: 'store',
                                    label: Text('Their vaults'),
                                  ),
                                  ButtonSegment(
                                    value: 'all',
                                    label: Text('All logins'),
                                  ),
                                ]
                              : ssh == null
                              ? const [
                                  ButtonSegment(
                                    value: 'ref',
                                    label: Text('This reference'),
                                  ),
                                  ButtonSegment(
                                    value: 'store',
                                    label: Text('Store'),
                                  ),
                                  ButtonSegment(
                                    value: 'all',
                                    label: Text('All'),
                                  ),
                                ]
                              : const [
                                  ButtonSegment(
                                    value: 'ref',
                                    label: Text('This key'),
                                  ),
                                  ButtonSegment(
                                    value: 'store',
                                    label: Text("Its vault's keys"),
                                  ),
                                  ButtonSegment(
                                    value: 'all',
                                    label: Text('All keys'),
                                  ),
                                ],
                          selected: {_secret},
                          onSelectionChanged: (s) =>
                              setState(() => _secret = s.single),
                        ),
                      ],
                    ),
                    if (ssh?.hostKeyFingerprint != null)
                      CheckboxListTile(
                        key: const Key('tsm-approval-ssh-host'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _sshHost,
                        onChanged: (v) => setState(() => _sshHost = v == true),
                        title: Text(
                          'Only for this host (${ssh!.destinationText})',
                        ),
                      ),
                    if (canWithParent && _decision != 'folder' && !browser)
                      CheckboxListTile(
                        key: const Key('tsm-approval-with-parent'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _withParent,
                        onChanged: (v) =>
                            setState(() => _withParent = v == true),
                        title: Text('Only when started by ${prompt.parentExe}'),
                      ),
                    if (prompt.unit != null && _decision != 'never')
                      CheckboxListTile(
                        key: const Key('tsm-approval-unit'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: _unit,
                        onChanged: (v) => setState(() => _unit = v == true),
                        title: Text('Only when started by ${prompt.unit}'),
                      ),
                    CheckboxListTile(
                      key: const Key('tsm-approval-pin'),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _pin == 'hash',
                      onChanged: (v) =>
                          setState(() => _pin = v == true ? 'hash' : 'off'),
                      title: const Text(
                        'Only while the program file is unchanged (pinned)',
                      ),
                    ),
                    if (prompt.wantClientToken && _decision == 'always')
                      Text(
                        'The program asked for a client token: it gets one '
                        'with this answer and is known by it from now on.',
                        style: label,
                      ),
                  ],
                  if (prompt.approvalCode != null)
                    Text(
                      'The host also shows the approval code '
                      '${prompt.approvalCode}.',
                      style: label,
                    ),
                ],
              ),
              if (_error != null) TomSecretsErrorText(_error!),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('tsm-approval-later'),
          onPressed: _sending ? null : () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        FilledButton(
          key: const Key('tsm-approval-answer'),
          style: _decision == 'never'
              ? FilledButton.styleFrom(backgroundColor: theme.colorScheme.error)
              : null,
          onPressed:
              _sending ||
                  (prompt.passkeyNeedsVault &&
                      _decision == 'once' &&
                      _vault == null)
              ? null
              : () => _answer(c),
          child: Text(_decision == 'never' ? 'Refuse' : 'Allow'),
        ),
      ],
    );
  }
}

/// The prompt's title: what is asked, and, for a request of another
/// machine (answered over the approval link), that machine first.
String _title(TomSecretsApprovalPrompt prompt) {
  final host = prompt.host;
  final remote = prompt.linked;
  final create = prompt.passkeyCreate;
  if (create != null) {
    return remote
        ? '$host asks to save a passkey for ${create.rpId}'
        : 'Save a passkey for ${create.rpId}?';
  }
  final what = prompt.browser && prompt.windowsPasskeyPlugin
      ? 'Windows asks for passkeys'
      : prompt.browser
      ? prompt.passkey
            ? 'The browser extension asks for passkeys'
            : 'The browser extension asks for logins'
      : prompt.pick != null
      ? 'A tool asks for a login'
      : prompt.ssh == null
      ? null
      : prompt.confirmOnly
      ? 'Confirm an SSH signature'
      : 'A program wants to use an SSH key';
  if (what != null) return remote ? '$host: $what' : what;
  // A value request: the secret it names.
  final first = prompt.refs.firstOrNull;
  final more = prompt.refs.length > 1
      ? ' and ${prompt.refs.length - 1} more'
      : '';
  if (first == null) {
    return remote ? '$host asks for secrets' : 'A program asks for secrets';
  }
  return remote
      ? '$host asks for $first$more'
      : 'A program asks for $first$more';
}

/// The program the service's own `tsm` hands the values to: the command
/// `tsm run` starts, or the caller of `tsm get`; null when it was not named.
String? _tsmReceiver(TomSecretsApprovalPrompt prompt) =>
    prompt.args.firstOrNull == 'run'
    ? prompt.command
    : prompt.parentScript ?? prompt.parentExe;

/// What a lasting grant of the service's own `tsm` holds for: the program
/// it hands the values to (protocol.md 7.3).
String _tsmScope(TomSecretsApprovalPrompt prompt) {
  final receiver = _tsmReceiver(prompt);
  if (receiver == null) {
    return prompt.args.firstOrNull == 'run'
        ? 'Only Once or Never: tsm run could not name the command it starts, '
              'and a lasting answer always names who receives the values. To '
              'approve it lastingly, give tsm run a command it finds (a path, '
              'or a name on the PATH).'
        : 'Only Once or Never: tsm could not name the program it hands the '
              'values to. Its caller cannot be read (over SSH, sshd starts '
              'it), and a lasting answer always names who receives the '
              'values. To approve it lastingly, call tsm get from a script '
              '(the script is named), or start the program with tsm run (the '
              'command is named).';
  }
  if (prompt.args.firstOrNull == 'run') {
    return 'This holds only for tsm in ${prompt.cwd} starting $receiver '
        'with these arguments.';
  }
  final caller = receiver;
  final launcher = prompt.launcherExe;
  return launcher == null
      ? 'This holds only when $caller calls tsm get started as now, where who '
            'started it could not be read (as over SSH). Started by a program '
            'that can be read (inside bash -c, a terminal), it is another '
            'chain and asks again.'
      : 'This holds only when $caller, started by $launcher, calls tsm get; '
            'started another way (directly over SSH, by another program), it '
            'is another chain and asks again.';
}
