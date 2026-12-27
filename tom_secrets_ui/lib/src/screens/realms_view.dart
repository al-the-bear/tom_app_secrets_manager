// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The device's realms in the app (protocol.md 6.15): several
/// primaries side by side, each with its own vaults, devices and master
/// password, as several accounts in one password manager.
///
/// - the rail's switcher: each realm's avatar in its colour with its lock
///   state, "All realms", and "Add a realm"; a realm's menu renames it,
///   makes it the default, removes it from this device or leaves it;
/// - the realm strip of the Unlock screen: unlock another realm;
/// - "Add a realm": a new primary, an existing one, a pairing into one, or
///   an invitation of a tsm server (online, or by files);
/// - the All realms view: every unlocked realm's entries and health
///   findings at once, the realm on every row.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../ports/desktop_ports.dart';
import '../state/all_realms.dart';
import '../state/pairing_invitation.dart';
import '../state/service_connection.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../state/token_renewal.dart';
import '../widgets/actions.dart';
import '../widgets/emergency_sheet_offer.dart';
import '../widgets/password_input.dart';
import '../widgets/selectable.dart' show TomSecretsErrorText;
import '../widgets/style.dart';
import 'all_realms_tabs.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import 'serve_realm_dialog.dart';
import '../app_resources.dart' show tomSecretsUiScope;

/// The colour of [realm]: its avatar in the switcher, its chip on rows.
Color tomSecretsRealmColour(String realm) => tomSecretsVaultColour(realm);

/// Whether [name] is a realm's local name (a-z, then a-z, 0-9, `_` and
/// `-`, at most 64).
bool tomSecretsIsRealmName(String name) =>
    RegExp(r'^[a-z][a-z0-9_-]{0,63}$').hasMatch(name);

/// The chip naming [realm] on a row, a prompt or a heading.
class TomSecretsRealmLabel extends StatelessWidget {
  /// The chip of [realm].
  const TomSecretsRealmLabel(this.realm, {super.key});

  /// The realm's name.
  final String realm;

  @override
  Widget build(BuildContext context) => TomSecretsChip(
    realm,
    key: Key('tsm-realm-label-$realm'),
    colour: tomSecretsRealmColour(realm),
    icon: Icons.account_circle_outlined,
  );
}

/// The realms in the rail: each realm (its colour and first letter, a lock
/// when locked), "All realms" with more than one, and "Add a realm".
class TomSecretsRealmSwitcher extends TomStatelessWidget {
  /// The switcher; [onAllRealms] shows the All realms view.
  TomSecretsRealmSwitcher({super.key, this.onAllRealms});

