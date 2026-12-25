// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Status screen (part-app): the service (running since, protocol
/// version, lock mode), the stores with their state, source and last fetch,
/// the hardening achieved and the attached admins.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/selectable.dart';
import '../widgets/device_key_tile.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'rewritten_question.dart';
import 'vault_browser.dart' show tomSecretsAge;
import '../widgets/style.dart' show TomSecretsSpacing;

/// Asks, then gives the service a new identity key; the notice is built in
/// [scope] (the screen's).
Future<void> _rotateIdentity(
  BuildContext context,
  TomSecretsServiceConnection c,
  TomScope scope,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final go = await TomDialogs.showDialog<bool>(
    context: context,
    builder: (context) {
      final actions = TomSecretsActions();
      return TomAlertDialog(
        tomId: 'status.rotateIdentity.identityDialog',
        key: const Key('tsm-identity-rotate-dialog'),
        content: SizedBox(
          width: 520,
          child: TomText(tomId: 'status.rotateIdentity.explanationText'),
        ),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: actions.trigger(
              'common.cancelButton',
              () => Navigator.pop(context, false),
            ),
          ),
          TomFilledButton(
            tomId: 'status.rotateIdentity.makeKeyButton',
            key: const Key('tsm-identity-rotate-go'),
            onPressed: actions.trigger(
              'status.rotateIdentity.makeKeyButton',
              () => Navigator.pop(context, true),
            ),
          ),
        ],
      );
    },
  );
  if (go != true) return;
  SnackBar notice;
  try {
    final words = await c.rotateIdentityKey();
    notice = TomSnackBar(
      tomId: 'status.rotateIdentity.rotatedMessage',
      scope: scope,
      params: {'words': words},
    );
  } on TomSecretsAdminException catch (e) {
    notice = TomSnackBar(
      scope: scope,
      content: Text(
        scope.runInScope(() => tomSecretsText(tomSecretsDescribeAdminError(e))),
      ),
    );
  }
  messenger?.showSnackBar(notice);
}

