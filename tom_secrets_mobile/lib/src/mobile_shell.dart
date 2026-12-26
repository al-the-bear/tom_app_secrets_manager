// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The mobile app's adaptive shell (part-mobile, Layouts), chosen by window
/// width so iPad Split View and foldables switch on their own:
///
/// | Width | Layout | Navigation |
/// | --- | --- | --- |
/// | below 600 | one pane at a time: vaults, entries, the entry | a bottom bar: Vaults, Search, Generator, Settings |
/// | 600–900 | two panes: the entry list and the entry | a navigation rail |
/// | above 900 | three panes: the desktop's tree view | a navigation rail |
///
/// Every list refreshes by pull-to-refresh; the lock button locks (asking
/// first when a change is not written to GitHub yet).
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'mobile_autofill.dart';
import 'mobile_engine.dart';
import 'mobile_settings_view.dart';

/// The width below which the phone layout is used.
const double tomSecretsPhoneWidth = 600;

/// The width above which the three-pane layout is used.
const double tomSecretsWideWidth = 900;

/// How long before the provisioning profile's expiry the shell asks for a
/// reinstall (part-mobile, Edge cases).
final Duration tomSecretsProfileWarning = Duration(days: 2);

/// The shell.
class TomSecretsMobileShell extends TomStatefulWidget {
  /// The shell over [engine], copying through [clipboard]; constructed in
  /// the scope the phone package is mounted under, where it reads its texts.
  TomSecretsMobileShell({
    super.key,
    required this.engine,
    required this.clipboard,
    this.onForget,
    this.profileExpiry,
    this.clock = DateTime.now,
    this.autofill,
  });

  /// The Android Autofill service's platform side (Settings), or null.
  final TomSecretsAutofillPlatform? autofill;

  /// The engine (settings, refresh).
  final TomSecretsMobileEngine engine;

  /// The protected clipboard.
  final TomProtectedClipboard clipboard;

  /// Forgets this device's setup (the settings' "Set this device up
  /// again"), or null.
  final Future<void> Function()? onForget;

  /// When this build stops starting (iOS, free personal team), or null.
  final DateTime? profileExpiry;

  /// The clock.
  final DateTime Function() clock;

  @override
  State<TomSecretsMobileShell> createState() => _ShellState();
}

enum _Tab { vaults, search, generator, settings }

/// The `Text` element of [tab]'s label in the bottom bar and on the rail.
String _tabTextId(_Tab tab) => switch (tab) {
  _Tab.vaults => tomSecretsId('shell.tabs.vaultsText'),
  _Tab.search => tomSecretsId('shell.tabs.searchText'),
  _Tab.generator => tomSecretsId('shell.tabs.generatorText'),
  _Tab.settings => tomSecretsId('shell.tabs.settingsText'),
};

/// The text [key] of the element [id], under the current scope (call it in
/// `buildContent`), rendered with [params].
String _text(String id, String key, [Map<String, Object?>? params]) =>
    TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);

