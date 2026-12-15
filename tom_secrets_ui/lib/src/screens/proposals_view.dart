// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Proposals screen (part-app, Screens › Proposals; BP-28, DP-43,
/// DP-52): the logins the browser extension saw submitted and git's
/// credential helper saw work, which the vaults do not hold yet (or hold
/// with another password). Per proposal: update the existing login of that
/// site and user (its old password goes to the history), save it as a new
/// login in a vault chosen here, or drop it. Proposals live in memory
/// only; the lock forgets them.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart' show TomSecretsPasskey;

import '../state/autofill.dart';
import '../state/proposals.dart';
import '../ports/desktop_ports.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../widgets/passkey_vault_dialog.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// The width from which a proposal's title, vault and buttons share one
/// row.
const double _proposalRowWidth = 560;

/// The Proposals screen.
class TomSecretsProposalsView extends StatelessWidget {
  /// The screen.
  const TomSecretsProposalsView({super.key});

  @override
  Widget build(BuildContext context) {
    final connection = context.watch<TomSecretsServiceConnection>();
    final proposals = connection.proposals.reversed.toList();
    final autofill = context.watch<TomSecretsAutofill?>();
    final waiting = autofill?.waitingPasskeys ?? const [];
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.l,
            TomSecretsSpacing.m,
            TomSecretsSpacing.l,
            TomSecretsSpacing.s,
          ),
          child: Row(
            children: [
              Icon(Icons.add_task_rounded, color: theme.colorScheme.primary),
              SizedBox(width: TomSecretsSpacing.s),
              Text('Proposals', style: theme.textTheme.titleMedium),
              SizedBox(width: TomSecretsSpacing.s),
              Text(
                proposals.isEmpty && waiting.isEmpty
                    ? 'none'
                    : '${proposals.length + waiting.length}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.l,
            0,
            TomSecretsSpacing.l,
            TomSecretsSpacing.s,
          ),
          child: Text(
            context.read<TomSecretsHost>().handheld
                ? 'Logins the Autofill service saw you sign in with that the '
                      'vaults do not hold yet. Nothing is written until you '
                      'save one; locking forgets them.'
                : 'Logins the browser extension saw you sign in with, and '
                      'credentials git saw work, that the vaults do not hold '
                      'yet. Nothing is written until you save one; locking '
                      'forgets them.',
            key: const Key('tsm-proposals-intro'),
            style: theme.textTheme.bodySmall,
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: proposals.isEmpty && waiting.isEmpty
              ? const Center(
                  key: Key('tsm-proposals-none'),
                  child: Text('No proposals.'),
                )
              : ListView(
                  key: const Key('tsm-proposal-list'),
                  padding: EdgeInsets.all(TomSecretsSpacing.m),
                  children: [
                    for (final w in waiting)
                      _WaitingPasskeyCard(
                        key: Key('tsm-waiting-passkey-${w.id}'),
                        autofill: autofill!,
                        waiting: w,
                      ),
                    for (final p in proposals)
                      _ProposalCard(key: Key('tsm-proposal-${p.id}'), p),
                  ],
                ),
        ),
      ],
    );
  }
}

/// **[C]** A passkey the macOS AutoFill provider made for a site no vault
/// holds, among several vaults (tsm_ux1): it works through AutoFill
/// already, and goes into a vault once the user chooses it.
class _WaitingPasskeyCard extends StatelessWidget {
  const _WaitingPasskeyCard({
    required this.autofill,
    required this.waiting,
    super.key,
  });

  final TomSecretsAutofill autofill;
  final ({String id, TomSecretsPasskey passkey, List<String> vaults}) waiting;

  Future<void> _choose(BuildContext context) async {
    final passkey = waiting.passkey;
    final vault = await tomSecretsChoosePasskeyVault(
      context,
      rpId: passkey.relyingParty,
      userName: passkey.userName,
      vaults: waiting.vaults,
    );
    if (vault == null) return;
    await autofill.keepWaitingPasskey(waiting.id, vault);
  }

  @override
  Widget build(BuildContext context) {
    final passkey = waiting.passkey;
    return Card(
      child: ListTile(
        leading: const Icon(Icons.key_rounded),
        title: Text(
          'A passkey for ${passkey.relyingParty}'
          '${(passkey.userName ?? '').isEmpty ? '' : ' (${passkey.userName})'}',
        ),
        subtitle: Text(
          autofill.error ??
              'Made through Password AutoFill. No vault holds a login of '
                  'this site: choose the vault it goes into.',
        ),
        trailing: FilledButton.tonal(
          key: Key('tsm-waiting-passkey-choose-${waiting.id}'),
          onPressed: () => unawaited(_choose(context)),
          child: const Text('Choose its vault…'),
        ),
      ),
    );
  }
}

