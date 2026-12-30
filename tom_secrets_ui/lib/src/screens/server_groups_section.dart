// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The Server groups section of the Pairing screen (protocol.md
/// 6.27, 6.28): the groups this device approves for, each with its
/// members (removed one by one), its vaults, an enrollment token and the
/// bundle a deployment is given; each member's own token; the machines
/// asking to join, approved or refused with their words compared; a
/// request file admitted (E2); a new group with its control location, and
/// a group's key file moved to another one.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        TomSecretsEnrollPolicy,
        TomSecretsEnrollRule,
        TomSecretsEnrollmentException;

import '../ports/desktop_ports.dart';
import '../state/scenario_catalogue.dart' show TomSecretsSetupScreen;
import '../state/setup_handoff.dart';
import '../state/control_location.dart';
import '../state/new_vault.dart'
    show
        TomSecretsServerIdentity,
        tomSecretsNewVaultRefusal,
        tomSecretsServerAddress,
        tomSecretsServerIdentityAt;
import '../state/server_groups.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/control_location_dialog.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'new_vault_dialog.dart' show TomSecretsServerFields;
import 'security_profile_dialog.dart';
import 'server_token_dialog.dart';

/// The Server groups section.
class TomSecretsServerGroupsSection extends TomStatefulWidget {
  /// The section.
  TomSecretsServerGroupsSection({super.key});

  @override
  State<TomSecretsServerGroupsSection> createState() => _GroupsState();
}