class _ShellState extends TomState<TomSecretsMobileShell> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  _Tab _tab = _Tab.vaults;
  StreamSubscription<TomSecretsBreachRun>? _breachRuns;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Each breach-check run is shown with "Turn off breach check" (DP-39);
    // a phone has no notification while the app is closed, as the check
    // runs only while it is open.
    _breachRuns ??= context.read<TomSecretsHealth>().runs.listen(_showRun);
  }

  @override
  void dispose() {
    unawaited(_breachRuns?.cancel());
    super.dispose();
  }

  void _showRun(TomSecretsBreachRun run) {
    if (!mounted) return;
    final health = context.read<TomSecretsHealth>();
    // Shown when the run ends: its texts read in the shell's scope then.
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      widget.constructionScope.runInScope(
        () => TomSnackBar(
          tomId: 'notifications.breachRun.shownMessage',
          key: const Key('tsm-mobile-breach-run'),
          duration: const Duration(seconds: 8),
          params: {
            'title': tomSecretsUiText(run.title),
            'body': tomSecretsUiText(run.body),
          },
          action: TomSnackBarAction(
            tomId: 'notifications.breachRun.turnOffButton',
            onPressed: _actions.trigger(
              'notifications.breachRun.turnOffButton',
              () => health.setBreachEnabled(false),
            ),
          ),
        ),
      ),
    );
  }

  /// The Health screen; a finding opens its entry.
  void _openHealth() {
    unawaited(
      Navigator.of(context).push(
        TomPageRoute<void>(
          scope: widget.constructionScope,
          builder: (context) => Scaffold(
            appBar: AppBar(title: TomText(tomId: 'shell.health.titleText')),
            body: tomSecretsUiScope.runInScope(
              () => TomSecretsHealthView(
                onOpen: (ref) {
                  final session = context.read<TomSecretsSession>();
                  session.selectedEntry = ref;
                  final title = session.entryOf(ref)?.label ?? '';
                  unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => Scaffold(
                          appBar: AppBar(title: Text(title)),
                          body: tomSecretsUiScope.runInScope(
                            () => TomSecretsEntryEditor(
                              ref: ref,
                              clipboard: widget.clipboard,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context) => LayoutBuilder(
    // Built at layout, outside the shell's scope: re-entered.
    builder: ScopeCapture().wrap2((BuildContext context, BoxConstraints box) {
      final width = box.maxWidth;
      final texts = TomTexts();
      final connection = context.watch<TomSecretsServiceConnection>();
      final body = switch (_tab) {
        // [D] Every unlocked realm at once (protocol.md 6.15), in each
        // layout.
        _Tab.vaults || _Tab.search when connection.allRealms =>
          tomSecretsUiScope.runInScope(
            () => TomSecretsAllRealmsView(
              onOpen: () => setState(() => _tab = _Tab.vaults),
            ),
          ),
        _Tab.vaults || _Tab.search =>
          width > tomSecretsWideWidth
              ? tomSecretsUiScope.runInScope(
                  () => TomSecretsVaultBrowser(clipboard: widget.clipboard),
                )
              : width >= tomSecretsPhoneWidth
              ? _TwoPanes(
                  clipboard: widget.clipboard,
                  search: _tab == _Tab.search,
                )
              : (_tab == _Tab.search
                    ? _SearchPane(clipboard: widget.clipboard)
                    : _VaultsPane(clipboard: widget.clipboard)),
        _Tab.generator => _GeneratorPane(clipboard: widget.clipboard),
        _Tab.settings => TomSecretsMobileSettingsView(
          engine: widget.engine,
          onForget: widget.onForget,
          autofill: widget.autofill,
          onHealth: _openHealth,
        ),
      };
      final destinations = [
        (Icons.lock_outline_rounded, _text(_tabTextId(_Tab.vaults), 'label')),
        (Icons.search_rounded, _text(_tabTextId(_Tab.search), 'label')),
        (Icons.password_rounded, _text(_tabTextId(_Tab.generator), 'label')),
        (Icons.settings_rounded, _text(_tabTextId(_Tab.settings), 'label')),
      ];
      final expiry = widget.profileExpiry;
      final reinstall =
          expiry != null &&
          expiry.difference(widget.clock()) < tomSecretsProfileWarning;
      // The keys due (this device's GitHub token): renewed by setting the
      // device up again, in Settings.
      final reminders = TomSecretsReminders(
        context.watch<TomSecretsServiceConnection>(),
        context.read<TomSecretsHost>().preferences,
      );
      final proposals = context
          .watch<TomSecretsServiceConnection>()
          .proposals
          .length;
      final inbox = context.watch<TomSecretsSession>().inbox;
      final banners = <Widget>[
        // A change saved on this phone that waits for GitHub (tsm_ux17);
        // always in the tree, so the notice of its write comes.
        // tom_secrets_ui's banners are constructed in its mount (`ui`).
        tomSecretsUiScope.runInScope(TomSecretsWaitingSaveBanner.new),
        // The public demo vault (store publishing, D8).
        if (tomSecretsShowsDemoVault(context.watch<TomSecretsSession>()))
          tomSecretsUiScope.runInScope(
            // An id of tom_secrets_ui's texts, read in its scope.
            () => TomSecretsDemoBanner(hintId: tomSecretsPhoneDemoHintId),
          ),
        // Shares in the user's inbox folders (part-sharing).
        if (inbox.isNotEmpty)
          MaterialBanner(
            key: const Key('tsm-mobile-inbox'),
            leading: const Icon(Icons.move_to_inbox_outlined),
            content: Text(
              inbox.length == 1
                  ? tomSecretsUiText(inbox.single.title)
                  : texts.count('banners.inbox.sharesMessage', inbox.length),
            ),
            actions: [
              TomTextButton(
                tomId: 'banners.inbox.openButton',
                key: const Key('tsm-mobile-inbox-open'),
                onPressed: _actions.trigger(
                  'banners.inbox.openButton',
                  () => tomSecretsOpenMobileShares(context),
                ),
              ),
            ],
          ),
        // Logins the Autofill service saw submitted (onSaveRequest).
        if (proposals > 0)
          MaterialBanner(
            key: const Key('tsm-mobile-proposals'),
            leading: const Icon(Icons.add_task_rounded),
            content: Text(
              texts.count('banners.proposals.loginsMessage', proposals),
            ),
            actions: [
              TomTextButton(
                tomId: 'banners.proposals.reviewButton',
                key: const Key('tsm-mobile-proposals-open'),
                onPressed: _actions.trigger(
                  'banners.proposals.reviewButton',
                  () => Navigator.of(context).push(
                    TomPageRoute<void>(
                      scope: widget.constructionScope,
                      builder: (_) => Scaffold(
                        appBar: AppBar(
                          title: TomText(tomId: 'banners.proposals.titleText'),
                        ),
                        body: tomSecretsUiScope.runInScope(
                          TomSecretsProposalsView.new,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        if (reinstall)
          MaterialBanner(
            key: const Key('tsm-mobile-reinstall'),
            leading: const Icon(Icons.update_rounded),
            content: TomText(
              tomId: 'banners.reinstall.reinstallText',
              params: {
                // The platform's own wording of the date (data).
                'date': MaterialLocalizations.of(
                  context,
                ).formatMediumDate(expiry.toLocal()),
              },
            ),
            actions: const [SizedBox.shrink()],
          ),
        if (reminders.shown.isNotEmpty && _tab != _Tab.settings)
          tomSecretsUiScope.runInScope(
            () => TomSecretsReminderBanner(
              keys: reminders.shown,
              // An element of tom_secrets_ui, read and declared there.
              openButtonId: tomSecretsReminderOpenSettingsId,
              onOpen: () => setState(() => _tab = _Tab.settings),
              onSnooze: () async {
                await reminders.snooze(reminders.shown);
                if (mounted) setState(() {});
              },
            ),
          ),
      ];
      final content = banners.isEmpty
          ? body
          : Column(
              children: [
                ...banners,
                Expanded(child: body),
              ],
            );
      final scaffold = Scaffold(
        appBar: AppBar(
          title: TomText(tomId: 'shell.top.titleText'),
          actions: [
            // [D] The realm worked in, the realms in a sheet.
            tomSecretsUiScope.runInScope(
              () => TomSecretsRealmButton(
                onAllRealms: () => setState(() {
                  if (_tab != _Tab.search) _tab = _Tab.vaults;
                }),
              ),
            ),
            if (context.watch<TomSecretsSession>().saving.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(right: TomSecretsSpacing.xs),
                child: tomSecretsUiScope.runInScope(
                  TomSecretsSavingIndicator.new,
                ),
              ),
            Builder(
              // Built later, outside the shell's scope: re-entered.
              builder: ScopeCapture().wrap1((BuildContext context) {
                final refresher = context.watch<TomSecretsRefresher>();
                final last = refresher.lastFetch;
                return TomIconButton(
                  tomId: 'shell.top.syncIconButton',
                  key: const Key('tsm-mobile-sync'),
                  params: {
                    'time': last == null ? null : tomSecretsClockTime(last),
                  },
                  icon: refresher.refreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_rounded),
                  onPressed: refresher.refreshing
                      ? null
                      : _actions.trigger(
                          'shell.top.syncIconButton',
                          () => _sync(context),
                        ),
                );
              }),
            ),
            TomIconButton(
              tomId: 'shell.top.lockIconButton',
              key: const Key('tsm-mobile-lock'),
              icon: const Icon(Icons.lock_rounded),
              onPressed: _actions.trigger(
                'shell.top.lockIconButton',
                () => _lock(context),
              ),
            ),
          ],
        ),
        body: width >= tomSecretsPhoneWidth
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: _tab.index,
                    labelType: NavigationRailLabelType.all,
                    // [D] The realms, as on the desktop's rail.
                    leading: tomSecretsUiScope.runInScope(
                      () => TomSecretsRealmSwitcher(
                        onAllRealms: () => setState(() {
                          if (_tab != _Tab.search) _tab = _Tab.vaults;
                        }),
                      ),
                    ),
                    onDestinationSelected: (i) =>
                        setState(() => _tab = _Tab.values[i]),
                    destinations: [
                      for (final (icon, label) in destinations)
                        NavigationRailDestination(
                          icon: Icon(icon),
                          label: Text(label),
                        ),
                    ],
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(child: content),
                ],
              )
            : content,
        bottomNavigationBar: width < tomSecretsPhoneWidth
            ? NavigationBar(
                key: const Key('tsm-mobile-tabs'),
                selectedIndex: _tab.index,
                onDestinationSelected: (i) =>
                    setState(() => _tab = _Tab.values[i]),
                destinations: [
                  for (final (icon, label) in destinations)
                    NavigationDestination(icon: Icon(icon), label: label),
                ],
              )
            : null,
      );
      return scaffold;
    }),
  );

  Future<void> _sync(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final refresher = context.read<TomSecretsRefresher>();
    await refresher.refresh();
    if (refresher.problem case final problem?) {
      // The service's own message (data).
      messenger?.showSnackBar(
        TomSnackBar(scope: widget.constructionScope, content: Text(problem)),
      );
    }
  }

  Future<void> _lock(BuildContext context) async {
    final connection = context.read<TomSecretsServiceConnection>();
    final pending = connection.stores.values.fold<int>(
      0,
      (n, s) => n + s.notPushed,
    );
    if (pending > 0) {
      final write = await TomDialogs.showDialog<bool>(
        context: context,
        // The dialog reads the shell's texts, whatever context opened it.
        builder: (context) => widget.constructionScope.runInScope(() {
          final actions = TomSecretsActions();
          return TomAlertDialog(
            tomId: 'shell.lock.notWrittenDialog',
            content: Text(
              TomTexts().count('shell.lock.pendingMessage', pending),
            ),
            actions: [
              TomTextButton(
                tomId: 'shell.lock.discardButton',
                key: const Key('tsm-mobile-lock-discard'),
                onPressed: actions.trigger(
                  'shell.lock.discardButton',
                  () => Navigator.of(context).pop(false),
                ),
              ),
              TomFilledButton(
                tomId: 'shell.lock.writeNowButton',
                key: const Key('tsm-mobile-lock-write'),
                onPressed: actions.trigger(
                  'shell.lock.writeNowButton',
                  () => Navigator.of(context).pop(true),
                ),
              ),
            ],
          );
        }),
      );
      if (write == null) return;
      if (write) {
        try {
          await connection.reload();
        } on TomSecretsAdminException {
          // Still not written: the user chose to lock anyway below only on
          // Discard; stay unlocked.
          return;
        }
      }
    }
    await connection.lock();
  }
}

/// [build]'s widget with a context whose nearest Tom widget is constructed
/// in tom_secrets_ui's mount (`ui`): tom_secrets_ui's functions that take
/// their scope from a context (its dialogs) read their texts there. [build]
/// itself runs in the scope current now (the phone's).
Widget _withUiContext(Widget Function(BuildContext uiContext) build) {
  final phone = ScopeCapture();
  return tomSecretsUiScope.runInScope(() => _UiContext(phone.wrap1(build)));
}

class _UiContext extends TomStatefulWidget {
  _UiContext(this.build);

  final Widget Function(BuildContext uiContext) build;

  @override
  State<_UiContext> createState() => _UiContextState();
}

// A plain State: [_UiContext.build] enters the phone's scope itself.
class _UiContextState extends State<_UiContext> {
  @override
  Widget build(BuildContext context) => widget.build(context);
}

/// The open vaults: each with its kind, state, last fetch and changes not
/// written; a tap lists its entries.
class _VaultsPane extends TomStatelessWidget {
  _VaultsPane({required this.clipboard});

  final TomProtectedClipboard clipboard;

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final connection = context.watch<TomSecretsServiceConnection>();
    if (session.loading && session.vaults.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final actions = TomSecretsActions();
    return RefreshIndicator(
      onRefresh: () => connection.reload().catchError((Object _) {}),
      child: ListView(
        key: const Key('tsm-mobile-vaults'),
        children: [
          if (session.conflictRows.isNotEmpty)
            TomListTile(
              tomId: 'shell.vaults.conflictsTile',
              params: {'count': session.conflictRows.length},
              key: const Key('tsm-mobile-conflicts'),
              leading: const Icon(Icons.call_split_rounded),
              onTap: actions.trigger(
                'shell.vaults.conflictsTile',
                () => Navigator.of(context).push(
                  TomPageRoute<void>(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        title: TomText(tomId: 'shell.conflicts.titleText'),
                      ),
                      body: tomSecretsUiScope.runInScope(
                        () => TomSecretsConflictsView(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          for (final v in session.vaults)
            TomListTile(
              tomId: 'shell.vaults.vaultTile',
              params: {
                'store': v.store,
                'parts': _stateParts(connection.stores[v.store], session, v),
              },
              key: Key('tsm-mobile-vault-${v.store}'),
              leading: const Icon(Icons.inventory_2_outlined),
              // An older file was put back (protocol.md 6.8): the phone
              // writes nothing to the vault until the user chooses.
              trailing: (connection.stores[v.store]?.rolledBack ?? false)
                  ? _withUiContext(
                      (uiContext) => TomTextButton(
                        tomId: 'shell.vaults.chooseButton',
                        key: Key('tsm-mobile-rolled-back-${v.store}'),
                        onPressed: actions.trigger(
                          'shell.vaults.chooseButton',
                          () => tomSecretsShowRolledBackQuestion(
                            uiContext,
                            v.store,
                          ),
                        ),
                      ),
                    )
                  : null,
              onTap: actions.trigger('shell.vaults.vaultTile', () {
                session.selectGroup(v.store, null);
                unawaited(
                  Navigator.of(context).push(
                    TomPageRoute<void>(
                      builder: (_) =>
                          _EntriesPage(store: v.store, clipboard: clipboard),
                    ),
                  ),
                );
              }),
            ),
          for (final f in session.failures)
            ListTile(
              leading: const Icon(Icons.error_outline_rounded),
              title: Text(f.store),
              subtitle: Text(tomSecretsUiText(f.message)),
            ),
        ],
      ),
    );
  }

  /// The parts of a vault's state line, each a text read under the current
  /// scope (call it in `buildContent`); none: the vault is current.
  static List<String> _stateParts(
    TomSecretsStoreState? state,
    TomSecretsSession session,
    TomSecretsOpenVault vault,
  ) => [
    if (state?.rolledBack ?? false)
      _text(tomSecretsId('shell.vaults.rolledBackText'), 'label'),
    if (session.readOnlyReason(vault.store) case final why?)
      tomSecretsUiText(why),
    if (state?.state == 'token_expired')
      _text(tomSecretsId('shell.vaults.tokenExpiredText'), 'label'),
    if (state?.fetchedAt case final at?)
      _text(tomSecretsId('shell.vaults.fetchedText'), 'label', {
        'ago': _ago(at),
        'size': switch (state?.fetchedBytes) {
          final bytes? => _size(bytes),
          null => null,
        },
      }),
    if ((state?.notPushed ?? 0) > 0)
      TomTexts().count('shell.vaults.notWrittenMessage', state!.notPushed),
  ];

  static String _size(int bytes) => bytes < 1024
      ? _text(tomSecretsId('shell.vaults.bytesText'), 'label', {'bytes': bytes})
      : bytes < 1 << 20
      ? _text(tomSecretsId('shell.vaults.kilobytesText'), 'label', {
          'kilobytes': (bytes / 1024).round(),
        })
      : _text(tomSecretsId('shell.vaults.megabytesText'), 'label', {
          'megabytes': (bytes / (1 << 20)).toStringAsFixed(1),
        });

  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) {
      return _text(tomSecretsId('shell.vaults.justNowText'), 'label');
    }
    if (d.inHours < 1) {
      return _text(tomSecretsId('shell.vaults.minutesAgoText'), 'label', {
        'minutes': d.inMinutes,
      });
    }
    return _text(tomSecretsId('shell.vaults.hoursAgoText'), 'label', {
      'hours': d.inHours,
    });
  }
}

/// One vault's entries (its root group's, or every entry of it through the
/// search's list view).
class _EntriesPage extends TomStatelessWidget {
  _EntriesPage({required this.store, required this.clipboard});

  final String store;
  final TomProtectedClipboard clipboard;

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final entries = [
      for (final e in session.browsable)
        if (e.ref.store == store) e,
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final actions = TomSecretsActions();
    return Scaffold(
      appBar: AppBar(
        title: Text(store),
        actions: [
          if (session.readOnlyReason(store) == null)
            _withUiContext(
              (uiContext) => TomIconButton(
                tomId: 'shell.entries.newEntryIconButton',
                icon: const Icon(Icons.add_rounded),
                onPressed: actions.trigger(
                  'shell.entries.newEntryIconButton',
                  () => tomSecretsNewEntry(uiContext),
                ),
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => context
            .read<TomSecretsServiceConnection>()
            .reload()
            .catchError((Object _) {}),
        child: _EntryList(entries: entries, clipboard: clipboard),
      ),
    );
  }
}

class _EntryList extends TomStatelessWidget {
  _EntryList({required this.entries, required this.clipboard, this.onSelected});

  final List<TomSecretsEntryView> entries;
  final TomProtectedClipboard clipboard;
  final void Function(TomSecretsEntryRef ref)? onSelected;

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    return ListView.builder(
      key: const Key('tsm-mobile-entries'),
      itemCount: entries.length,
      // Rows are built later, outside the list's scope: re-entered.
      itemBuilder: ScopeCapture().wrap2((BuildContext context, int i) {
        final e = entries[i];
        return TomListTile(
          tomId: 'shell.entries.entryTile',
          params: {'title': e.title},
          key: Key('tsm-mobile-entry-${e.title}'),
          // Beside the open entry (two panes): the entry that is open.
          selected:
              onSelected != null &&
              context.watch<TomSecretsSession>().selectedEntry == e.ref,
          selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
          leading: TomSecretsTypeAvatar(e.type),
          // The product's own entry (Settings › "Show the app's own
          // groups"): read-only.
          trailing: e.isProduct
              ? Icon(
                  Icons.lock_outline_rounded,
                  key: Key('tsm-mobile-entry-product-${e.title}'),
                  size: 18,
                )
              : null,
          // The entry's own values (data).
          subtitle: Text(
            [
              if (e.userName.isNotEmpty) e.userName,
              if (e.url.isNotEmpty) e.url,
              if (e.isProduct) [e.ref.store, ...e.groups].join(' / '),
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onTap: actions.trigger('shell.entries.entryTile', () {
            final session = context.read<TomSecretsSession>();
            session.selectedEntry = e.ref;
            if (onSelected != null) {
              onSelected!(e.ref);
              return;
            }
            unawaited(
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: Text(e.title)),
                    body: tomSecretsUiScope.runInScope(
                      () => TomSecretsEntryEditor(
                        ref: e.ref,
                        clipboard: clipboard,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        );
      }),
    );
  }
}

/// Search over every open vault, by title, user name, URL or key.
class _SearchPane extends TomStatelessWidget {
  _SearchPane({required this.clipboard, this.onSelected});

  final TomProtectedClipboard clipboard;
  final void Function(TomSecretsEntryRef ref)? onSelected;

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          child: TomTextField(
            tomId: 'shell.search.vaultsSearchField',
            key: const Key('tsm-mobile-search'),
            autofocus: onSelected == null,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
            ),
            onChanged: (q) => session.query = q,
          ),
        ),
        Expanded(
          child: _EntryList(
            entries: [
              for (final e in session.listResults)
                if (!e.inRecycleBin) e,
            ],
            clipboard: clipboard,
            onSelected: onSelected,
          ),
        ),
      ],
    );
  }
}

/// Tablet in portrait: the entry list and the entry side by side.
class _TwoPanes extends TomStatelessWidget {
  _TwoPanes({required this.clipboard, required this.search});

  final TomProtectedClipboard clipboard;
  final bool search;

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final selected = session.selectedEntry;
    return Row(
      children: [
        SizedBox(
          width: 320,
          child: _SearchPane(clipboard: clipboard, onSelected: (_) {}),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: selected == null || session.entryOf(selected) == null
              ? Center(child: TomText(tomId: 'shell.twoPanes.pickEntryText'))
              : tomSecretsUiScope.runInScope(
                  () => TomSecretsEntryEditor(
                    key: ValueKey(selected),
                    ref: selected,
                    clipboard: clipboard,
                  ),
                ),
        ),
      ],
    );
  }
}

/// The password generator on its own: a password made and copied.
class _GeneratorPane extends TomStatefulWidget {
  _GeneratorPane({required this.clipboard});

  final TomProtectedClipboard clipboard;

  @override
  State<_GeneratorPane> createState() => _GeneratorPaneState();
}

class _GeneratorPaneState extends TomState<_GeneratorPane> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  String? _made;

  @override
  Widget buildContent(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(TomSecretsSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TomText(tomId: 'shell.generator.introText'),
          SizedBox(height: TomSecretsSpacing.l),
          _withUiContext(
            (uiContext) => TomFilledButton(
              tomId: 'shell.generator.generateButton',
              key: const Key('tsm-mobile-generate'),
              icon: const Icon(Icons.password_rounded),
              onPressed: _actions.trigger(
                'shell.generator.generateButton',
                () async {
                  final made = await tomSecretsShowGenerator(uiContext);
                  if (made != null && mounted) setState(() => _made = made);
                },
              ),
            ),
          ),
          if (_made != null) ...[
            SizedBox(height: TomSecretsSpacing.l),
            SelectableText(_made!, key: const Key('tsm-mobile-generated')),
            TomTextButton(
              tomId: 'shell.generator.copyButton',
              icon: const Icon(Icons.copy_rounded),
              onPressed: _actions.trigger(
                'shell.generator.copyButton',
                () => widget.clipboard.copy(_made!),
              ),
            ),
          ],
        ],
      ),
    ),
  );
}