class _ProposalCard extends StatefulWidget {
  const _ProposalCard(this.proposal, {super.key});

  final TomSecretsProposal proposal;

  @override
  State<_ProposalCard> createState() => _ProposalCardState();
}

class _ProposalCardState extends State<_ProposalCard> {
  late final TextEditingController _title = TextEditingController(
    text: widget.proposal.suggestedTitle,
  );
  String? _vault;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on TomSecretsAdminException catch (e) {
      if (mounted) setState(() => _error = tomSecretsDescribeAdminError(e));
    } on StateError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final connection = context.read<TomSecretsServiceConnection>();
    final p = widget.proposal;
    final matches = session.proposalMatches(p);
    final vaults = session.proposalVaults;
    final preferred = matches.isNotEmpty ? matches.first.store : null;
    final vault = vaults.contains(_vault)
        ? _vault!
        : vaults.contains(preferred)
        ? preferred!
        : vaults.firstOrNull;
    final theme = Theme.of(context);
    final known = matches.where((m) => m.samePassword).toList();
    return Card(
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.language_rounded, size: 20),
                SizedBox(width: TomSecretsSpacing.s),
                Expanded(
                  child: Text(
                    p.site,
                    style: theme.textTheme.titleSmall,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  TimeOfDay.fromDateTime(p.received).format(context),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
            SizedBox(height: TomSecretsSpacing.xs),
            SelectableText('User name: ${p.userName}'),
            SelectableText('Page: ${p.url}', style: theme.textTheme.bodySmall),
            Text(
              'Password: ${'•' * p.password.length.clamp(4, 16)}',
              style: theme.textTheme.bodySmall,
            ),
            if (known.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.sm),
                child: Text(
                  '${known.first.title} (${known.first.store}) holds this '
                  'password already.',
                  key: const Key('tsm-proposal-known'),
                  style: theme.textTheme.bodySmall,
                ),
              ),
            SizedBox(height: TomSecretsSpacing.s),
            for (final m in matches.where((m) => !m.samePassword))
              Padding(
                padding: EdgeInsets.only(bottom: TomSecretsSpacing.sm),
                child: Row(
                  children: [
                    TomSecretsChip(
                      m.store,
                      colour: tomSecretsVaultColour(m.store),
                      icon: Icons.inventory_2_outlined,
                    ),
                    SizedBox(width: TomSecretsSpacing.s),
                    Expanded(child: Text('${m.title} · ${m.matchedUrl}')),
                    FilledButton.tonalIcon(
                      key: Key('tsm-proposal-update-${m.store}-${m.title}'),
                      icon: const Icon(Icons.update_rounded),
                      label: const Text('Update the password'),
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _run(
                                () => session.applyProposal(
                                  p,
                                  TomSecretsEntryRef(m.store, m.uuid),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            // Wide: one row. Narrow (a phone): the title on its own line,
            // the vault and the buttons wrapping below it.
            LayoutBuilder(
              builder: (context, constraints) {
                final title = TextField(
                  key: const Key('tsm-proposal-title'),
                  controller: _title,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    isDense: true,
                  ),
                );
                final actions = <Widget>[
                  if (vaults.isEmpty)
                    const Text('No vault to save into')
                  else
                    DropdownButton<String>(
                      key: const Key('tsm-proposal-vault'),
                      value: vault,
                      items: [
                        for (final v in vaults)
                          DropdownMenuItem(value: v, child: Text(v)),
                      ],
                      onChanged: (v) => setState(() => _vault = v),
                    ),
                  FilledButton.icon(
                    key: const Key('tsm-proposal-save'),
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('Save as a new login'),
                    onPressed: _busy || vault == null
                        ? null
                        : () => unawaited(
                            _run(
                              () => session.saveProposalAsNew(
                                p,
                                vault,
                                title: _title.text,
                              ),
                            ),
                          ),
                  ),
                  TextButton(
                    key: const Key('tsm-proposal-drop'),
                    onPressed: _busy
                        ? null
                        : () => connection.dropProposal(p.id),
                    child: const Text('Drop'),
                  ),
                ];
                if (constraints.maxWidth >= _proposalRowWidth) {
                  return Row(
                    children: [
                      Expanded(child: title),
                      for (final a in actions) ...[
                        SizedBox(width: TomSecretsSpacing.s),
                        a,
                      ],
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    title,
                    SizedBox(height: TomSecretsSpacing.s),
                    Wrap(
                      spacing: 8,
                      runSpacing: TomSecretsSpacing.s,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: actions,
                    ),
                  ],
                );
              },
            ),
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.sm),
                child: TomSecretsErrorText(_error!),
              ),
          ],
        ),
      ),
    );
  }
}
