// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Proposals screen (part-app, Screens › Proposals; BP-28, DP-43,
/// DP-52): the logins the browser extension saw submitted and git's
/// credential helper saw work, and **[D]** the passwords an office
/// application saw open a file, which the vaults do not hold yet (or hold
/// with another password). Per proposal: update the existing login of that
/// site and user (its old password goes to the history; a file's password:
/// the login naming the file, or the one titled with the file's name, which
/// then names it too), save it as a new login in a vault chosen here, or
/// drop it. Proposals live in memory
/// only; the lock forgets them.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart' show TomSecretsPasskey;

import '../state/autofill.dart';
import '../state/proposals.dart';
import '../ports/desktop_ports.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/passkey_vault_dialog.dart';
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/selectable.dart' show TomSecretsErrorText;

/// The width from which a proposal's title, vault and buttons share one
/// row.
const double _proposalRowWidth = 560;

/// The Proposals screen.
class TomSecretsProposalsView extends TomStatelessWidget {
  /// The screen.
  TomSecretsProposalsView({super.key});

  @override
  Widget buildContent(BuildContext context) {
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
              TomText(
                tomId: 'proposals.header.titleText',
                style: theme.textTheme.titleMedium,
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Text(
                TomTexts().count(
                  'proposals.header.countMessage',
                  proposals.length + waiting.length,
                ),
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
          child: context.read<TomSecretsHost>().handheld
              ? TomText(
                  tomId: 'proposals.header.autofillIntroText',
                  key: const Key('tsm-proposals-intro'),
                  style: theme.textTheme.bodySmall,
                )
              : TomText(
                  tomId: 'proposals.header.browserIntroText',
                  key: const Key('tsm-proposals-intro'),
                  style: theme.textTheme.bodySmall,
                ),
        ),
        const Divider(height: 1),
        Expanded(
          child: proposals.isEmpty && waiting.isEmpty
              ? Center(
                  key: const Key('tsm-proposals-none'),
                  child: TomText(tomId: 'proposals.list.noneText'),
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
class _WaitingPasskeyCard extends TomStatelessWidget {
  _WaitingPasskeyCard({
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
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final passkey = waiting.passkey;
    final error = autofill.error;
    return Card(
      child: TomListTile(
        tomId: 'proposals.waitingPasskey.passkeyTile',
        params: {'site': passkey.relyingParty, 'userName': passkey.userName},
        leading: const Icon(Icons.key_rounded),
        // The autofill state's message; else the tile's subtitle.
        subtitle: error == null ? null : Text(tomSecretsText(error)),
        trailing: TomFilledButton(
          tomId: 'proposals.waitingPasskey.chooseVaultButton',
          tonal: true,
          key: Key('tsm-waiting-passkey-choose-${waiting.id}'),
          onPressed: actions.trigger(
            'proposals.waitingPasskey.chooseVaultButton',
            () => _choose(context),
          ),
        ),
      ),
    );
  }
}

class _ProposalCard extends TomStatefulWidget {
  _ProposalCard(this.proposal, {super.key});

  final TomSecretsProposal proposal;

  @override
  State<_ProposalCard> createState() => _ProposalCardState();
}

class _ProposalCardState extends TomState<_ProposalCard> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TextEditingController _title = TextEditingController(
    text: widget.proposal.suggestedTitle,
  );
  String? _vault;
  bool _busy = false;
  TomSecretsTextRef? _error;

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
      // The session's text, or the message as written (data, § 9).
      if (mounted) setState(() => _error = tomSecretsStateRefusal(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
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
    final scope = ScopeCapture();
    return Card(
      child: Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  p.isFile
                      ? Icons.description_outlined
                      : Icons.language_rounded,
                  size: 20,
                ),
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
            if (!p.isFile || p.userName.isNotEmpty)
              TomSelectableText(
                tomId: 'proposals.proposal.userNameText',
                params: {'userName': p.userName},
              ),
            if (p.isFile)
              TomSelectableText(
                tomId: 'proposals.proposal.fileText',
                key: const Key('tsm-proposal-file'),
                params: {'name': p.site, 'toModify': p.toModify},
                style: theme.textTheme.bodySmall,
              )
            else
              TomSelectableText(
                tomId: 'proposals.proposal.pageText',
                params: {'url': p.url},
                style: theme.textTheme.bodySmall,
              ),
            TomText(
              tomId: 'proposals.proposal.passwordText',
              params: {'masked': '•' * p.password.length.clamp(4, 16)},
              style: theme.textTheme.bodySmall,
            ),
            if (known.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.sm),
                child: TomText(
                  tomId: 'proposals.proposal.knownText',
                  params: {
                    'title': known.first.title,
                    'store': known.first.store,
                  },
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
                    Expanded(
                      child: m.matchedUrl.isEmpty
                          // A file's password for the login of that name.
                          ? TomText(
                              tomId: 'proposals.proposal.fileMatchText',
                              params: {'title': m.title},
                            )
                          : TomText(
                              tomId: 'proposals.proposal.matchText',
                              params: {
                                'title': m.title,
                                'url': p.isFile ? p.site : m.matchedUrl,
                              },
                            ),
                    ),
                    TomFilledButton(
                      tomId: 'proposals.proposal.updateButton',
                      tonal: true,
                      key: Key('tsm-proposal-update-${m.store}-${m.title}'),
                      icon: const Icon(Icons.update_rounded),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'proposals.proposal.updateButton',
                              () => _run(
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
              builder: scope.wrap2((context, constraints) {
                final title = TomTextField(
                  tomId: 'proposals.proposal.titleField',
                  key: const Key('tsm-proposal-title'),
                  controller: _title,
                  decoration: const InputDecoration(isDense: true),
                );
                final actions = <Widget>[
                  if (vaults.isEmpty)
                    TomText(tomId: 'proposals.proposal.noVaultText')
                  else
                    TomDropdownButton<String>(
                      tomId: 'proposals.proposal.vaultSelect',
                      key: const Key('tsm-proposal-vault'),
                      value: vault,
                      items: [
                        // The vaults' names (data).
                        for (final v in vaults)
                          DropdownMenuItem(value: v, child: Text(v)),
                      ],
                      onChanged: (v) => setState(() => _vault = v),
                    ),
                  TomFilledButton(
                    tomId: 'proposals.proposal.saveButton',
                    key: const Key('tsm-proposal-save'),
                    icon: const Icon(Icons.save_rounded),
                    onPressed: _busy || vault == null
                        ? null
                        : _actions.trigger(
                            'proposals.proposal.saveButton',
                            () => _run(
                              () => session.saveProposalAsNew(
                                p,
                                vault,
                                title: _title.text,
                              ),
                            ),
                          ),
                  ),
                  TomTextButton(
                    tomId: 'proposals.proposal.dropButton',
                    key: const Key('tsm-proposal-drop'),
                    onPressed: _busy
                        ? null
                        : _actions.trigger(
                            'proposals.proposal.dropButton',
                            () => connection.dropProposal(p.id),
                          ),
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
              }),
            ),
            if (_error != null)
              Padding(
                padding: EdgeInsets.only(top: TomSecretsSpacing.sm),
                child: TomSecretsErrorText(tomSecretsText(_error!)),
              ),
          ],
        ),
      ),
    );
  }
}