  /// Called when "All realms" is chosen.
  final VoidCallback? onAllRealms;

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final actions = TomSecretsActions();
    final realms = c.realms;
    // One realm: nothing to switch (Add a realm stands beside the shield).
    if (!c.hasRealms) return const SizedBox.shrink();
    return Column(
      key: const Key('tsm-realm-switcher'),
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final r in realms)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.xs),
            child: _RealmAvatar(
              realm: r,
              selected: !c.allRealms && r.name == c.realmName,
              onTap: actions.trigger(
                tomSecretsId('realms.switcher.realmTooltip'),
                () => tomSecretsGuarded2(context, () => c.selectRealm(r.name)),
              ),
              onMenu: () => tomSecretsRealmMenu(context, r),
            ),
          ),
        if (c.hasRealms)
          Padding(
            padding: EdgeInsets.only(bottom: TomSecretsSpacing.xs),
            child: TomTooltip(
              tomId: 'realms.switcher.allRealmsTooltip',
              child: InkWell(
                key: const Key('tsm-realm-all'),
                customBorder: const CircleBorder(),
                onTap: actions.trigger(
                  tomSecretsId('realms.switcher.allRealmsTooltip'),
                  () {
                    c.allRealms = true;
                    onAllRealms?.call();
                  },
                ),
                child: _Ring(
                  selected: c.allRealms,
                  child: TomSecretsAvatar(
                    icon: Icons.all_inclusive_rounded,
                    colour: tomSecretsSeed,
                    size: 30,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// "Add a realm" beside the app's shield in the rail: a device with one
/// realm shows no switcher, and the rail keeps its height.
class TomSecretsAddRealmButton extends TomStatelessWidget {
  /// The button.
  TomSecretsAddRealmButton({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    return TomIconButton(
      tomId: 'realms.switcher.addIconButton',
      key: const Key('tsm-realm-add'),
      visualDensity: VisualDensity.compact,
      icon: const Icon(Icons.person_add_alt_1_outlined, size: 18),
      onPressed: actions.trigger(
        tomSecretsId('realms.switcher.addIconButton'),
        () => tomSecretsAddRealmDialog(context),
      ),
    );
  }
}

class _Ring extends StatelessWidget {
  const _Ring({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(2),
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      border: Border.all(
        color: selected
            ? Theme.of(context).colorScheme.primary
            : Colors.transparent,
        width: 2,
      ),
    ),
    child: child,
  );
}

class _RealmAvatar extends TomStatelessWidget {
  _RealmAvatar({
    required this.realm,
    required this.selected,
    required this.onTap,
    required this.onMenu,
  });

  final TomSecretsRealm realm;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget buildContent(BuildContext context) {
    final colour = tomSecretsRealmColour(realm.name);
    return TomTooltip(
      tomId: 'realms.switcher.realmTooltip',
      params: {
        'name': realm.name,
        'isDefault': realm.isDefault,
        'locked': realm.locked,
      },
      child: InkWell(
        key: Key('tsm-realm-${realm.name}'),
        customBorder: const CircleBorder(),
        onTap: onTap,
        onLongPress: onMenu,
        onSecondaryTap: onMenu,
        child: _Ring(
          selected: selected,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor: colour,
                child: Text(
                  realm.name.substring(0, 1).toUpperCase(),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (realm.locked)
                Positioned(
                  right: -3,
                  bottom: -3,
                  child: Icon(
                    Icons.lock_rounded,
                    key: Key('tsm-realm-locked-${realm.name}'),
                    size: 13,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The realms above the Unlock screen: which realm is unlocked, and another
/// chosen to unlock it instead.
class TomSecretsRealmStrip extends TomStatelessWidget {
  /// The strip.
  TomSecretsRealmStrip({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    if (!c.hasRealms) return const SizedBox.shrink();
    return Column(
      key: const Key('tsm-realm-strip'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TomText(
          tomId: 'realms.strip.unlockText',
          params: {'realm': c.realmName},
          textAlign: TextAlign.center,
        ),
        SizedBox(height: TomSecretsSpacing.xs),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final r in c.realms)
              TomChoiceChip(
                tomId: 'realms.strip.realmChip',
                params: {'name': r.name, 'locked': r.locked},
                key: Key('tsm-realm-strip-${r.name}'),
                selected: r.name == c.realmName,
                avatar: Icon(
                  r.locked ? Icons.lock_rounded : Icons.lock_open_rounded,
                  size: 14,
                ),
                onSelected: (_) =>
                    unawaited(c.selectRealm(r.name).catchError((Object _) {})),
              ),
          ],
        ),
        SizedBox(height: TomSecretsSpacing.m),
      ],
    );
  }
}

/// Runs [f]; a refusal of the service is told as a notice.
Future<void> tomSecretsGuarded2(
  BuildContext context,
  Future<void> Function() f,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final texts = tomSecretsInScopeOf(context, TomTexts.new);
  try {
    await f();
  } on TomSecretsAdminException catch (e) {
    tomShowNotice(
      messenger,
      kind: 'realm',
      message: tomSecretsText(tomSecretsDescribeAdminError(e), texts),
    );
  }
}

/// A realm's menu (the switcher's avatar, held or right-clicked): rename,
/// make it the default, serve it through a tsm server, remove it from this
/// device, leave it.
Future<void> tomSecretsRealmMenu(
  BuildContext context,
  TomSecretsRealm realm,
) async {
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return;
  final at = RelativeRect.fromRect(
    Rect.fromPoints(
      box.localToGlobal(Offset.zero, ancestor: overlay),
      box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
    ),
    Offset.zero & overlay.size,
  );
  // A phone keeps its realms' names and its default (protocol.md 6.15).
  final handheld = context.read<TomSecretsHost>().handheld;
  final scope = ScopeCapture();
  final chosen = await showMenu<String>(
    context: context,
    position: at,
    items: scope.wrap0(
      () => <PopupMenuEntry<String>>[
        if (!handheld)
          TomPopupMenuItem(
            tomId: 'realms.menu.renameMenuItem',
            key: const Key('tsm-realm-menu-rename'),
            value: 'rename',
            enabled: !realm.isDefault,
            child: TomText(tomId: 'realms.menu.renameMenuItem'),
          ),
        if (!handheld)
          TomPopupMenuItem(
            tomId: 'realms.menu.defaultMenuItem',
            key: const Key('tsm-realm-menu-default'),
            value: 'default',
            enabled: !realm.isDefault,
            child: TomText(tomId: 'realms.menu.defaultMenuItem'),
          ),
        // [D] Its repositories served through a tsm server (protocol.md
        // 6.20); the phone has no such requests.
        if (!handheld)
          TomPopupMenuItem(
            tomId: 'realms.menu.serveMenuItem',
            key: const Key('tsm-realm-menu-serve'),
            value: 'serve',
            enabled: !realm.locked,
            child: TomText(tomId: 'realms.menu.serveMenuItem'),
          ),
        TomPopupMenuItem(
          tomId: 'realms.menu.removeMenuItem',
          key: const Key('tsm-realm-menu-remove'),
          value: 'remove',
          enabled: !realm.isDefault,
          child: TomText(tomId: 'realms.menu.removeMenuItem'),
        ),
        TomPopupMenuItem(
          tomId: 'realms.menu.leaveMenuItem',
          key: const Key('tsm-realm-menu-leave'),
          value: 'leave',
          enabled: !realm.isDefault,
          child: TomText(tomId: 'realms.menu.leaveMenuItem'),
        ),
      ],
    )(),
  );
  if (chosen == null || !context.mounted) return;
  switch (chosen) {
    case 'rename':
      await tomSecretsRenameRealmDialog(context, realm.name);
    case 'default':
      await tomSecretsDefaultRealmDialog(context, realm.name);
    case 'serve':
      await tomSecretsServeRealmDialog(context, realm.name);
    case 'remove':
      await tomSecretsRemoveRealmDialog(context, realm.name, leave: false);
    case 'leave':
      await tomSecretsRemoveRealmDialog(context, realm.name, leave: true);
  }
}

/// "Rename…": the realm's new local name; it is locked afterwards.
Future<void> tomSecretsRenameRealmDialog(
  BuildContext context,
  String name,
) async {
  final c = context.read<TomSecretsServiceConnection>();
  await TomDialogs.showDialog<void>(
    context: context,
    builder: (_) => tomSecretsUiScope.runInScope(
      () => _RealmFormDialog(
        dialogId: tomSecretsId('realms.rename.renameDialog'),
        params: {'name': name},
        goId: tomSecretsId('realms.rename.renameButton'),
        explanationId: tomSecretsId('realms.rename.explanationText'),
        nameField: true,
        run: (form) async {
          final to = form.name;
          await c.request('realm.rename', {'realm': name, 'to': to});
          await c.refreshStatus();
          return null;
        },
      ),
    ),
  );
}

/// "Make it the default realm…": every realm is locked, the states move
/// with a backup and the service stops; the app starts it again.
Future<void> tomSecretsDefaultRealmDialog(
  BuildContext context,
  String name,
) async {
  final c = context.read<TomSecretsServiceConnection>();
  await TomDialogs.showDialog<void>(
    context: context,
    builder: (_) => tomSecretsUiScope.runInScope(
      () => _RealmFormDialog(
        dialogId: tomSecretsId('realms.makeDefault.defaultDialog'),
        params: {'name': name},
        goId: tomSecretsId('realms.makeDefault.defaultButton'),
        explanationId: tomSecretsId('realms.makeDefault.explanationText'),
        run: (_) async {
          final answer = await c.request('realm.default', {'realm': name});
          if (answer['restart'] == true) {
            await tomSecretsStartAgain(c);
          }
          return null;
        },
      ),
    ),
  );
}

/// After `realm.default` the service stops: once its connection dropped,
/// it is started again (and attached).
Future<void> tomSecretsStartAgain(TomSecretsServiceConnection c) async {
  for (var i = 0; i < 100; i++) {
    if (c.phase != TomSecretsConnectionPhase.attached) break;
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  await c.startService();
}

/// "Remove from this device…" ([leave] false) or "Leave this realm…"
/// ([leave] true), after the realm's own master password.
Future<void> tomSecretsRemoveRealmDialog(
  BuildContext context,
  String name, {
  required bool leave,
}) async {
  final c = context.read<TomSecretsServiceConnection>();
  final messenger = ScaffoldMessenger.maybeOf(context);
  final texts = tomSecretsInScopeOf(context, TomTexts.new);
  await TomDialogs.showDialog<void>(
    context: context,
    builder: (_) => tomSecretsUiScope.runInScope(
      () => _RealmFormDialog(
        dialogId: leave
            ? tomSecretsId('realms.leave.leaveDialog')
            : tomSecretsId('realms.remove.removeDialog'),
        params: {'name': name},
        goId: leave
            ? tomSecretsId('realms.leave.leaveButton')
            : tomSecretsId('realms.remove.removeButton'),
        explanationId: leave
            ? tomSecretsId('realms.leave.explanationText')
            : tomSecretsId('realms.remove.explanationText'),
        passwordField: true,
        run: (form) async {
          final answer = await c.requestSealed(
            leave ? 'realm.leave' : 'realm.remove',
            fields: {'realm': name},
            sealed: {'password': utf8.encode(form.password)},
          );
          if (c.realm == name) await c.selectRealm(null);
          await c.refreshStatus();
          // A phone keeps no approver key: an approver of the realm revokes
          // it there.
          if (answer['approverRevokes'] == true) {
            tomShowNotice(
              messenger,
              kind: 'realm-left',
              message: tomSecretsText(
                tomSecretsRef(
                  'realms.leave.approverRevokesMessage',
                  params: {'name': name},
                ),
                texts,
              ),
            );
          }
          return null;
        },
      ),
    ),
  );
}

/// What a realm form holds when it is sent.
typedef _RealmForm = ({String name, String password});

/// A small form of the realm requests: an explanation, a name and a
/// password field as asked, the button that runs it, the refusal shown.
class _RealmFormDialog extends TomStatefulWidget {
  _RealmFormDialog({
    required this.dialogId,
    required this.params,
    required this.goId,
    required this.explanationId,
    required this.run,
    this.nameField = false,
    this.passwordField = false,
  });

  final String dialogId;
  final Map<String, Object?> params;
  final String goId;
  final String explanationId;
  final bool nameField;
  final bool passwordField;
  final Future<TomSecretsTextRef?> Function(_RealmForm form) run;

  @override
  State<_RealmFormDialog> createState() => _RealmFormState();
}

class _RealmFormState extends TomState<_RealmFormDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TextEditingController _name = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _busy = false;
  TomSecretsTextRef? _error;

  bool get _ready =>
      (!widget.nameField || tomSecretsIsRealmName(_name.text.trim())) &&
      (!widget.passwordField || _password.text.isNotEmpty);

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final note = await widget.run((
        name: _name.text.trim(),
        password: _password.text,
      ));
      if (!mounted) return;
      if (note != null) {
        setState(() {
          _error = note;
          _busy = false;
        });
        return;
      }
      Navigator.of(context).pop();
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _error = tomSecretsDescribeAdminError(e);
          _busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) => TomAlertDialog(
    tomId: widget.dialogId,
    params: widget.params,
    key: const Key('tsm-realm-form'),
    content: SizedBox(
      width: 480,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TomText(tomId: widget.explanationId, params: widget.params),
          if (widget.nameField) ...[
            SizedBox(height: TomSecretsSpacing.s),
            TomTextField(
              tomId: 'realms.add.nameField',
              key: const Key('tsm-realm-form-name'),
              controller: _name,
              enabled: !_busy,
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (widget.passwordField) ...[
            SizedBox(height: TomSecretsSpacing.s),
            TomSecretsPasswordInput(
              tomId: 'realms.add.passwordField',
              fieldKey: const Key('tsm-realm-form-password'),
              controller: _password,
              enabled: !_busy,
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (_error != null) ...[
            SizedBox(height: TomSecretsSpacing.s),
            TomSecretsErrorText(
              tomSecretsText(_error!),
              textKey: const Key('tsm-realm-form-error'),
            ),
          ],
        ],
      ),
    ),
    actions: [
      TomTextButton(
        tomId: 'common.cancelButton',
        onPressed: _busy
            ? null
            : _actions.trigger(
                'common.cancelButton',
                () => Navigator.of(context).pop(),
              ),
      ),
      TomFilledButton(
        tomId: widget.goId,
        params: widget.params,
        key: const Key('tsm-realm-form-go'),
        onPressed: _busy || !_ready ? null : _actions.trigger(widget.goId, _go),
      ),
    ],
  );
}

/// The ways "Add a realm" adds one.
enum TomSecretsAddRealmWay {
  /// A new primary (`realm.create`).
  create,

  /// An existing primary (`realm.add`).
  existing,

  /// A pairing with another device into one of its realms (`realm.pair`).
  pair,

  /// An invitation of a tsm server (`invite.redeem`; by files
  /// `invite.admission` and `invite.import`).
  invitation,

  /// **[D]** A new realm on a tsm server this device is a client admin of
  /// (`realm.create` with `server`, protocol.md 6.18).
  server,
}

/// **[D]** The tsm servers and clients of [realms] (those whose primary is
/// on a tsm server): where this device may make a further realm as the
/// client's admin, each once, in the realms' order.
List<({String address, String client})> tomSecretsRealmServers(
  List<TomSecretsRealm> realms,
) {
  final out = <({String address, String client})>[];
  for (final r in realms) {
    if (r.kind != 'tsm') continue;
    final TomSecretsTsmLocator at;
    try {
      at = TomSecretsTsmLocator.parse(r.locator);
    } on TomSecretsLocatorException {
      continue;
    }
    final server = (address: at.serverAddress, client: at.client);
    if (!out.contains(server)) out.add(server);
  }
  return out;
}

/// "Add a realm" ([way] preselected): a new or an existing primary, a
/// pairing into one, or an invitation of a tsm server. The realm added is
/// worked in afterwards.
Future<void> tomSecretsAddRealmDialog(
  BuildContext context, {
  TomSecretsAddRealmWay way = TomSecretsAddRealmWay.create,
  String? link,
}) {
  // The session of the realm worked in, where there is one: after joining a
  // realm by invitation its emergency sheet is offered from it.
  TomSecretsSession? session;
  try {
    session = context.read<TomSecretsSession>();
  } on ProviderNotFoundException {
    session = null;
  }
  return TomDialogs.showDialog<void>(
    context: context,
    // Built later, outside the caller's scope (the phone's realm sheet, a
    // link the OS opened): this package's own scope, where its texts are.
    builder: (_) => tomSecretsUiScope.runInScope(
      () => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(
            value: context.read<TomSecretsServiceConnection>(),
          ),
          Provider.value(value: context.read<TomSecretsHost>()),
        ],
        child: TomSecretsAddRealmDialog(
          way: link != null ? TomSecretsAddRealmWay.invitation : way,
          session: session,
          link: link,
        ),
      ),
    ),
  );
}

/// The "Add a realm" dialog.
class TomSecretsAddRealmDialog extends TomStatefulWidget {
  /// The dialog, [way] preselected.
  TomSecretsAddRealmDialog({
    super.key,
    this.way = TomSecretsAddRealmWay.create,
    this.session,
    this.link,
  });

  /// The way preselected.
  final TomSecretsAddRealmWay way;

  /// **[D]** An invitation link opened by the OS (`tsm-invite:`), filled in;
  /// null: none.
  final String? link;

  /// The session of the realm worked in (the realm joined by invitation is
  /// worked in afterwards): its emergency sheet is offered; null: none.
  final TomSecretsSession? session;

  @override
  State<TomSecretsAddRealmDialog> createState() => _AddRealmState();
}

class _AddRealmState extends TomState<TomSecretsAddRealmDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  // A phone adds a realm by pairing, an invitation or on a server it is a
  // client admin of (protocol.md 6.15).
  late final bool _handheld = context.read<TomSecretsHost>().handheld;
  late TomSecretsAddRealmWay _way =
      _handheld && widget.way == TomSecretsAddRealmWay.create
      ? TomSecretsAddRealmWay.pair
      : widget.way;
  final TextEditingController _name = TextEditingController();
  final TextEditingController _location = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final TextEditingController _again = TextEditingController();
  final TextEditingController _token = TextEditingController();
  final TextEditingController _pairing = TextEditingController();
  final TextEditingController _address = TextEditingController();
  late final TextEditingController _link = TextEditingController(
    text: widget.link ?? '',
  );
  final TextEditingController _code = TextEditingController();
  final TextEditingController _reach = TextEditingController();
  final TextEditingController _repository = TextEditingController();
  Uint8List? _keyFile;

  /// The server's words as `invite.server` answered them for the link
  /// [_wordsFor], or null before the check.
  String? _serverWords;
  String? _wordsFor;

  /// The user compared the server's words with the owner's: the same.
  bool _wordsSame = false;

  /// The first realm's storage the device asks for (`local`, `github`), or
  /// null: as the invitation and the client's policy have it.
  String? _storage;

  /// Whether the realm was joined by invitation or made on a server (its
  /// emergency sheet is offered then).
  bool _joined = false;

  /// **[D]** The tsm server and client a realm is made on, its realms and
  /// policy as `serverRealm.list` answered them (null while read), and the
  /// server realm id typed.
  ({String address, String client})? _server;
  Map<String, Object?>? _listing;
  final TextEditingController _serverRealm = TextEditingController();

  /// The policy of [_listing]: how many realms the client may have, how
  /// many it has, and the storage kinds a device may choose here.
  ({int max, int used, List<String> kinds})? get _policy {
    final listing = _listing;
    if (listing == null) return null;
    final policy = (listing['policy'] as Map?) ?? const {};
    return (
      max: (policy['maxRealms'] as num?)?.toInt() ?? 0,
      used: (listing['realms'] as List?)?.length ?? 0,
      kinds: [
        for (final k in (policy['storageKinds'] as List? ?? const ['local']))
          if (k == 'local' || k == 'github') '$k',
      ],
    );
  }

  /// Whether the server's words were checked for the link as it is now.
  bool get _checked => _serverWords != null && _wordsFor == _link.text.trim();

  /// The invitation by files: the invitation file read
  /// (`<invitation>.tsm-invite`), or the answer file
  /// (`<invitation>.tsm-admitted`).
  String? _invitationFile;
  String? _answerFile;
  bool _offline = false;
  bool _busy = false;
  TomSecretsTextRef? _error;

  /// What the last request answered, shown once it is done.
  TomSecretsTextRef? _done;

  @override
  void dispose() {
    for (final c in [
      _name,
      _location,
      _password,
      _again,
      _token,
      _pairing,
      _address,
      _link,
      _code,
      _reach,
      _repository,
      _serverRealm,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _nameText => _name.text.trim();

  /// The pairing invitation pasted, or null when a code alone was typed.
  TomSecretsPairingInvitation? get _invitation {
    final t = _pairing.text.trim();
    if (!t.contains('?')) return null;
    try {
      return TomSecretsPairingInvitation.parse(t);
    } on Object {
      return null;
    }
  }

  bool get _ready {
    final nameOk = _nameText.isEmpty
        ? _way == TomSecretsAddRealmWay.pair ||
              (_way == TomSecretsAddRealmWay.invitation && _answerFile != null)
        : tomSecretsIsRealmName(_nameText);
    if (!nameOk) return false;
    switch (_way) {
      case TomSecretsAddRealmWay.create:
        return _location.text.trim().isNotEmpty &&
            _password.text.isNotEmpty &&
            _password.text == _again.text;
      case TomSecretsAddRealmWay.existing:
        return _location.text.trim().isNotEmpty && _password.text.isNotEmpty;
      case TomSecretsAddRealmWay.pair:
        return _pairing.text.trim().isNotEmpty &&
            _password.text.isNotEmpty &&
            (_invitation != null || _address.text.trim().contains(':'));
      case TomSecretsAddRealmWay.invitation:
        if (_answerFile != null) {
          return _code.text.trim().isNotEmpty &&
              _password.text.isNotEmpty &&
              _password.text == _again.text;
        }
        if (_offline) {
          return _invitationFile != null && _code.text.trim().isNotEmpty;
        }
        return _link.text.trim().startsWith('tsm-invite:') &&
            _checked &&
            _wordsSame &&
            _code.text.trim().isNotEmpty &&
            (_storage != 'github' ||
                (_repository.text.trim().contains('/') &&
                    _token.text.trim().isNotEmpty)) &&
            _password.text.isNotEmpty &&
            _password.text == _again.text;
      case TomSecretsAddRealmWay.server:
        final policy = _policy;
        return _server != null &&
            policy != null &&
            policy.used < policy.max &&
            RegExp(r'^[a-z0-9][a-z0-9-]{2,31}$').hasMatch(_serverRealmId) &&
            (_storage != 'github' ||
                (_repository.text.trim().contains('/') &&
                    _token.text.trim().isNotEmpty)) &&
            _password.text.isNotEmpty &&
            _password.text == _again.text;
    }
  }

  /// The server realm id: typed, else the realm's local name.
  String get _serverRealmId {
    final typed = _serverRealm.text.trim();
    return typed.isEmpty ? _nameText : typed;
  }

  /// "On `<server>`": the client's realms and policy read, its limit shown
  /// before anything is made.
  Future<void> _chooseServer(({String address, String client}) server) async {
    final c = context.read<TomSecretsServiceConnection>();
    setState(() {
      _way = TomSecretsAddRealmWay.server;
      _server = server;
      _listing = null;
      _storage = 'local';
      _error = null;
      _done = null;
      _busy = true;
    });
    try {
      final listing = await c.request('serverRealm.list', {
        'server': server.address,
        'client': server.client,
      });
      if (!mounted) return;
      setState(() {
        _listing = listing;
        _busy = false;
      });
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = tomSecretsDescribeAdminError(e);
        _busy = false;
      });
    }
  }

  Future<void> _go() async {
    final c = context.read<TomSecretsServiceConnection>();
    final host = context.read<TomSecretsHost>();
    setState(() {
      _busy = true;
      _error = null;
    });
    String? added;
    try {
      switch (_way) {
        case TomSecretsAddRealmWay.create:
          await c.requestSealed(
            'realm.create',
            fields: {'name': _nameText, 'primary': _location.text.trim()},
            sealed: {
              'password': utf8.encode(_password.text),
              if (_token.text.trim().isNotEmpty)
                'token': utf8.encode(_token.text.trim()),
            },
          );
          added = _nameText;
          _done = tomSecretsRef(
            tomSecretsId('realms.add.addedMessage'),
            params: {'name': added},
          );
        case TomSecretsAddRealmWay.existing:
          await c.requestSealed(
            'realm.add',
            fields: {'name': _nameText, 'primary': _location.text.trim()},
            sealed: {
              'password': utf8.encode(_password.text),
              if (_keyFile != null)
                'keyFile': utf8.encode(base64.encode(_keyFile!)),
              if (_token.text.trim().isNotEmpty)
                'token': utf8.encode(_token.text.trim()),
            },
          );
          added = _nameText;
          _done = tomSecretsRef(
            tomSecretsId('realms.add.addedMessage'),
            params: {'name': added},
          );
        case TomSecretsAddRealmWay.pair:
          final invitation = _invitation;
          final String code;
          final Map<String, Object?> where;
          if (invitation != null) {
            code = invitation.code.text;
            where = invitation.relay != null
                ? {'relay': invitation.relay!.text}
                : {
                    'address': invitation.addresses.first,
                    'port': invitation.port,
                  };
          } else {
            code = _pairing.text.trim();
            final at = _address.text.trim();
            final colon = at.lastIndexOf(':');
            where = {
              'address': at.substring(0, colon),
              'port': int.tryParse(at.substring(colon + 1)) ?? 0,
            };
          }
          final answer = await c.requestSealed(
            'realm.pair',
            fields: {'name': ?(_nameText.isEmpty ? null : _nameText), ...where},
            sealed: {
              'code': utf8.encode(code),
              'password': utf8.encode(_password.text),
            },
          );
          added = answer['realm'] as String?;
          final server = answer['serverRealm'];
          _done = tomSecretsRef(
            tomSecretsId('realms.add.pairedMessage'),
            params: {
              'name': added,
              'giver': answer['giver'],
              'server': server is Map ? server['address'] : null,
              'client': server is Map ? server['client'] : null,
            },
          );
        case TomSecretsAddRealmWay.server:
          final server = _server!;
          final answer = await c.requestSealed(
            'realm.create',
            fields: {
              'name': _nameText,
              'server': {'address': server.address, 'client': server.client},
              'realm': _serverRealmId,
              'storage': _storage ?? 'local',
              if (_storage == 'github') 'repository': _repository.text.trim(),
            },
            sealed: {
              'password': utf8.encode(_password.text),
              if (_storage == 'github')
                'token': utf8.encode(_token.text.trim()),
            },
          );
          added = answer['realm'] as String? ?? _nameText;
          _joined = true;
          _done = tomSecretsRef(
            tomSecretsId('realms.add.serverMadeMessage'),
            params: {
              'name': added,
              'realm': _serverRealmId,
              'client': server.client,
              'server': Uri.tryParse(server.address)?.host ?? server.address,
            },
          );
        case TomSecretsAddRealmWay.invitation:
          if (_answerFile != null) {
            final answer = await c.requestSealed(
              'invite.import',
              fields: {
                'file': _answerFile,
                if (_reach.text.trim().isNotEmpty)
                  'address': _reach.text.trim(),
              },
              sealed: {
                'code': utf8.encode(_code.text.trim()),
                'password': utf8.encode(_password.text),
              },
            );
            added = answer['realm'] as String?;
            _done = _invited(answer);
          } else if (_offline) {
            final answer = await c.requestSealed(
              'invite.admission',
              fields: {'name': _nameText},
              sealed: {
                'invitation': utf8.encode(_invitationFile!),
                'code': utf8.encode(_code.text.trim()),
              },
            );
            final files = host.files;
            final saved =
                files != null &&
                await files.save(
                  '${answer['name']}',
                  Uint8List.fromList(utf8.encode('${answer['file']}')),
                );
            _done = tomSecretsRef(
              tomSecretsId('realms.add.admissionMessage'),
              params: {
                'file': answer['name'],
                'saved': saved,
                'words': answer['words'],
              },
            );
          } else {
            final answer = await c.requestSealed(
              'invite.redeem',
              fields: {
                'name': _nameText,
                if (_reach.text.trim().isNotEmpty)
                  'address': _reach.text.trim(),
                if (_storage case final storage?)
                  'create': {
                    'storage': storage,
                    if (storage == 'github')
                      'repository': _repository.text.trim(),
                  },
              },
              sealed: {
                'link': utf8.encode(_link.text.trim()),
                'code': utf8.encode(_code.text.trim()),
                'password': utf8.encode(_password.text),
                if (_storage == 'github')
                  'token': utf8.encode(_token.text.trim()),
              },
            );
            added = answer['realm'] as String?;
            _joined = true;
            _done = _invited(answer);
          }
      }
      await c.refreshStatus();
      if (added != null && c.realmNamed(added) != null) {
        await c.selectRealm(added);
      }
      if (mounted) setState(() => _busy = false);
    } on TomSecretsAdminException catch (e) {
      if (mounted) {
        setState(() {
          _done = null;
          final reason = e.details['reason'];
          _error = reason == 'code'
              ? tomSecretsRef(
                  tomSecretsId('realms.add.wrongCodeMessage'),
                  params: {'left': e.details['left']},
                )
              // An invitation that can be redeemed no more: said plainly.
              : e.kind == 'denied' &&
                    const {
                      'expired',
                      'used',
                      'revoked',
                      'burnt',
                      'closed',
                    }.contains(reason)
              ? tomSecretsRef(
                  tomSecretsId('realms.add.invitationEndedMessage'),
                  params: {'reason': reason},
                )
              : e.details['reason'] == 'policy'
              ? tomSecretsRef(
                  tomSecretsId('realms.add.policyMessage'),
                  params: {'message': e.message},
                )
              : tomSecretsDescribeAdminError(e);
          _busy = false;
        });
      }
    }
  }

  /// "Check the server": its words, checked against the link by the
  /// service (`invite.server`), shown to compare before the code is typed.
  Future<void> _checkServer() async {
    final c = context.read<TomSecretsServiceConnection>();
    final link = _link.text.trim();
    setState(() {
      _busy = true;
      _error = null;
      _wordsSame = false;
    });
    try {
      final answer = await c.requestSealed(
        'invite.server',
        fields: {
          if (_reach.text.trim().isNotEmpty) 'address': _reach.text.trim(),
        },
        sealed: {'link': utf8.encode(link)},
      );
      if (!mounted) return;
      setState(() {
        _serverWords = '${answer['words'] ?? ''}';
        _wordsFor = link;
        _busy = false;
      });
    } on TomSecretsAdminException catch (e) {
      if (!mounted) return;
      setState(() {
        _serverWords = null;
        _error = tomSecretsDescribeAdminError(e);
        _busy = false;
      });
    }
  }

  TomSecretsTextRef _invited(Map<String, Object?> answer) => tomSecretsRef(
    tomSecretsId('realms.add.invitedMessage'),
    params: {
      'name': answer['realm'],
      'client': answer['client'],
      'server': answer['server'],
      'words': answer['words'],
    },
  );

  Future<void> _pickFile(void Function(Uint8List bytes) take) async {
    final files = context.read<TomSecretsHost>().files;
    final picked = await files?.pick();
    if (picked == null || !mounted) return;
    setState(() => take(picked.bytes));
  }

  Widget _wayChip(TomSecretsAddRealmWay way, String id) => TomChoiceChip(
    tomId: id,
    key: Key('tsm-realm-add-${way.name}'),
    selected: _way == way,
    onSelected: _busy
        ? null
        : (_) => setState(() {
            _way = way;
            _error = null;
            _done = null;
          }),
  );

  Widget _field(String id, TextEditingController controller, String key) =>
      Padding(
        padding: EdgeInsets.only(top: TomSecretsSpacing.s),
        child: TomTextField(
          tomId: id,
          key: Key(key),
          controller: controller,
          enabled: !_busy,
          onChanged: (_) => setState(() {}),
        ),
      );

  Widget _secret(String id, TextEditingController controller, String key) =>
      Padding(
        padding: EdgeInsets.only(top: TomSecretsSpacing.s),
        child: TomSecretsPasswordInput(
          tomId: id,
          fieldKey: Key(key),
          controller: controller,
          enabled: !_busy,
          onChanged: (_) => setState(() {}),
        ),
      );

  /// **[D]** The QR code of an invitation link read with the camera; a
  /// code that is no `tsm-invite:` link is said so.
  Future<void> _scanLink(TomSecretsCodeScanner scanner) async {
    final text = await scanner.scan(
      context,
      title: tomSecretsText(
        tomSecretsRef(tomSecretsId('realms.add.scanLinkButton')),
        _texts,
      ),
    );
    if (!mounted || text == null) return;
    final link = text.trim();
    setState(() {
      if (link.startsWith('tsm-invite:')) {
        _link.text = link;
        _error = null;
      } else {
        _error = tomSecretsRef(tomSecretsId('realms.add.notLinkMessage'));
      }
    });
  }

  /// **[D]** "Make a token on GitHub…": GitHub's new-token page filled in
  /// for the first realm's repository (a fine-grained token the server
  /// checks and keeps); GitHub makes such tokens only on its own page.
  Widget _makeTokenButton() {
    final repository = _repository.text.trim();
    final owner = repository.contains('/') ? repository.split('/').first : '';
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TomTextButton(
        tomId: 'realms.add.makeTokenButton',
        key: const Key('tsm-realm-add-make-token'),
        onPressed: _busy || owner.isEmpty || repository.endsWith('/')
            ? null
            : _actions.trigger(
                tomSecretsId('realms.add.makeTokenButton'),
                () => _openNewToken(repository),
              ),
      ),
    );
  }

  Future<void> _openNewToken(String repository) async {
    final Uri url;
    try {
      url = tomSecretsNewTokenUrl(
        repositories: [repository],
        device: _tokenHolder,
        expiresInDays: tomSecretsTokenExpiryDays.last,
        texts: _texts,
      );
    } on ArgumentError {
      setState(
        () => _error = tomSecretsRef(
          tomSecretsId('realms.add.notRepositoryMessage'),
        ),
      );
      return;
    }
    final open = context.read<TomSecretsHost>().openUrl;
    if (open == null || !await open(url)) {
      await Clipboard.setData(ClipboardData(text: '$url'));
      if (mounted) {
        setState(
          () => _error = tomSecretsRef(
            tomSecretsId('realms.add.tokenPageCopiedMessage'),
          ),
        );
      }
    }
  }

  /// Who the token's name on GitHub says it is for: the tsm server.
  String get _tokenHolder {
    final server = _server;
    if (server != null) return Uri.tryParse(server.address)?.host ?? 'tsm';
    // `tsm-invite:<scheme>://<host>/...` (a tunnel's `tunnel+https`).
    final link = _link.text.trim();
    final host = link.startsWith('tsm-invite:')
        ? Uri.tryParse(link.substring('tsm-invite:'.length))?.host
        : null;
    return host == null || host.isEmpty ? 'tsm' : host;
  }

  List<Widget> _newPassword() => [
    _secret(
      tomSecretsId('realms.add.newPasswordField'),
      _password,
      'tsm-realm-add-password',
    ),
    _secret(
      tomSecretsId('realms.add.againField'),
      _again,
      'tsm-realm-add-again',
    ),
    if (_again.text.isNotEmpty && _again.text != _password.text)
      Padding(
        padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
        child: TomText(
          tomId: 'realms.add.passwordsDifferText',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
  ];

  List<Widget> _wayFields() {
    switch (_way) {
      case TomSecretsAddRealmWay.create:
        return [
          _field(
            tomSecretsId('realms.add.nameField'),
            _name,
            'tsm-realm-add-name',
          ),
          _field(
            tomSecretsId('realms.add.locationField'),
            _location,
            'tsm-realm-add-location',
          ),
          ..._newPassword(),
          _secret(
            tomSecretsId('realms.add.tokenField'),
            _token,
            'tsm-realm-add-token',
          ),
        ];
      case TomSecretsAddRealmWay.existing:
        return [
          _field(
            tomSecretsId('realms.add.nameField'),
            _name,
            'tsm-realm-add-name',
          ),
          _field(
            tomSecretsId('realms.add.locationField'),
            _location,
            'tsm-realm-add-location',
          ),
          _secret(
            tomSecretsId('realms.add.passwordField'),
            _password,
            'tsm-realm-add-password',
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TomTextButton(
              tomId: 'realms.add.keyFileButton',
              params: {'chosen': _keyFile != null},
              key: const Key('tsm-realm-add-key-file'),
              onPressed: _busy
                  ? null
                  : _actions.trigger(
                      tomSecretsId('realms.add.keyFileButton'),
                      () => _pickFile((b) => _keyFile = b),
                    ),
            ),
          ),
          _secret(
            tomSecretsId('realms.add.tokenField'),
            _token,
            'tsm-realm-add-token',
          ),
        ];
      case TomSecretsAddRealmWay.pair:
        final invitation = _invitation;
        if (invitation?.realm case final proposed?
            when _name.text.isEmpty && tomSecretsIsRealmName(proposed)) {
          // The giver's name for the realm, proposed (protocol.md 9.8).
          _name.text = proposed;
        }
        return [
          TomText(tomId: 'realms.add.pairExplanationText'),
          _field(
            tomSecretsId('realms.add.pairingField'),
            _pairing,
            'tsm-realm-add-pairing',
          ),
          if (invitation == null)
            _field(
              tomSecretsId('realms.add.addressField'),
              _address,
              'tsm-realm-add-address',
            ),
          if (invitation?.server case final server?)
            Padding(
              padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
              child: TomText(
                tomId: 'realms.add.serverRealmText',
                key: const Key('tsm-realm-add-server'),
                params: {'server': server, 'client': invitation!.client},
              ),
            ),
          _field(
            tomSecretsId('realms.add.pairNameField'),
            _name,
            'tsm-realm-add-name',
          ),
          _secret(
            tomSecretsId('realms.add.passwordField'),
            _password,
            'tsm-realm-add-password',
          ),
        ];
      case TomSecretsAddRealmWay.server:
        final policy = _policy;
        final server = _server;
        return [
          if (server != null)
            Padding(
              padding: EdgeInsets.only(top: TomSecretsSpacing.s),
              child: policy == null
                  ? const LinearProgressIndicator()
                  : TomText(
                      tomId: 'realms.add.serverPolicyText',
                      key: const Key('tsm-realm-add-policy'),
                      params: {
                        'used': policy.used,
                        'max': policy.max,
                        'full': policy.used >= policy.max,
                        'client': server.client,
                        'github': policy.kinds.contains('github'),
                      },
                    ),
            ),
          if (policy != null && policy.used < policy.max) ...[
            _field(
              tomSecretsId('realms.add.nameField'),
              _name,
              'tsm-realm-add-name',
            ),
            _field(
              tomSecretsId('realms.add.serverRealmField'),
              _serverRealm,
              'tsm-realm-add-server-realm',
            ),
            SizedBox(height: TomSecretsSpacing.s),
            TomText(tomId: 'realms.add.storageText'),
            Wrap(
              spacing: 6,
              children: [
                for (final (storage, id) in [
                  ('local', tomSecretsId('realms.add.storageServerChip')),
                  ('github', tomSecretsId('realms.add.storageGitHubChip')),
                ])
                  if (policy.kinds.contains(storage))
                    TomChoiceChip(
                      tomId: id,
                      key: Key('tsm-realm-add-storage-$storage'),
                      selected: _storage == storage,
                      onSelected: (_) => setState(() => _storage = storage),
                    ),
              ],
            ),
            if (_storage == 'github') ...[
              _field(
                tomSecretsId('realms.add.repositoryField'),
                _repository,
                'tsm-realm-add-repository',
              ),
              _secret(
                tomSecretsId('realms.add.repositoryTokenField'),
                _token,
                'tsm-realm-add-token',
              ),
              _makeTokenButton(),
            ],
            ..._newPassword(),
          ],
        ];
      case TomSecretsAddRealmWay.invitation:
        final scanner = context.read<TomSecretsHost>().scanner;
        return [
          // A phone redeems online only: no invitation files.
          if (!_handheld)
            Wrap(
              spacing: 6,
              children: [
                TomChoiceChip(
                  tomId: 'realms.add.onlineChip',
                  key: const Key('tsm-realm-add-online'),
                  selected: !_offline && _answerFile == null,
                  onSelected: (_) => setState(() {
                    _offline = false;
                    _answerFile = null;
                  }),
                ),
                TomChoiceChip(
                  tomId: 'realms.add.requestFileChip',
                  key: const Key('tsm-realm-add-offline'),
                  selected: _offline,
                  onSelected: (_) => setState(() {
                    _offline = true;
                    _answerFile = null;
                  }),
                ),
                TomChoiceChip(
                  tomId: 'realms.add.answerFileChip',
                  key: const Key('tsm-realm-add-answer'),
                  selected: _answerFile != null,
                  onSelected: (_) => _pickFile(
                    (b) => _answerFile = utf8.decode(b, allowMalformed: true),
                  ),
                ),
              ],
            ),
          if (_answerFile == null && !_offline) ...[
            _field(
              tomSecretsId('realms.add.linkField'),
              _link,
              'tsm-realm-add-link',
            ),
            // [D] Its QR code read with the camera (the phone).
            if (scanner != null && !_checked)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TomTextButton(
                  tomId: 'realms.add.scanLinkButton',
                  key: const Key('tsm-realm-add-scan-link'),
                  onPressed: _busy
                      ? null
                      : _actions.trigger(
                          tomSecretsId('realms.add.scanLinkButton'),
                          () => _scanLink(scanner),
                        ),
                ),
              ),
            _field(
              tomSecretsId('realms.add.reachField'),
              _reach,
              'tsm-realm-add-reach',
            ),
            if (!_checked)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TomOutlinedButton(
                  tomId: 'realms.add.checkServerButton',
                  key: const Key('tsm-realm-add-check'),
                  onPressed:
                      _busy || !_link.text.trim().startsWith('tsm-invite:')
                      ? null
                      : _actions.trigger(
                          tomSecretsId('realms.add.checkServerButton'),
                          _checkServer,
                        ),
                ),
              )
            else ...[
              TomText(
                tomId: 'realms.add.serverWordsText',
                key: const Key('tsm-realm-add-words'),
                params: {'words': _serverWords},
              ),
              Wrap(
                spacing: 6,
                children: [
                  TomChoiceChip(
                    tomId: 'realms.add.wordsSameChip',
                    key: const Key('tsm-realm-add-words-same'),
                    selected: _wordsSame,
                    onSelected: (_) => setState(() => _wordsSame = true),
                  ),
                  TomChoiceChip(
                    tomId: 'realms.add.wordsDifferentChip',
                    key: const Key('tsm-realm-add-words-different'),
                    selected: false,
                    onSelected: (_) => setState(() {
                      _wordsSame = false;
                      _serverWords = null;
                      _error = tomSecretsRef(
                        tomSecretsId('realms.add.wordsDifferentMessage'),
                      );
                    }),
                  ),
                ],
              ),
            ],
          ],
          if (_offline)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TomTextButton(
                tomId: 'realms.add.invitationFileButton',
                params: {'chosen': _invitationFile != null},
                key: const Key('tsm-realm-add-invitation-file'),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        tomSecretsId('realms.add.invitationFileButton'),
                        () => _pickFile(
                          (b) => _invitationFile = utf8.decode(
                            b,
                            allowMalformed: true,
                          ),
                        ),
                      ),
              ),
            ),
          if (_answerFile == null)
            _field(
              tomSecretsId('realms.add.nameField'),
              _name,
              'tsm-realm-add-name',
            ),
          // The code is typed only once the server's words were compared
          // (never taken from the link or the clipboard).
          if (_offline || _answerFile != null || _wordsSame)
            _secret(
              tomSecretsId('realms.add.codeField'),
              _code,
              'tsm-realm-add-code',
            ),
          if (!_offline && _answerFile == null && _wordsSame) ...[
            TomText(tomId: 'realms.add.storageText'),
            Wrap(
              spacing: 6,
              children: [
                for (final (storage, id) in [
                  (null, tomSecretsId('realms.add.storageInvitationChip')),
                  ('local', tomSecretsId('realms.add.storageServerChip')),
                  ('github', tomSecretsId('realms.add.storageGitHubChip')),
                ])
                  TomChoiceChip(
                    tomId: id,
                    key: Key(
                      'tsm-realm-add-storage-${storage ?? 'invitation'}',
                    ),
                    selected: _storage == storage,
                    onSelected: (_) => setState(() => _storage = storage),
                  ),
              ],
            ),
            if (_storage == 'github') ...[
              _field(
                tomSecretsId('realms.add.repositoryField'),
                _repository,
                'tsm-realm-add-repository',
              ),
              _secret(
                tomSecretsId('realms.add.repositoryTokenField'),
                _token,
                'tsm-realm-add-token',
              ),
              _makeTokenButton(),
            ],
          ],
          if (_answerFile != null || (!_offline && _wordsSame))
            ..._newPassword(),
        ];
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final done = _done;
    final servers = tomSecretsRealmServers(
      context.watch<TomSecretsServiceConnection>().realms,
    );
    return TomAlertDialog(
      tomId: 'realms.add.addDialog',
      key: const Key('tsm-realm-add'),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TomText(tomId: 'realms.add.explanationText'),
              SizedBox(height: TomSecretsSpacing.s),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  if (!_handheld) ...[
                    _wayChip(
                      TomSecretsAddRealmWay.create,
                      tomSecretsId('realms.add.createChip'),
                    ),
                    _wayChip(
                      TomSecretsAddRealmWay.existing,
                      tomSecretsId('realms.add.existingChip'),
                    ),
                  ],
                  _wayChip(
                    TomSecretsAddRealmWay.pair,
                    tomSecretsId('realms.add.pairChip'),
                  ),
                  _wayChip(
                    TomSecretsAddRealmWay.invitation,
                    _handheld
                        ? tomSecretsId('realms.add.invitationPhoneChip')
                        : tomSecretsId('realms.add.invitationChip'),
                  ),
                  // [D] "On <server>" for each server and client this
                  // device holds a realm of.
                  for (final server in servers)
                    TomChoiceChip(
                      tomId: 'realms.add.onServerChip',
                      params: {
                        'server':
                            Uri.tryParse(server.address)?.host ??
                            server.address,
                        'client': server.client,
                      },
                      key: Key('tsm-realm-add-on-${server.client}'),
                      selected:
                          _way == TomSecretsAddRealmWay.server &&
                          _server == server,
                      onSelected: _busy ? null : (_) => _chooseServer(server),
                    ),
                ],
              ),
              if (done == null) ..._wayFields(),
              if (done != null) ...[
                SizedBox(height: TomSecretsSpacing.m),
                Text(
                  tomSecretsText(done, _texts),
                  key: const Key('tsm-realm-add-done'),
                ),
                // A realm joined by invitation: its emergency sheet, as
                // after a First run.
                if (widget.session case final session? when _joined) ...[
                  SizedBox(height: TomSecretsSpacing.s),
                  TomSecretsEmergencySheetOffer(
                    key: const Key('tsm-realm-add-sheet'),
                    sheet: session.emergencySheet,
                  ),
                ],
              ],
              if (_error != null) ...[
                SizedBox(height: TomSecretsSpacing.s),
                TomSecretsErrorText(
                  tomSecretsText(_error!, _texts),
                  textKey: const Key('tsm-realm-add-error'),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        if (done == null) ...[
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'common.cancelButton',
                    () => Navigator.of(context).pop(),
                  ),
          ),
          TomFilledButton(
            tomId: 'realms.add.addButton',
            params: {'way': _way.name},
            key: const Key('tsm-realm-add-go'),
            onPressed: _busy || !_ready
                ? null
                : _actions.trigger(tomSecretsId('realms.add.addButton'), _go),
          ),
        ] else
          TomFilledButton(
            tomId: 'common.closeButton',
            key: const Key('tsm-realm-add-close'),
            onPressed: _actions.trigger(
              'common.closeButton',
              () => Navigator.of(context).pop(),
            ),
          ),
      ],
    );
  }
}

/// **[D]** The tabs of the All realms view.
enum TomSecretsAllRealmsTab {
  /// Every unlocked realm's entries, searched together.
  entries,

  /// Their health findings.
  health,

  /// Their keys and secrets due.
  keys,

  /// Their alerts, grants and audit records.
  clients,

  /// Their device lists.
  pairing,
}

/// **[D]** The All realms view: the entries, health findings, keys, clients
/// and devices of every unlocked realm, the realm on every row. Opening a
/// row works in its realm and shows the entry in the vault browser
/// ([onOpen]); each action of the Keys, Clients and Pairing tabs is sent
/// in its row's realm.
class TomSecretsAllRealmsView extends TomStatefulWidget {
  /// The view: [tab] shown first (else the health findings with [health],
  /// else the entries); [onTab] offers the Keys, Clients and Pairing tabs
  /// and is told the tab chosen; [onOpen] shows the vault browser;
  /// [onShowKeys] works in a realm and shows its Keys screen.
  TomSecretsAllRealmsView({
    super.key,
    this.health = false,
    this.tab,
    this.onTab,
    this.onOpen,
    this.onShowKeys,
  });

  /// Whether the health findings are shown first.
  final bool health;

  /// The tab shown, or null for [health]'s.
  final TomSecretsAllRealmsTab? tab;

  /// Told the tab chosen; null: only the entries and health tabs (a
  /// handheld).
  final void Function(TomSecretsAllRealmsTab tab)? onTab;

  /// Called after a row's realm is worked in and its entry selected.
  final VoidCallback? onOpen;

  /// Called with the realm whose Keys screen a key's row opens.
  final void Function(String realm)? onShowKeys;

  @override
  State<TomSecretsAllRealmsView> createState() => _AllRealmsState();
}

class _AllRealmsState extends TomState<TomSecretsAllRealmsView> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsAllRealms _all;
  final TextEditingController _query = TextEditingController();
  late TomSecretsAllRealmsTab _tab =
      widget.tab ??
      (widget.health
          ? TomSecretsAllRealmsTab.health
          : TomSecretsAllRealmsTab.entries);

  bool get _health => _tab == TomSecretsAllRealmsTab.health;

  void _choose(TomSecretsAllRealmsTab tab) {
    setState(() => _tab = tab);
    widget.onTab?.call(tab);
  }

  @override
  void didUpdateWidget(TomSecretsAllRealmsView old) {
    super.didUpdateWidget(old);
    if (widget.tab != null && widget.tab != old.tab) _tab = widget.tab!;
  }

  @override
  void initState() {
    super.initState();
    _all = TomSecretsAllRealms(
      context.read<TomSecretsServiceConnection>(),
      context.read<TomSecretsHost>().preferences,
    )..addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _all
      ..removeListener(_changed)
      ..dispose();
    _query.dispose();
    super.dispose();
  }

  Future<void> _open(String realm, TomSecretsEntryRef ref) async {
    final c = context.read<TomSecretsServiceConnection>();
    final session = context.read<TomSecretsSession>();
    await c.selectRealm(realm);
    // The realm's vaults are opened; the entry is selected once they are.
    for (var i = 0; i < 100 && session.entryOf(ref) == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    session.selectedEntry = ref;
    widget.onOpen?.call();
  }

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final locked = _all.locked;
    final rows = _all.entries(_query.text);
    final findings = _health ? _all.health() : const [];
    return Column(
      key: const Key('tsm-all-realms'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.l,
            TomSecretsSpacing.m,
            TomSecretsSpacing.l,
            TomSecretsSpacing.s,
          ),
          // A handheld's width puts the search under the title (tsm_next11c).
          child: LayoutBuilder(
            // Built at layout, outside this view's scope: re-entered.
            builder: ScopeCapture().wrap2((
              BuildContext context,
              BoxConstraints box,
            ) {
              final search = TomTextField(
                tomId: 'realms.all.searchField',
                key: const Key('tsm-all-realms-search'),
                controller: _query,
                onChanged: (_) => setState(() {}),
              );
              final title = [
                Icon(
                  Icons.all_inclusive_rounded,
                  color: theme.colorScheme.primary,
                ),
                SizedBox(width: TomSecretsSpacing.s),
                TomText(
                  tomId: 'realms.all.titleText',
                  style: theme.textTheme.titleMedium,
                ),
              ];
              final tabs = [
                TomSecretsAllRealmsTab.entries,
                TomSecretsAllRealmsTab.health,
                if (widget.onTab != null) ...[
                  TomSecretsAllRealmsTab.keys,
                  TomSecretsAllRealmsTab.clients,
                  TomSecretsAllRealmsTab.pairing,
                ],
              ];
              final chips = [
                for (final tab in tabs) ...[
                  if (tab != tabs.first) SizedBox(width: TomSecretsSpacing.xs),
                  TomChoiceChip(
                    tomId: switch (tab) {
                      TomSecretsAllRealmsTab.entries => tomSecretsId(
                        'realms.all.entriesChip',
                      ),
                      TomSecretsAllRealmsTab.health => tomSecretsId(
                        'realms.all.healthChip',
                      ),
                      TomSecretsAllRealmsTab.keys => tomSecretsId(
                        'realms.all.keysChip',
                      ),
                      TomSecretsAllRealmsTab.clients => tomSecretsId(
                        'realms.all.clientsChip',
                      ),
                      TomSecretsAllRealmsTab.pairing => tomSecretsId(
                        'realms.all.pairingChip',
                      ),
                    },
                    key: Key('tsm-all-realms-${tab.name}'),
                    selected: _tab == tab,
                    onSelected: (_) => _choose(tab),
                  ),
                ],
              ];
              // The search reads the entries and findings only.
              final searching =
                  _tab == TomSecretsAllRealmsTab.entries || _health;
              if (box.maxWidth < 640 + 90.0 * (tabs.length - 2)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      runSpacing: TomSecretsSpacing.xs,
                      children: [
                        ...title,
                        SizedBox(width: TomSecretsSpacing.m),
                        ...chips,
                      ],
                    ),
                    if (searching) ...[
                      SizedBox(height: TomSecretsSpacing.s),
                      search,
                    ],
                  ],
                );
              }
              return Row(
                children: [
                  ...title,
                  SizedBox(width: TomSecretsSpacing.m),
                  if (searching) Expanded(child: search) else const Spacer(),
                  SizedBox(width: TomSecretsSpacing.s),
                  ...chips,
                ],
              );
            }),
          ),
        ),
        if (locked.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.l),
            child: TomText(
              tomId: 'realms.all.lockedText',
              key: const Key('tsm-all-realms-locked'),
              params: {'realms': locked},
              style: theme.textTheme.bodySmall,
            ),
          ),
        Expanded(
          child: switch (_tab) {
            TomSecretsAllRealmsTab.keys => TomSecretsAllRealmsKeys(
              onShowKeys: widget.onShowKeys,
            ),
            TomSecretsAllRealmsTab.clients => TomSecretsAllRealmsClients(),
            TomSecretsAllRealmsTab.pairing => TomSecretsAllRealmsPairing(),
            _ =>
              _health
                  ? ListView(
                      key: const Key('tsm-all-realms-health-list'),
                      children: [
                        if (findings.isEmpty)
                          Padding(
                            padding: EdgeInsets.all(TomSecretsSpacing.l),
                            child: TomText(tomId: 'realms.all.noFindingsText'),
                          ),
                        for (final (:realm, :finding) in findings)
                          ListTile(
                            key: Key(
                              'tsm-all-realms-finding-$realm-'
                              '${finding.store}-${finding.entry.uuid}-'
                              '${finding.issue.name}',
                            ),
                            dense: true,
                            leading: TomSecretsRealmLabel(realm),
                            title: Text(finding.entry.label ?? ''),
                            subtitle: Text(
                              '${finding.issue.label} · ${finding.store}'
                              '${finding.detail.isEmpty ? '' : ' · ${finding.detail}'}',
                            ),
                            onTap: _actions.trigger(
                              tomSecretsId('realms.all.openTooltip'),
                              () => _open(
                                realm,
                                TomSecretsEntryRef(
                                  finding.store,
                                  finding.entry.uuid,
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : ListView(
                      key: const Key('tsm-all-realms-list'),
                      children: [
                        if (rows.isEmpty)
                          Padding(
                            padding: EdgeInsets.all(TomSecretsSpacing.l),
                            child: TomText(tomId: 'realms.all.emptyText'),
                          ),
                        for (final (:realm, :view) in rows)
                          ListTile(
                            key: Key('tsm-all-realms-row-$realm-${view.ref}'),
                            dense: true,
                            leading: Icon(
                              tomSecretsTypeIcon(view.type),
                              color: tomSecretsTypeColour(view.type),
                            ),
                            title: Text(view.title),
                            subtitle: Text(
                              [
                                if (view.userName.isNotEmpty) view.userName,
                                view.ref.store,
                              ].join(' · '),
                            ),
                            trailing: TomSecretsRealmLabel(realm),
                            onTap: _actions.trigger(
                              tomSecretsId('realms.all.openTooltip'),
                              () => _open(realm, view.ref),
                            ),
                          ),
                      ],
                    ),
          },
        ),
      ],
    );
  }
}

/// **[D]** Whether [d] left the realm: revoked by its own device change,
/// which waits for an approver's revocation (protocol.md 6.15,
/// `realm.leave`).
bool tomSecretsLeftRealm(TomSecretsDeviceRecord d) =>
    d.isRevoked && d.revocation?['approver'] == d.device;

/// **[D]** "Also in my other realms": [device] revoked (or, [compromised],
/// declared compromised) in each of [realms] chosen too, each realm's own
/// device change (protocol.md 6.15); a realm without another approver
/// takes its master password.
class TomSecretsAlsoInRealmsDialog extends TomStatefulWidget {
  /// The dialog for [device] in [realms].
  TomSecretsAlsoInRealmsDialog({
    super.key,
    required this.device,
    required this.realms,
    required this.compromised,
    this.also = true,
  });

  /// Whether it is asked after a change in the realm worked in ("also in
  /// your other realms"); false: a revocation of [device] in the one realm
  /// of [realms] (the All realms view's Pairing).
  final bool also;

  /// The device.
  final String device;

  /// The other realms it is paired in, where this device is an approver.
  final List<String> realms;

  /// Whether it is declared compromised (else revoked).
  final bool compromised;

  @override
  State<TomSecretsAlsoInRealmsDialog> createState() => _AlsoInRealmsState();
}

class _AlsoInRealmsState extends TomState<TomSecretsAlsoInRealmsDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  late final Set<String> _chosen = {...widget.realms};
  late final Map<String, TextEditingController> _passwords = {
    for (final r in widget.realms) r: TextEditingController(),
  };
  final Map<String, TomSecretsTextRef> _outcomes = {};
  bool _busy = false;

  @override
  void dispose() {
    for (final c in _passwords.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    final c = context.read<TomSecretsServiceConnection>();
    setState(() => _busy = true);
    for (final realm in widget.realms) {
      if (!_chosen.contains(realm)) continue;
      final password = _passwords[realm]!.text;
      try {
        final String state;
        if (widget.compromised) {
          final answer = await c.requestSealed(
            'device.compromised',
            fields: {
              'device': widget.device,
              'rotate': true,
              'mark': true,
              'realm': realm,
            },
            sealed: {'password': utf8.encode(password)},
          );
          state = (answer['report'] as Map?)?['state'] as String? ?? 'done';
        } else {
          final fields = {
            'action': 'revoke',
            'device': widget.device,
            'realm': realm,
          };
          final answer = password.isEmpty
              ? await c.request('device.change', fields)
              : await c.requestSealed(
                  'device.change',
                  fields: fields,
                  sealed: {'password': utf8.encode(password)},
                );
          state = answer['state'] as String? ?? 'pending';
        }
        _outcomes[realm] = tomSecretsRef(
          tomSecretsId('realms.also.outcomeMessage'),
          params: {'realm': realm, 'state': state},
        );
      } on TomSecretsAdminException catch (e) {
        _outcomes[realm] = e.details['reason'] == 'password_needed'
            ? tomSecretsRef(
                tomSecretsId('realms.also.passwordNeededMessage'),
                params: {'realm': realm},
              )
            : tomSecretsRef(
                tomSecretsId('realms.also.failedMessage'),
                params: {
                  'realm': realm,
                  'error': tomSecretsText(tomSecretsDescribeAdminError(e)),
                },
              );
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget buildContent(BuildContext context) {
    final done = _outcomes.isNotEmpty && !_busy;
    final also = widget.also;
    return TomAlertDialog(
      tomId: also
          ? tomSecretsId('realms.also.alsoDialog')
          : tomSecretsId('realms.also.revokeDialog'),
      params: {
        'device': widget.device,
        'compromised': widget.compromised,
        'realm': widget.realms.first,
      },
      key: const Key('tsm-also-realms'),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TomText(
              tomId: also
                  ? tomSecretsId('realms.also.explanationText')
                  : tomSecretsId('realms.also.revokeExplanationText'),
              params: {
                'device': widget.device,
                'compromised': widget.compromised,
                'realm': widget.realms.first,
              },
            ),
            for (final realm in widget.realms) ...[
              if (also)
                TomCheckboxListTile(
                  tomId: 'realms.also.realmCheckbox',
                  params: {'realm': realm},
                  key: Key('tsm-also-realm-$realm'),
                  contentPadding: EdgeInsets.zero,
                  value: _chosen.contains(realm),
                  onChanged: _busy || done
                      ? null
                      : (v) => setState(() {
                          if (v ?? false) {
                            _chosen.add(realm);
                          } else {
                            _chosen.remove(realm);
                          }
                        }),
                ),
              if (_chosen.contains(realm) && !done)
                TomSecretsPasswordInput(
                  tomId: widget.compromised
                      ? tomSecretsId('realms.also.passwordField')
                      : tomSecretsId('realms.also.optionalPasswordField'),
                  fieldKey: Key('tsm-also-password-$realm'),
                  controller: _passwords[realm],
                  enabled: !_busy,
                  onChanged: (_) => setState(() {}),
                ),
              if (_outcomes[realm] case final outcome?)
                Padding(
                  padding: EdgeInsets.only(top: TomSecretsSpacing.xs),
                  child: Text(
                    tomSecretsText(outcome, _texts),
                    key: Key('tsm-also-outcome-$realm'),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TomTextButton(
          tomId: done ? 'common.closeButton' : 'common.cancelButton',
          onPressed: _busy
              ? null
              : _actions.trigger(
                  done ? 'common.closeButton' : 'common.cancelButton',
                  () => Navigator.of(context).pop(),
                ),
        ),
        if (!done)
          TomFilledButton(
            tomId: also
                ? tomSecretsId('realms.also.goButton')
                : tomSecretsId('realms.also.revokeButton'),
            params: {'compromised': widget.compromised},
            key: const Key('tsm-also-go'),
            onPressed:
                _busy ||
                    _chosen.isEmpty ||
                    (widget.compromised &&
                        _chosen.any((r) => _passwords[r]!.text.isEmpty))
                ? null
                : _actions.trigger(
                    also
                        ? tomSecretsId('realms.also.goButton')
                        : tomSecretsId('realms.also.revokeButton'),
                    _go,
                  ),
          ),
      ],
    );
  }
}

/// **[D]** The realm button of a handheld's top bar (protocol.md 6.15): the
/// realm worked in (its colour and first letter; the loop in the All
/// realms view), or "Add a realm" while the device has one; a tap opens
/// [tomSecretsShowRealmSheet].
class TomSecretsRealmButton extends TomStatelessWidget {
  /// The button; [onAllRealms] shows the All realms view.
  TomSecretsRealmButton({super.key, this.onAllRealms});

  /// Called when "All realms" is chosen.
  final VoidCallback? onAllRealms;

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final actions = TomSecretsActions();
    final realm = c.realmNamed(c.realmName);
    return TomIconButton(
      tomId: 'realms.sheet.realmIconButton',
      params: {'realm': c.allRealms ? null : c.realmName, 'some': c.hasRealms},
      key: const Key('tsm-realm-button'),
      icon: !c.hasRealms
          ? const Icon(Icons.person_add_alt_1_outlined)
          : c.allRealms
          ? const Icon(Icons.all_inclusive_rounded)
          : CircleAvatar(
              radius: 12,
              backgroundColor: tomSecretsRealmColour(c.realmName),
              child: Text(
                c.realmName.substring(0, 1).toUpperCase(),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
      onPressed: actions.trigger(
        tomSecretsId('realms.sheet.realmIconButton'),
        () => realm == null || !c.hasRealms
            ? tomSecretsAddRealmDialog(context)
            : tomSecretsShowRealmSheet(context, onAllRealms: onAllRealms),
      ),
    );
  }
}

/// **[D]** The realms in a sheet (a handheld): each realm with its lock
/// state (a tap works in it, its menu removes or leaves it), "All realms"
/// and "Add a realm".
Future<void> tomSecretsShowRealmSheet(
  BuildContext context, {
  VoidCallback? onAllRealms,
}) {
  final c = context.read<TomSecretsServiceConnection>();
  final host = context.read<TomSecretsHost>();
  // The sheet is built later, outside the caller's scope: re-entered.
  final scope = ScopeCapture();
  return showModalBottomSheet<void>(
    context: context,
    builder: scope.wrap1(
      (BuildContext _) => MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: c),
          Provider.value(value: host),
        ],
        child: _RealmSheet(outer: context, onAllRealms: onAllRealms),
      ),
    ),
  );
}

class _RealmSheet extends TomStatelessWidget {
  _RealmSheet({required this.outer, this.onAllRealms});

  /// The context the sheet was opened from: what follows a choice is
  /// shown there, the sheet being closed.
  final BuildContext outer;

  final VoidCallback? onAllRealms;

  @override
  Widget buildContent(BuildContext context) {
    final c = context.watch<TomSecretsServiceConnection>();
    final actions = TomSecretsActions();
    void close() => Navigator.of(context).pop();
    return SafeArea(
      child: ListView(
        key: const Key('tsm-realm-sheet'),
        shrinkWrap: true,
        children: [
          Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.m),
            child: TomText(
              tomId: 'realms.sheet.titleText',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          for (final r in c.realms)
            ListTile(
              key: Key('tsm-realm-sheet-${r.name}'),
              leading: CircleAvatar(
                backgroundColor: tomSecretsRealmColour(r.name),
                child: Text(
                  r.name.substring(0, 1).toUpperCase(),
                  style: const TextStyle(color: Colors.white),
                ),
              ),
              title: Text(r.name),
              subtitle: TomText(
                tomId: 'realms.sheet.stateText',
                params: {'locked': r.locked, 'isDefault': r.isDefault},
              ),
              selected: !c.allRealms && r.name == c.realmName,
              trailing: r.isDefault
                  ? null
                  : Builder(
                      builder: (tile) => TomIconButton(
                        tomId: 'realms.sheet.menuIconButton',
                        key: Key('tsm-realm-sheet-menu-${r.name}'),
                        icon: const Icon(Icons.more_vert_rounded),
                        onPressed: actions.trigger(
                          tomSecretsId('realms.sheet.menuIconButton'),
                          () => tomSecretsRealmMenu(tile, r),
                        ),
                      ),
                    ),
              onTap: actions.trigger(
                tomSecretsId('realms.sheet.switchTooltip'),
                () {
                  close();
                  return tomSecretsGuarded2(outer, () => c.selectRealm(r.name));
                },
              ),
            ),
          if (c.hasRealms)
            ListTile(
              key: const Key('tsm-realm-sheet-all'),
              leading: const Icon(Icons.all_inclusive_rounded),
              title: TomText(tomId: 'realms.all.titleText'),
              selected: c.allRealms,
              onTap: actions.trigger(
                tomSecretsId('realms.sheet.allTooltip'),
                () {
                  close();
                  c.allRealms = true;
                  onAllRealms?.call();
                },
              ),
            ),
          ListTile(
            key: const Key('tsm-realm-sheet-add'),
            leading: const Icon(Icons.person_add_alt_1_outlined),
            title: TomText(tomId: 'realms.sheet.addText'),
            onTap: actions.trigger(tomSecretsId('realms.sheet.addTooltip'), () {
              close();
              return tomSecretsAddRealmDialog(outer);
            }),
          ),
        ],
      ),
    );
  }
}