class _GroupsState extends TomState<TomSecretsServerGroupsSection> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsServerGroups _groups;
  TomSecretsTextRef? _error;
  TomSecretsTextRef? _notice;

  @override
  void initState() {
    super.initState();
    _groups = TomSecretsServerGroups(
      context.read<TomSecretsServiceConnection>(),
    )..addListener(_changed);
    unawaited(_load().then((_) => _takeHandoff()));
  }

  /// A step of the setup assistant that opened this screen (tsm_next11b1):
  /// the members' security profile of a group there is ("Security
  /// profile…" with the setup's profile chosen); its enrollment policy for
  /// a group there is, else a new group, the
  /// dialog filled with the setup's values; a step that names a rule too
  /// ("Create the group and its policy") goes on to the new group's
  /// policy.
  Future<void> _takeHandoff() async {
    if (!mounted) return;
    final handoff = context.read<TomSecretsSetupHandoffs?>()?.take(
      TomSecretsSetupScreen.serverGroups,
    );
    if (handoff == null) return;
    final name = handoff.first(['group']);
    if (handoff.action == TomSecretsSetupHandoff.profile) {
      final group = _groups.groups.where((g) => g.group == name).firstOrNull;
      if (group != null) {
        await _profile(group, profile: handoff.values['securityProfile']);
      }
      return;
    }
    if (handoff.action == TomSecretsSetupHandoff.policy) {
      final group = _groups.groups.where((g) => g.group == name).firstOrNull;
      if (group != null) {
        await _policy(group, handoff: handoff);
        return;
      }
    }
    final made = await _create(handoff: handoff);
    if (made == null || handoff.values[TomSecretsSetupHandoff.rule] == null) {
      return;
    }
    final group = _groups.groups.where((g) => g.group == made).firstOrNull;
    if (group != null && mounted) await _policy(group, handoff: handoff);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _groups
      ..removeListener(_changed)
      ..dispose();
    super.dispose();
  }

  Future<void> _load() => _run(_groups.load);

  /// Runs [step], showing a refusal as the section's error.
  Future<bool> _run(Future<void> Function() step) async {
    try {
      await step();
      return true;
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _notice = null;
        });
      }
      return false;
    }
  }

  void _say(TomSecretsTextRef notice) => setState(() {
    _notice = notice;
    _error = null;
  });

  /// "New server group…": its name, vaults, relays and whether members
  /// write; then its control location.
  /// The group created, or null.
  Future<String?> _create({TomSecretsSetupHandoff? handoff}) async {
    final available = context.read<TomSecretsSession>().listedVaultNames;
    final made = await TomDialogs.showDialog<_NewGroup>(
      context: context,
      builder: (_) => _NewGroupDialog(
        available,
        name: handoff?.first(['group']),
        vaults: [
          ...?handoff?.first(['vault'])?.split(','),
        ],
      ),
    );
    if (made == null || !mounted) return null;
    final control = await showTomSecretsControlLocationDialog(
      context,
      appRepositories: TomSecretsServiceAppRepositories(
        context.read<TomSecretsServiceConnection>(),
      ),
      device: made.group,
      repositories: context.read<TomSecretsSession>().listedVaultRepositories,
    );
    if (control == null) return null;
    final ok = await _run(
      () => _groups.create(
        made.group,
        vaults: made.vaults,
        control: control,
        relays: made.relays,
        writable: made.writable,
        store: made.store,
        storeIdentity: made.storeIdentity,
      ),
    );
    if (ok && mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.createdMessage',
          params: {'group': made.group},
        ),
      );
    }
    return ok ? made.group : null;
  }

  Future<void> _vaults(TomSecretsServerGroupRow g) async {
    final available = context.read<TomSecretsSession>().listedVaultNames;
    final chosen = await TomDialogs.showDialog<List<String>>(
      context: context,
      builder: (_) => _VaultsDialog(g, available),
    );
    if (chosen == null || !mounted) return;
    await _run(() => _groups.setVaults(g.group, chosen));
  }

  Future<void> _members(TomSecretsServerGroupRow g) async {
    List<TomSecretsServerGroupMember> members = const [];
    if (!await _run(() async => members = await _groups.members(g.group))) {
      return;
    }
    if (!mounted) return;
    final chosen = await TomDialogs.showDialog<_MemberAction>(
      context: context,
      builder: (_) => _MembersDialog(g, members),
    );
    if (chosen == null || !mounted) return;
    switch (chosen.action) {
      case 'remove':
        await _remove(g, chosen.device);
      case 'token':
        await _memberToken(g, chosen.device);
      case 'clearToken':
        final ok = await _run(
          () => _groups.clearMemberToken(g.group, chosen.device),
        );
        if (ok && mounted) {
          _say(
            tomSecretsRef(
              'serverGroups.tokenClearedMessage',
              params: {'device': chosen.device},
            ),
          );
        }
    }
  }

  Future<void> _remove(TomSecretsServerGroupRow g, String remove) async {
    var done = false;
    final bool ok;
    try {
      done = await _groups.removeMember(g.group, remove);
      ok = true;
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      // No other trusted device approves it: the device list's Revoke asks
      // for the master password, which does.
      setState(() {
        _notice = null;
        _error = e.details['reason'] == 'password_needed'
            ? tomSecretsRef(
                'serverGroups.passwordNeededMessage',
                params: {'device': remove},
              )
            : tomSecretsDescribeAdminError(e);
      });
      return;
    }
    if (ok && mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.removedMessage',
          params: {'device': remove, 'group': g.group, 'done': done},
        ),
      );
    }
  }

  /// "Its own token…" on a member (protocol.md 6.28): the guide to its
  /// fine-grained token, checked by the service and sealed to it in the
  /// group's key file.
  Future<void> _memberToken(TomSecretsServerGroupRow g, String device) async {
    final chosen = await showTomSecretsServerTokenDialog(
      context,
      host: device,
      repositories: g.tokenRepositories,
      readOnly: g.readOnly,
      keep: (token, allowWrite) => _groups.keepMemberToken(
        g.group,
        device,
        token,
        allowWrite: allowWrite,
      ),
    );
    if (chosen != null && mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.tokenKeptMessage',
          params: {'device': device, 'group': g.group},
        ),
      );
    }
  }

  /// "Control location…" on a group (protocol.md 6.28): its key file moved,
  /// the members following at their next fetch.
  Future<void> _moveControl(TomSecretsServerGroupRow g) async {
    final choice = await showTomSecretsControlLocationDialog(
      context,
      appRepositories: TomSecretsServiceAppRepositories(
        context.read<TomSecretsServiceConnection>(),
      ),
      device: g.group,
      repositories: context.read<TomSecretsSession>().listedVaultRepositories,
      current: g.control,
    );
    if (choice == null || !mounted) return;
    try {
      await _groups.moveControl(g.group, choice);
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      final members = [
        for (final m in (e.details['members'] as List? ?? const [])) '$m',
      ];
      setState(() {
        _notice = null;
        _error = members.isNotEmpty
            ? tomSecretsRef(
                'serverGroups.moveTokenMessage',
                params: {
                  'members': members,
                  'repositories': [
                    for (final r
                        in (e.details['repositories'] as List? ?? const []))
                      '$r',
                  ],
                },
              )
            : tomSecretsDescribeAdminError(e);
      });
      return;
    }
    if (mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.movedMessage',
          params: {'group': g.group, 'control': choice.control},
        ),
      );
    }
  }

  /// **[D]** "Enrollment policy…" (protocol.md 6.27, E4): who joins the
  /// group by their platform identity, signed by this device; or removed.
  Future<void> _policy(
    TomSecretsServerGroupRow g, {
    TomSecretsSetupHandoff? handoff,
  }) async {
    final chosen = await TomDialogs.showDialog<_PolicyChoice>(
      context: context,
      builder: (_) => _PolicyDialog(
        g,
        rule: handoff?.first([TomSecretsSetupHandoff.rule]),
        max: handoff?.first([TomSecretsSetupHandoff.max]),
        staleAfter: handoff?.first([TomSecretsSetupHandoff.staleAfter]),
      ),
    );
    if (chosen == null || !mounted) return;
    String? id;
    final ok = await _run(
      () async => id = await _groups.setPolicy(g.group, chosen.spec),
    );
    if (ok && mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.policy.savedMessage',
          params: {'group': g.group, 'policy': id},
        ),
      );
    }
  }

  /// "Security profile…" (protocol.md 6.12, 6.28): the profile every
  /// member of [g] takes; [profile], when one of the three, chosen first
  /// (the setup assistant's). A development profile with the master
  /// password typed again; the vaults it may not serve leave the group.
  Future<void> _profile(TomSecretsServerGroupRow g, {String? profile}) async {
    const profiles = {'production', 'dev-server', 'dev-workstation'};
    final answer =
        await TomDialogs.showDialog<({String profile, String password})>(
          context: context,
          builder: (_) => TomSecretsSecurityProfileDialog(
            device: g.group,
            group: true,
            profile: profiles.contains(profile) ? profile! : g.profile,
          ),
        );
    if (answer == null || !mounted) return;
    var removed = const <String>[];
    final ok = await _run(
      () async => removed = await _groups.setProfile(
        g.group,
        answer.profile,
        password: answer.profile == 'production' ? null : answer.password,
      ),
    );
    if (ok && mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.profile.savedMessage',
          params: {
            'group': g.group,
            'profile': answer.profile,
            'removed': removed,
          },
        ),
      );
    }
  }

  Future<void> _token(TomSecretsServerGroupRow g) async {
    final ttl = await TomDialogs.showDialog<Duration>(
      context: context,
      builder: (_) => _TokenLifeDialog(g.group),
    );
    if (ttl == null || !mounted) return;
    ({String token, DateTime expires})? made;
    if (!await _run(
      () async => made = await _groups.token(g.group, ttl: ttl),
    )) {
      return;
    }
    if (!mounted) return;
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (_) => _ShowSecretDialog(
        dialogId: tomSecretsId('serverGroups.token.tokenDialog'),
        explanationId: tomSecretsId('serverGroups.token.explanationText'),
        params: {
          'group': g.group,
          'expires': tomSecretsShortTime(made!.expires),
        },
        secret: made!.token,
        fieldKey: const Key('tsm-group-token-text'),
      ),
    );
  }

  Future<void> _bundle(TomSecretsServerGroupRow g) async {
    String? text;
    if (!await _run(() async => text = await _groups.bundle(g.group))) return;
    if (!mounted) return;
    await TomDialogs.showDialog<void>(
      context: context,
      builder: (_) => _ShowSecretDialog(
        dialogId: tomSecretsId('serverGroups.bundle.bundleDialog'),
        explanationId: tomSecretsId('serverGroups.bundle.explanationText'),
        params: {'group': g.group},
        secret: text!,
        fieldKey: const Key('tsm-group-bundle-text'),
      ),
    );
  }

  Future<void> _answer(TomSecretsEnrollmentRequest r, bool approve) async {
    final ok = await _run(
      () => _groups.answer(r.group, r.id, approve: approve),
    );
    if (ok && mounted) {
      _say(
        tomSecretsRef(
          'serverGroups.answeredMessage',
          params: {'device': r.device, 'group': r.group, 'approved': approve},
        ),
      );
    }
  }

  Future<void> _admit() async {
    final text = await TomDialogs.showDialog<String>(
      context: context,
      builder: (_) => _AdmitDialog(),
    );
    if (text == null || !mounted) return;
    String? group;
    try {
      final ok = await _run(() async => group = await _groups.admit(text));
      if (ok && mounted) {
        _say(
          tomSecretsRef(
            'serverGroups.admittedMessage',
            params: {'group': group},
          ),
        );
      }
    } on FormatException {
      setState(() => _error = tomSecretsRef('serverGroups.noRequestMessage'));
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final groups = _groups.groups;
    final requests = _groups.requests;
    return TomSecretsSection(
      key: const Key('tsm-server-groups'),
      title: TomCtr.text(
        TomCtr.resolvePath(
          'serverGroups.serverGroupsSection',
          TomScope.current,
        ),
        'title',
      ),
      icon: Icons.dns_rounded,
      children: [
        TomText(
          tomId: 'serverGroups.introText',
          style: theme.textTheme.bodySmall,
        ),
        SizedBox(height: TomSecretsSpacing.s),
        if (groups.isEmpty)
          TomText(
            tomId: 'serverGroups.noneText',
            style: theme.textTheme.bodySmall,
          ),
        for (final g in groups) ...[
          ListTile(
            key: Key('tsm-group-${g.group}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.workspaces_outline),
            title: Text(g.group),
            subtitle: TomText(
              tomId: 'serverGroups.groupText',
              params: {
                'members': g.members,
                'vaults': g.vaults,
                'control': g.control,
                'moving': g.movingFrom != null,
                'followed': g.followed.length,
                'policy': g.policy,
                'profile': g.profile,
                'store': g.store == null
                    ? null
                    : '${g.store!.server} (${g.store!.client}/'
                          '${g.store!.realm})',
              },
            ),
          ),
          // The group's actions under its line: as a ListTile's trailing they
          // wrap outside the tile, where a tap cannot reach them.
          Padding(
            padding: EdgeInsetsDirectional.only(
              start: TomSecretsSpacing.xl,
              bottom: TomSecretsSpacing.s,
            ),
            child: Wrap(
              spacing: TomSecretsSpacing.xs,
              runSpacing: TomSecretsSpacing.xs,
              children: [
                TomTextButton(
                  tomId: 'serverGroups.membersButton',
                  key: Key('tsm-group-members-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.membersButton',
                    () => unawaited(_members(g)),
                  ),
                ),
                TomTextButton(
                  tomId: 'serverGroups.vaultsButton',
                  key: Key('tsm-group-vaults-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.vaultsButton',
                    () => unawaited(_vaults(g)),
                  ),
                ),
                TomTextButton(
                  tomId: 'serverGroups.tokenButton',
                  key: Key('tsm-group-token-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.tokenButton',
                    () => unawaited(_token(g)),
                  ),
                ),
                TomTextButton(
                  tomId: 'serverGroups.bundleButton',
                  key: Key('tsm-group-bundle-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.bundleButton',
                    () => unawaited(_bundle(g)),
                  ),
                ),
                TomTextButton(
                  tomId: 'serverGroups.policyButton',
                  key: Key('tsm-group-policy-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.policyButton',
                    () => unawaited(_policy(g)),
                  ),
                ),
                TomTextButton(
                  tomId: 'serverGroups.profileButton',
                  key: Key('tsm-group-profile-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.profileButton',
                    () => unawaited(_profile(g)),
                  ),
                ),
                TomTextButton(
                  tomId: 'serverGroups.controlButton',
                  key: Key('tsm-group-control-${g.group}'),
                  onPressed: _actions.trigger(
                    'serverGroups.controlButton',
                    () => unawaited(_moveControl(g)),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (requests.isNotEmpty) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'serverGroups.requestsText',
            style: theme.textTheme.titleSmall,
          ),
          for (final r in requests)
            ListTile(
              key: Key('tsm-group-request-${r.id}'),
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.how_to_reg_outlined),
              title: TomText(
                tomId: 'serverGroups.requestText',
                params: {'device': r.device, 'group': r.group},
              ),
              subtitle: TomText(
                tomId: 'serverGroups.requestDetailsText',
                params: {
                  'words': r.words,
                  'token': r.proof == 'token',
                  'platform': r.platform,
                  // The way the request came (protocol.md 6.27).
                  'viaStore': r.via == 'store',
                  'viaControl': r.via == 'control',
                  'viaMailbox': r.via == 'mailbox',
                  'viaFile': r.via == 'file',
                  // E4: the policy that covers it and what its proof showed.
                  'covered': r.covered,
                  'policy': r.policy,
                  'shows': r.shows.isEmpty
                      ? null
                      : [
                          for (final MapEntry(:key, :value) in r.shows.entries)
                            '$key=$value',
                        ].join(', '),
                },
              ),
              trailing: Wrap(
                spacing: TomSecretsSpacing.xs,
                runSpacing: TomSecretsSpacing.xs,
                children: [
                  TomFilledButton(
                    tomId: 'serverGroups.approveButton',
                    key: Key('tsm-group-approve-${r.id}'),
                    onPressed: _actions.trigger(
                      'serverGroups.approveButton',
                      () => unawaited(_answer(r, true)),
                    ),
                  ),
                  TomTextButton(
                    tomId: 'serverGroups.refuseButton',
                    key: Key('tsm-group-refuse-${r.id}'),
                    onPressed: _actions.trigger(
                      'serverGroups.refuseButton',
                      () => unawaited(_answer(r, false)),
                    ),
                  ),
                ],
              ),
            ),
        ],
        if (_notice case final notice?)
          Text(
            tomSecretsText(notice),
            key: const Key('tsm-groups-notice'),
            style: theme.textTheme.bodySmall,
          ),
        if (_error case final error?)
          TomSecretsErrorText(
            tomSecretsText(error),
            textKey: const Key('tsm-groups-error'),
          ),
        SizedBox(height: TomSecretsSpacing.s),
        Wrap(
          spacing: TomSecretsSpacing.s,
          runSpacing: TomSecretsSpacing.s,
          children: [
            TomOutlinedButton(
              tomId: 'serverGroups.newButton',
              key: const Key('tsm-group-new'),
              onPressed: _actions.trigger(
                'serverGroups.newButton',
                () => unawaited(_create()),
              ),
            ),
            TomOutlinedButton(
              tomId: 'serverGroups.admitButton',
              key: const Key('tsm-group-admit'),
              onPressed: _actions.trigger(
                'serverGroups.admitButton',
                () => unawaited(_admit()),
              ),
            ),
            TomTextButton(
              tomId: 'serverGroups.refreshButton',
              key: const Key('tsm-groups-refresh'),
              onPressed: _actions.trigger(
                'serverGroups.refreshButton',
                () => unawaited(_load()),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// A short local date and time.
String tomSecretsShortTime(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-'
    '${t.day.toString().padLeft(2, '0')} '
    '${t.hour.toString().padLeft(2, '0')}:'
    '${t.minute.toString().padLeft(2, '0')}';

typedef _NewGroup = ({
  String group,
  List<String> vaults,
  List<String> relays,
  bool writable,
  TomSecretsGroupStore? store,
  String? storeIdentity,
});

/// The group id's form (protocol.md 6.28).
final _groupId = RegExp(r'^[a-z0-9][a-z0-9-]{2,31}$');

class _NewGroupDialog extends TomStatefulWidget {
  _NewGroupDialog(this.available, {this.name, this.vaults = const []});

  final List<String> available;

  /// The name filled in (the setup assistant's group).
  final String? name;

  /// The vaults chosen first (the setup assistant's), those listed.
  final List<String> vaults;

  @override
  State<_NewGroupDialog> createState() => _NewGroupState();
}

class _NewGroupState extends TomState<_NewGroupDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _name = TextEditingController(text: widget.name ?? '');
  final _relays = TextEditingController();
  late final _chosen = <String>{
    for (final v in widget.vaults)
      if (widget.available.contains(v)) v,
  };
  bool _writable = false;

  // The tsm server machines post their requests to (protocol.md 6.27).
  bool _onServer = false;
  final _serverAddress = TextEditingController();
  final _client = TextEditingController();
  final _realm = TextEditingController();
  final _serverKey = TextEditingController();
  TomSecretsServerIdentity? _server;
  bool _wordsConfirmed = false;
  bool _reading = false;
  TomSecretsTextRef? _error;

  @override
  void dispose() {
    _name.dispose();
    _relays.dispose();
    _serverAddress.dispose();
    _client.dispose();
    _realm.dispose();
    _serverKey.dispose();
    super.dispose();
  }

  /// Reads the tsm server's identity (or takes the key pasted) and shows
  /// its words to compare, as the New vault dialog does.
  Future<void> _readServer() async {
    setState(() {
      _reading = true;
      _server = null;
      _wordsConfirmed = false;
      _error = null;
    });
    try {
      final server = await tomSecretsServerIdentityAt(
        _serverAddress.text,
        given: _serverKey.text,
      );
      if (mounted) setState(() => _server = server);
    } on ArgumentError catch (e) {
      if (mounted) setState(() => _error = tomSecretsNewVaultRefusal(e));
    } finally {
      if (mounted) setState(() => _reading = false);
    }
  }

  /// The server chosen, once its words are confirmed and the client and
  /// realm named; null otherwise.
  TomSecretsGroupStore? get _store {
    final server = tomSecretsServerAddress(_serverAddress.text);
    final client = _client.text.trim();
    final realm = _realm.text.trim();
    if (!_onServer ||
        server == null ||
        _server == null ||
        !_wordsConfirmed ||
        client.isEmpty ||
        realm.isEmpty) {
      return null;
    }
    return (server: server, client: client, realm: realm);
  }

  @override
  Widget buildContent(BuildContext context) {
    final name = _name.text.trim();
    return TomAlertDialog(
      tomId: 'serverGroups.create.newGroupDialog',
      key: const Key('tsm-group-new-dialog'),
      content: SizedBox(
        width: 520,
        // The tsm server's fields make it taller than a small window.
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TomText(tomId: 'serverGroups.create.explanationText'),
              TomTextField(
                tomId: 'serverGroups.create.nameField',
                key: const Key('tsm-group-new-name'),
                controller: _name,
                onChanged: (_) => setState(() {}),
              ),
              SizedBox(height: TomSecretsSpacing.s),
              for (final v in widget.available)
                TomCheckboxListTile(
                  tomId: 'serverGroups.create.vaultCheckbox',
                  params: {'name': v},
                  key: Key('tsm-group-new-vault-$v'),
                  dense: true,
                  value: _chosen.contains(v),
                  onChanged: (on) => setState(() {
                    if (on ?? false) {
                      _chosen.add(v);
                    } else {
                      _chosen.remove(v);
                    }
                  }),
                ),
              TomTextField(
                tomId: 'serverGroups.create.relaysField',
                key: const Key('tsm-group-new-relays'),
                controller: _relays,
              ),
              TomSwitchListTile(
                tomId: 'serverGroups.create.writableSwitch',
                key: const Key('tsm-group-new-writable'),
                contentPadding: EdgeInsets.zero,
                value: _writable,
                onChanged: (v) => setState(() => _writable = v),
              ),
              TomSwitchListTile(
                tomId: 'serverGroups.create.storeSwitch',
                key: const Key('tsm-group-new-store'),
                contentPadding: EdgeInsets.zero,
                value: _onServer,
                onChanged: (v) => setState(() => _onServer = v),
              ),
              if (_onServer) ...[
                TomText(tomId: 'serverGroups.create.storeText'),
                TomSecretsServerFields(
                  address: _serverAddress,
                  client: _client,
                  realm: _realm,
                  serverKey: _serverKey,
                  server: _server,
                  confirmed: _wordsConfirmed,
                  enabled: true,
                  reading: _reading,
                  onChanged: () => setState(() {
                    _server = null;
                    _wordsConfirmed = false;
                    _error = null;
                  }),
                  onNameChanged: () => setState(() => _error = null),
                  onRead: _readServer,
                  onConfirmed: (v) => setState(() => _wordsConfirmed = v),
                ),
              ],
              if (_error case final error?)
                TomSecretsErrorText(
                  tomSecretsText(error),
                  textKey: const Key('tsm-group-new-error'),
                ),
            ],
          ),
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
          tomId: 'serverGroups.create.createButton',
          key: const Key('tsm-group-new-go'),
          onPressed: !_groupId.hasMatch(name) || (_onServer && _store == null)
              ? null
              : _actions.trigger(
                  'serverGroups.create.createButton',
                  () => Navigator.of(context).pop<_NewGroup>((
                    group: name,
                    vaults: [
                      for (final v in widget.available)
                        if (_chosen.contains(v)) v,
                    ],
                    relays: [
                      for (final r in _relays.text.split(RegExp(r'[\s,]+')))
                        if (r.isNotEmpty) r,
                    ],
                    writable: _writable,
                    store: _store,
                    storeIdentity: _store == null ? null : _server!.identity,
                  )),
                ),
        ),
      ],
    );
  }
}

class _VaultsDialog extends TomStatefulWidget {
  _VaultsDialog(this.group, this.available);

  final TomSecretsServerGroupRow group;
  final List<String> available;

  @override
  State<_VaultsDialog> createState() => _VaultsState();
}

class _VaultsState extends TomState<_VaultsDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _chosen = {...widget.group.vaults};

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'serverGroups.vaults.vaultsDialog',
    params: {'group': widget.group.group},
    key: const Key('tsm-group-vaults-dialog'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final v in {...widget.available, ...widget.group.vaults})
            TomCheckboxListTile(
              tomId: 'serverGroups.vaults.vaultCheckbox',
              params: {'name': v},
              key: Key('tsm-group-vault-$v'),
              dense: true,
              value: _chosen.contains(v),
              onChanged: (on) => setState(() {
                if (on ?? false) {
                  _chosen.add(v);
                } else {
                  _chosen.remove(v);
                }
              }),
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
        tomId: 'serverGroups.vaults.saveButton',
        key: const Key('tsm-group-vaults-save'),
        onPressed: _actions.trigger(
          'serverGroups.vaults.saveButton',
          () => Navigator.of(context).pop(_chosen.toList()..sort()),
        ),
      ),
    ],
  );
}

/// The members; a pop with a device name removes it.
/// What the Members dialog answers: the member and `remove`, `token` or
/// `clearToken`.
typedef _MemberAction = ({String device, String action});

class _MembersDialog extends TomStatelessWidget {
  _MembersDialog(this.group, this.members);

  final TomSecretsServerGroupRow group;
  final List<TomSecretsServerGroupMember> members;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    return TomAlertDialog(
      tomId: 'serverGroups.members.membersDialog',
      params: {'group': group.group},
      key: const Key('tsm-group-members-dialog'),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(tomId: 'serverGroups.members.explanationText'),
            if (members.isEmpty)
              TomText(tomId: 'serverGroups.members.noneText'),
            for (final m in members)
              ListTile(
                key: Key('tsm-group-member-${m.device}'),
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(m.device),
                subtitle: TomText(
                  tomId: 'serverGroups.members.memberText',
                  params: {
                    'removed': m.state == 'removed',
                    'compromised': m.state == 'compromised',
                    'added': m.added == null
                        ? null
                        : tomSecretsShortTime(m.added!),
                    'token': m.hasToken,
                    'repositories': m.tokenRepositories ?? const <String>[],
                    'expires': m.tokenExpires == null
                        ? null
                        : tomSecretsShortTime(m.tokenExpires!),
                  },
                ),
                trailing: m.active
                    ? Wrap(
                        spacing: TomSecretsSpacing.xs,
                        children: [
                          TomTextButton(
                            tomId: 'serverGroups.members.tokenButton',
                            key: Key('tsm-group-member-token-${m.device}'),
                            onPressed: actions.trigger(
                              'serverGroups.members.tokenButton',
                              () =>
                                  Navigator.of(context)
                                      .pop((device: m.device, action: 'token')),
                            ),
                          ),
                          if (m.hasToken)
                            TomTextButton(
                              tomId: 'serverGroups.members.clearTokenButton',
                              key: Key(
                                'tsm-group-member-clear-token-${m.device}',
                              ),
                              onPressed: actions.trigger(
                                'serverGroups.members.clearTokenButton',
                                () => Navigator.of(
                                  context,
                                ).pop((device: m.device, action: 'clearToken')),
                              ),
                            ),
                          TomTextButton(
                            tomId: 'serverGroups.members.removeButton',
                            key: Key('tsm-group-remove-${m.device}'),
                            onPressed: actions.trigger(
                              'serverGroups.members.removeButton',
                              () => Navigator.of(context)
                                  .pop((device: m.device, action: 'remove')),
                            ),
                          ),
                        ],
                      )
                    : null,
              ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'serverGroups.members.closeButton',
          key: const Key('tsm-group-members-close'),
          onPressed: actions.trigger(
            'serverGroups.members.closeButton',
            () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}

/// What the Enrollment policy dialog answers: the policy's settings, or
/// null to remove it.
typedef _PolicyChoice = ({Map<String, Object?>? spec});

class _PolicyDialog extends TomStatefulWidget {
  _PolicyDialog(this.group, {this.rule, this.max, this.staleAfter});

  final TomSecretsServerGroupRow group;

  /// The rule, the member limit and the hours of silence filled in (the
  /// setup assistant's `tsm groups policy`).
  final String? rule;
  final String? max;
  final String? staleAfter;

  @override
  State<_PolicyDialog> createState() => _PolicyState();
}

class _PolicyState extends TomState<_PolicyDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _rules = TextEditingController(text: widget.rule ?? '');
  late final _max = TextEditingController(text: widget.max ?? '10');
  late final _stale = TextEditingController(text: widget.staleAfter ?? '24');
  final _expires = TextEditingController();
  bool _autoscaling = false;
  bool? _confirm;

  @override
  void dispose() {
    _rules.dispose();
    _max.dispose();
    _stale.dispose();
    _expires.dispose();
    super.dispose();
  }

  /// The rules typed, one per line, or the refusal of the first that is
  /// none.
  ({List<TomSecretsEnrollRule> rules, TomSecretsTextRef? error}) get _parsed {
    final rules = <TomSecretsEnrollRule>[];
    final lines = _rules.text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().isEmpty) continue;
      try {
        rules.add(TomSecretsEnrollRule.parse(lines[i].trim()));
      } on TomSecretsEnrollmentException catch (e) {
        return (
          rules: const [],
          error: tomSecretsRef(
            'serverGroups.policy.ruleErrorMessage',
            params: {'line': i + 1, 'message': e.message},
          ),
        );
      }
    }
    return (rules: rules, error: null);
  }

  @override
  Widget buildContent(BuildContext context) {
    final parsed = _parsed;
    final max = int.tryParse(_max.text.trim());
    final stale = int.tryParse(_stale.text.trim());
    final expires = _expires.text.trim().isEmpty
        ? null
        : int.tryParse(_expires.text.trim());
    final confirm =
        _confirm ??
        TomSecretsEnrollPolicy.defaultConfirm(
          parsed.rules,
          autoscaling: _autoscaling,
        );
    final ready =
        parsed.error == null &&
        parsed.rules.isNotEmpty &&
        max != null &&
        max >= 1 &&
        stale != null &&
        stale >= 1 &&
        (_expires.text.trim().isEmpty || (expires != null && expires >= 1));
    return TomAlertDialog(
      tomId: 'serverGroups.policy.policyDialog',
      params: {'group': widget.group.group},
      key: const Key('tsm-group-policy-dialog'),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TomText(
                tomId: 'serverGroups.policy.explanationText',
                params: {'current': widget.group.policy},
              ),
              TomTextField(
                tomId: 'serverGroups.policy.rulesField',
                key: const Key('tsm-group-policy-rules'),
                controller: _rules,
                minLines: 3,
                maxLines: 8,
                onChanged: (_) => setState(() {}),
              ),
              if (parsed.error case final error?)
                TomSecretsErrorText(
                  tomSecretsText(error),
                  textKey: const Key('tsm-group-policy-error'),
                ),
              TomTextField(
                tomId: 'serverGroups.policy.maxField',
                key: const Key('tsm-group-policy-max'),
                controller: _max,
                onChanged: (_) => setState(() {}),
              ),
              TomTextField(
                tomId: 'serverGroups.policy.staleField',
                key: const Key('tsm-group-policy-stale'),
                controller: _stale,
                onChanged: (_) => setState(() {}),
              ),
              TomTextField(
                tomId: 'serverGroups.policy.expiresField',
                key: const Key('tsm-group-policy-expires'),
                controller: _expires,
                onChanged: (_) => setState(() {}),
              ),
              TomSwitchListTile(
                tomId: 'serverGroups.policy.autoscalingSwitch',
                key: const Key('tsm-group-policy-autoscaling'),
                contentPadding: EdgeInsets.zero,
                value: _autoscaling,
                onChanged: (v) => setState(() => _autoscaling = v),
              ),
              TomSwitchListTile(
                tomId: 'serverGroups.policy.confirmSwitch',
                key: const Key('tsm-group-policy-confirm'),
                contentPadding: EdgeInsets.zero,
                value: confirm,
                onChanged: (v) => setState(() => _confirm = v),
              ),
            ],
          ),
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
        if (widget.group.policy != null)
          TomTextButton(
            tomId: 'serverGroups.policy.removeButton',
            key: const Key('tsm-group-policy-remove'),
            onPressed: _actions.trigger(
              'serverGroups.policy.removeButton',
              () => Navigator.of(context).pop<_PolicyChoice>((spec: null)),
            ),
          ),
        TomFilledButton(
          tomId: 'serverGroups.policy.saveButton',
          key: const Key('tsm-group-policy-save'),
          onPressed: !ready
              ? null
              : _actions.trigger(
                  'serverGroups.policy.saveButton',
                  () => Navigator.of(context).pop<_PolicyChoice>((
                    spec: {
                      'rules': [for (final r in parsed.rules) r.toJson()],
                      'maxMembers': max,
                      'staleAfter': stale * 3600,
                      if (expires != null)
                        'expires': DateTime.now()
                            .toUtc()
                            .add(Duration(days: expires))
                            .toIso8601String(),
                      'confirm': confirm,
                      if (_autoscaling) 'autoscaling': true,
                    },
                  )),
                ),
        ),
      ],
    );
  }
}

class _TokenLifeDialog extends TomStatefulWidget {
  _TokenLifeDialog(this.group);

  final String group;

  @override
  State<_TokenLifeDialog> createState() => _TokenLifeState();
}

class _TokenLifeState extends TomState<_TokenLifeDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  Duration _ttl = const Duration(hours: 1);

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'serverGroups.token.lifeDialog',
    params: {'group': widget.group},
    key: const Key('tsm-group-token-life'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TomText(tomId: 'serverGroups.token.lifeText'),
          SizedBox(height: TomSecretsSpacing.s),
          Wrap(
            spacing: TomSecretsSpacing.s,
            children: [
              for (final (ttl, id) in [
                (
                  const Duration(minutes: 15),
                  tomSecretsId('serverGroups.token.quarterChip'),
                ),
                (
                  const Duration(hours: 1),
                  tomSecretsId('serverGroups.token.hourChip'),
                ),
                (
                  const Duration(days: 1),
                  tomSecretsId('serverGroups.token.dayChip'),
                ),
              ])
                TomChoiceChip(
                  tomId: id,
                  key: Key('tsm-group-token-ttl-${ttl.inMinutes}'),
                  selected: _ttl == ttl,
                  onSelected: (_) => setState(() => _ttl = ttl),
                ),
            ],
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
        tomId: 'serverGroups.token.makeButton',
        key: const Key('tsm-group-token-make'),
        onPressed: _actions.trigger(
          'serverGroups.token.makeButton',
          () => Navigator.of(context).pop(_ttl),
        ),
      ),
    ],
  );
}

/// A secret shown once (a token, a bundle), copied through the protected
/// clipboard.
class _ShowSecretDialog extends TomStatelessWidget {
  _ShowSecretDialog({
    required this.dialogId,
    required this.explanationId,
    required this.params,
    required this.secret,
    required this.fieldKey,
  });

  final String dialogId;
  final String explanationId;
  final Map<String, Object?> params;
  final String secret;
  final Key fieldKey;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final clipboard = context.read<TomSecretsHost>().clipboard;
    return TomAlertDialog(
      tomId: dialogId,
      params: params,
      key: const Key('tsm-group-secret-dialog'),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(tomId: explanationId, params: params),
            SizedBox(height: TomSecretsSpacing.s),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: SingleChildScrollView(
                child: SelectableText(
                  secret,
                  key: fieldKey,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: 'serverGroups.copyButton',
          key: const Key('tsm-group-secret-copy'),
          onPressed: actions.trigger(
            'serverGroups.copyButton',
            () => unawaited(clipboard.placeConcealed(secret)),
          ),
        ),
        TomFilledButton(
          tomId: 'serverGroups.closeButton',
          key: const Key('tsm-group-secret-close'),
          onPressed: actions.trigger(
            'serverGroups.closeButton',
            () => Navigator.of(context).pop(),
          ),
        ),
      ],
    );
  }
}

class _AdmitDialog extends TomStatefulWidget {
  _AdmitDialog();

  @override
  State<_AdmitDialog> createState() => _AdmitState();
}

class _AdmitState extends TomState<_AdmitDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: 'serverGroups.admit.admitDialog',
    key: const Key('tsm-group-admit-dialog'),
    content: SizedBox(
      width: 560,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TomText(tomId: 'serverGroups.admit.explanationText'),
          TomTextField(
            tomId: 'serverGroups.admit.requestField',
            key: const Key('tsm-group-admit-text'),
            controller: _text,
            minLines: 4,
            maxLines: 10,
            onChanged: (_) => setState(() {}),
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
        tomId: 'serverGroups.admit.admitButton',
        key: const Key('tsm-group-admit-go'),
        onPressed: _text.text.trim().isEmpty
            ? null
            : _actions.trigger(
                'serverGroups.admit.admitButton',
                () => Navigator.of(context).pop(_text.text),
              ),
      ),
    ],
  );
}