/// The Status screen.
class TomSecretsStatusView extends TomStatelessWidget {
  /// The screen.
  TomSecretsStatusView({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final scope = TomScope.current;
    final c = context.watch<TomSecretsServiceConnection>();
    // When each waiting change was saved (tsm_ux17).
    final waiting =
        context.watch<TomSecretsSession?>()?.waitingSince ?? const {};
    final report = c.report;
    final service = (report['service'] as Map?)?.cast<String, Object?>();
    final start = service?['start'];
    final hardening = (report['hardening'] as Map?)?.cast<String, Object?>();
    final links = [
      for (final l in (report['links'] as List? ?? const []))
        if (l is Map) l.cast<String, Object?>(),
    ];
    return ListView(
      key: const Key('tsm-status'),
      padding: EdgeInsets.all(TomSecretsSpacing.l),
      children: [
        // Each block's lines are copied by its "Copy details" (tsm_ux15).
        TomSecretsCopyBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TomText(
                    tomId: 'status.service.serviceText',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Spacer(),
                  const TomSecretsCopyButton(
                    key: Key('tsm-status-copy-service'),
                  ),
                  TomTextButton(
                    tomId: 'status.service.reloadButton',
                    icon: const Icon(Icons.refresh),
                    onPressed: actions.trigger(
                      'status.service.reloadButton',
                      () => unawaited(c.reload().catchError((Object _) {})),
                    ),
                  ),
                ],
              ),
              TomListTile(
                tomId: 'status.service.runningSinceTile',
                params: {
                  'since': start is int
                      ? DateTime.fromMillisecondsSinceEpoch(
                          start,
                        ).toLocal().toString()
                      : null,
                },
              ),
              TomListTile(
                tomId: 'status.service.versionTile',
                params: {
                  'version': service?['version']?.toString(),
                  'protocol': report['protocol']?.toString(),
                },
              ),
              if (c.identityWords case final words?)
                TomListTile(
                  tomId: 'status.service.identityTile',
                  key: const Key('tsm-status-identity'),
                  subtitle: TomSelectableText(
                    tomId: 'status.service.identityText',
                    params: {'words': words},
                  ),
                  trailing: TomTextButton(
                    tomId: 'status.service.newKeyButton',
                    key: const Key('tsm-identity-rotate'),
                    onPressed: actions.trigger(
                      'status.service.newKeyButton',
                      () => unawaited(_rotateIdentity(context, c, scope)),
                    ),
                  ),
                ),
              TomSecretsDeviceKeyTile(),
              TomListTile(
                tomId: 'status.service.lockModeTile',
                params: {'mode': c.lockMode},
              ),
              TomListTile(
                tomId: 'status.service.adminsTile',
                params: {'admins': report['admins']?.toString()},
              ),
            ],
          ),
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomSecretsCopyBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TomText(
                    tomId: 'status.vaults.vaultsText',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Spacer(),
                  const TomSecretsCopyButton(
                    key: Key('tsm-status-copy-vaults'),
                  ),
                ],
              ),
              for (final s in c.stores.values)
                ListTile(
                  key: Key('tsm-status-store-${s.name}'),
                  leading: Icon(
                    s.isOffline ? Icons.cloud_off : Icons.cloud_done,
                  ),
                  trailing: c.splitViewOf(s.name) != null
                      ? TomFilledButton(
                          tomId: 'status.vaults.splitViewButton',
                          tonal: true,
                          key: Key('tsm-status-split-view-${s.name}'),
                          onPressed: actions.trigger(
                            'status.vaults.splitViewButton',
                            () => tomSecretsShowSplitViewQuestion(
                              context,
                              s.name,
                            ),
                          ),
                        )
                      : s.rolledBack
                      ? TomFilledButton(
                          tomId: 'status.vaults.rolledBackButton',
                          tonal: true,
                          key: Key('tsm-status-rolled-back-${s.name}'),
                          onPressed: actions.trigger(
                            'status.vaults.rolledBackButton',
                            () => tomSecretsShowRolledBackQuestion(
                              context,
                              s.name,
                            ),
                          ),
                        )
                      : s.rewrittenHead == null
                      ? null
                      : TomFilledButton(
                          tomId: 'status.vaults.rewrittenButton',
                          tonal: true,
                          key: Key('tsm-status-rewritten-${s.name}'),
                          onPressed: actions.trigger(
                            'status.vaults.rewrittenButton',
                            () => tomSecretsShowRewrittenQuestion(
                              context,
                              s.name,
                            ),
                          ),
                        ),
                  title: Text(s.name),
                  subtitle: TomText(
                    tomId: 'status.vaults.storeText',
                    params: {
                      'state': s.state,
                      'reason': s.reason,
                      'found': s.rollbackFound,
                      'known': s.rollbackKnown,
                      'other': switch (s.offlineReason) {
                        final why? => tomSecretsText(why),
                        null => s.state,
                      },
                      'source': s.source,
                      'fetched': s.fetchedAt == null
                          ? null
                          : tomSecretsText(tomSecretsAge(s.fetchedAt!)),
                      'stale': s.isStaleAt(DateTime.now()),
                      'rewritten': s.rewrittenHead != null,
                      'notPushed': s.notPushed > 0 ? s.notPushed : null,
                      'saved': switch (waiting[s.name]) {
                        final since? => _hhmm(since),
                        null => null,
                      },
                    },
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomSecretsCopyBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TomText(
                    tomId: 'status.links.linksText',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Spacer(),
                  const TomSecretsCopyButton(key: Key('tsm-status-copy-links')),
                ],
              ),
              if (links.isEmpty)
                TomListTile(
                  tomId: 'status.links.noLinksTile',
                  key: const Key('tsm-status-links-none'),
                ),
              for (final l in links)
                ListTile(
                  key: Key('tsm-status-link-${l['role']}-${l['device']}'),
                  leading: Icon(switch (l['state']) {
                    'connected' => Icons.link,
                    'waiting' || 'connecting' => Icons.hourglass_empty,
                    _ => Icons.link_off,
                  }),
                  title: TomText(
                    tomId: 'status.links.linkText',
                    params: {
                      'host': l['role'] == 'host',
                      'device': l['device'],
                    },
                  ),
                  subtitle: Text(tomSecretsText(tomSecretsLinkStateText(l))),
                ),
            ],
          ),
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomSecretsCopyBlock(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TomText(
                    tomId: 'status.hardening.hardeningText',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const Spacer(),
                  const TomSecretsCopyButton(
                    key: Key('tsm-status-copy-hardening'),
                  ),
                ],
              ),
              if (hardening == null || hardening.isEmpty)
                TomListTile(tomId: 'status.hardening.noneTile'),
              for (final MapEntry(:key, :value)
                  in (hardening ?? const {}).entries)
                ListTile(
                  dense: true,
                  leading: Icon(value == true ? Icons.check : Icons.close),
                  title: switch (key) {
                    'noCoreDumps' => TomText(
                      tomId: 'status.hardening.noCoreDumpsText',
                    ),
                    'notDumpable' => TomText(
                      tomId: 'status.hardening.notDumpableText',
                    ),
                    'memoryAccessDenied' => TomText(
                      tomId: 'status.hardening.memoryAccessDeniedText',
                    ),
                    // A protection this app does not know: its name.
                    _ => Text(key),
                  },
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// An approval link's state as the Status view says it (part-relay): a
/// link the relay refused (no instance token, too many links) reads as an
/// unreachable link, with the relay's reason.
TomSecretsTextRef tomSecretsLinkStateText(Map<String, Object?> link) {
  final reason = link['reason'];
  return tomSecretsRef(
    'status.links.stateMessage',
    params: {
      'state': link['state'],
      'via': link['via'],
      'reason': reason is String ? reason : null,
    },
  );
}

/// [at] in local time as `HH:MM`.
String _hhmm(DateTime at) {
  final local = at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}
