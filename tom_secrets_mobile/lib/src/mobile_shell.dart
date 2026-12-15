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

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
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
class TomSecretsMobileShell extends StatefulWidget {
  /// The shell over [engine], copying through [clipboard].
  const TomSecretsMobileShell({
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

class _ShellState extends State<TomSecretsMobileShell> {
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
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        key: const Key('tsm-mobile-breach-run'),
        duration: const Duration(seconds: 8),
        content: Text(
          '${tomSecretsUiText(run.title)}. ${tomSecretsUiText(run.body)}',
        ),
        action: SnackBarAction(
          label: 'Turn off breach check',
          onPressed: () => unawaited(health.setBreachEnabled(false)),
        ),
      ),
    );
  }

  /// The Health screen; a finding opens its entry.
  void _openHealth() {
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => Scaffold(
            appBar: AppBar(title: const Text('Health')),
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
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = box.maxWidth;
      final body = switch (_tab) {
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
        (Icons.lock_outline_rounded, 'Vaults'),
        (Icons.search_rounded, 'Search'),
        (Icons.password_rounded, 'Generator'),
        (Icons.settings_rounded, 'Settings'),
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
            () => TomSecretsDemoBanner(hintId: 'shell.demo.phoneHintText'),
          ),
        // Shares in the user's inbox folders (part-sharing).
        if (inbox.isNotEmpty)
          MaterialBanner(
            key: const Key('tsm-mobile-inbox'),
            leading: const Icon(Icons.move_to_inbox_outlined),
            content: Text(
              inbox.length == 1
                  ? tomSecretsUiText(inbox.single.title)
                  : '${inbox.length} shares in your inbox',
            ),
            actions: [
              TextButton(
                key: const Key('tsm-mobile-inbox-open'),
                onPressed: () => unawaited(tomSecretsOpenMobileShares(context)),
                child: const Text('Open'),
              ),
            ],
          ),
        // Logins the Autofill service saw submitted (onSaveRequest).
        if (proposals > 0)
          MaterialBanner(
            key: const Key('tsm-mobile-proposals'),
            leading: const Icon(Icons.add_task_rounded),
            content: Text(
              proposals == 1 ? 'A login to save' : '$proposals logins to save',
            ),
            actions: [
              TextButton(
                key: const Key('tsm-mobile-proposals-open'),
                onPressed: () => unawaited(
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Scaffold(
                        appBar: AppBar(title: const Text('Proposals')),
                        body: tomSecretsUiScope.runInScope(
                          TomSecretsProposalsView.new,
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('Review'),
              ),
            ],
          ),
        if (reinstall)
          MaterialBanner(
            key: const Key('tsm-mobile-reinstall'),
            leading: const Icon(Icons.update_rounded),
            content: Text(
              'This build stops starting on '
              '${MaterialLocalizations.of(context).formatMediumDate(expiry.toLocal())}'
              ': install it again from Xcode.',
            ),
            actions: const [SizedBox.shrink()],
          ),
        if (reminders.shown.isNotEmpty && _tab != _Tab.settings)
          tomSecretsUiScope.runInScope(
            () => TomSecretsReminderBanner(
              keys: reminders.shown,
              openButtonId: 'shell.reminders.openSettingsButton',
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
          title: const Text('Tom Secrets'),
          actions: [
            if (context.watch<TomSecretsSession>().saving.isNotEmpty)
              Padding(
                padding: EdgeInsets.only(right: TomSecretsSpacing.xs),
                child: tomSecretsUiScope.runInScope(
                  TomSecretsSavingIndicator.new,
                ),
              ),
            Builder(
              builder: (context) {
                final refresher = context.watch<TomSecretsRefresher>();
                final last = refresher.lastFetch;
                return IconButton(
                  key: const Key('tsm-mobile-sync'),
                  tooltip: last == null
                      ? 'Sync'
                      : 'Sync (fetched ${tomSecretsClockTime(last)})',
                  icon: refresher.refreshing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync_rounded),
                  onPressed: refresher.refreshing
                      ? null
                      : () => unawaited(_sync(context)),
                );
              },
            ),
            IconButton(
              key: const Key('tsm-mobile-lock'),
              tooltip: 'Lock',
              icon: const Icon(Icons.lock_rounded),
              onPressed: () => unawaited(_lock(context)),
            ),
          ],
        ),
        body: width >= tomSecretsPhoneWidth
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: _tab.index,
                    labelType: NavigationRailLabelType.all,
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
    },
  );

  Future<void> _sync(BuildContext context) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final refresher = context.read<TomSecretsRefresher>();
    await refresher.refresh();
    if (refresher.problem case final problem?) {
      messenger?.showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  Future<void> _lock(BuildContext context) async {
    final connection = context.read<TomSecretsServiceConnection>();
    final pending = connection.stores.values.fold<int>(
      0,
      (n, s) => n + s.notPushed,
    );
    if (pending > 0) {
      final write = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Not written to GitHub'),
          content: Text(
            '$pending change${pending == 1 ? ' is' : 's are'} not written to '
            'GitHub yet. Locking drops ${pending == 1 ? 'it' : 'them'}: this '
            'device keeps no copy.',
          ),
          actions: [
            TextButton(
              key: const Key('tsm-mobile-lock-discard'),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Discard'),
            ),
            FilledButton(
              key: const Key('tsm-mobile-lock-write'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Write now'),
            ),
          ],
        ),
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

/// The open vaults: each with its kind, state, last fetch and changes not
/// written; a tap lists its entries.
class _VaultsPane extends StatelessWidget {
  const _VaultsPane({required this.clipboard});

  final TomProtectedClipboard clipboard;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final connection = context.watch<TomSecretsServiceConnection>();
    if (session.loading && session.vaults.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    return RefreshIndicator(
      onRefresh: () => connection.reload().catchError((Object _) {}),
      child: ListView(
        key: const Key('tsm-mobile-vaults'),
        children: [
          if (session.conflictRows.isNotEmpty)
            ListTile(
              key: const Key('tsm-mobile-conflicts'),
              leading: const Icon(Icons.call_split_rounded),
              title: Text('${session.conflictRows.length} conflicts to settle'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                    appBar: AppBar(title: const Text('Conflicts')),
                    body: tomSecretsUiScope.runInScope(
                      () => TomSecretsConflictsView(),
                    ),
                  ),
                ),
              ),
            ),
          for (final v in session.vaults)
            ListTile(
              key: Key('tsm-mobile-vault-${v.store}'),
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(v.store),
              subtitle: Text(
                _stateLine(connection.stores[v.store], session, v),
              ),
              // An older file was put back (protocol.md 6.8): the phone
              // writes nothing to the vault until the user chooses.
              trailing: (connection.stores[v.store]?.rolledBack ?? false)
                  ? TextButton(
                      key: Key('tsm-mobile-rolled-back-${v.store}'),
                      onPressed: () =>
                          tomSecretsShowRolledBackQuestion(context, v.store),
                      child: const Text('Choose…'),
                    )
                  : null,
              onTap: () {
                session.selectGroup(v.store, null);
                unawaited(
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          _EntriesPage(store: v.store, clipboard: clipboard),
                    ),
                  ),
                );
              },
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

  static String _stateLine(
    TomSecretsStoreState? state,
    TomSecretsSession session,
    TomSecretsOpenVault vault,
  ) {
    final parts = <String>[
      if (state?.rolledBack ?? false)
        'an older file was put back: choose how to go on',
      if (session.readOnlyReason(vault.store) case final why?)
        tomSecretsUiText(why),
      if (state?.state == 'token_expired')
        'GitHub refused this device\'s token: Settings › Set this device up '
            'again',
      if (state?.fetchedAt case final at?)
        'fetched ${_ago(at)}'
            '${state?.fetchedBytes == null ? '' : ' (${_size(state!.fetchedBytes!)})'}',
      if ((state?.notPushed ?? 0) > 0)
        '${state!.notPushed} change${state.notPushed == 1 ? '' : 's'} not '
            'written to GitHub',
    ];
    return parts.isEmpty ? 'current' : parts.join(' · ');
  }

  static String _size(int bytes) => bytes < 1024
      ? '$bytes B'
      : bytes < 1 << 20
      ? '${(bytes / 1024).round()} KB'
      : '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';

  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    return '${d.inHours} h ago';
  }
}

/// One vault's entries (its root group's, or every entry of it through the
/// search's list view).
class _EntriesPage extends StatelessWidget {
  const _EntriesPage({required this.store, required this.clipboard});

  final String store;
  final TomProtectedClipboard clipboard;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final entries = [
      for (final e in session.browsable)
        if (e.ref.store == store) e,
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return Scaffold(
      appBar: AppBar(
        title: Text(store),
        actions: [
          if (session.readOnlyReason(store) == null)
            IconButton(
              tooltip: 'New entry',
              icon: const Icon(Icons.add_rounded),
              onPressed: () => unawaited(tomSecretsNewEntry(context)),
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

class _EntryList extends StatelessWidget {
  const _EntryList({
    required this.entries,
    required this.clipboard,
    this.onSelected,
  });

  final List<TomSecretsEntryView> entries;
  final TomProtectedClipboard clipboard;
  final void Function(TomSecretsEntryRef ref)? onSelected;

  @override
  Widget build(BuildContext context) => ListView.builder(
    key: const Key('tsm-mobile-entries'),
    itemCount: entries.length,
    itemBuilder: (context, i) {
      final e = entries[i];
      return ListTile(
        key: Key('tsm-mobile-entry-${e.title}'),
        // Beside the open entry (two panes): the entry that is open.
        selected:
            onSelected != null &&
            context.watch<TomSecretsSession>().selectedEntry == e.ref,
        selectedTileColor: Theme.of(context).colorScheme.secondaryContainer,
        leading: TomSecretsTypeAvatar(e.type),
        title: Text(e.title.isEmpty ? '(untitled)' : e.title),
        // The product's own entry (Settings › "Show the app's own
        // groups"): read-only.
        trailing: e.isProduct
            ? Icon(
                Icons.lock_outline_rounded,
                key: Key('tsm-mobile-entry-product-${e.title}'),
                size: 18,
              )
            : null,
        subtitle: Text(
          [
            if (e.userName.isNotEmpty) e.userName,
            if (e.url.isNotEmpty) e.url,
            if (e.isProduct) [e.ref.store, ...e.groups].join(' / '),
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        onTap: () {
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
                    () =>
                        TomSecretsEntryEditor(ref: e.ref, clipboard: clipboard),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}

/// Search over every open vault, by title, user name, URL or key.
class _SearchPane extends StatelessWidget {
  const _SearchPane({required this.clipboard, this.onSelected});

  final TomProtectedClipboard clipboard;
  final void Function(TomSecretsEntryRef ref)? onSelected;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          child: TextField(
            key: const Key('tsm-mobile-search'),
            autofocus: onSelected == null,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Search every vault',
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
class _TwoPanes extends StatelessWidget {
  const _TwoPanes({required this.clipboard, required this.search});

  final TomProtectedClipboard clipboard;
  final bool search;

  @override
  Widget build(BuildContext context) {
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
              ? const Center(child: Text('Pick an entry'))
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
class _GeneratorPane extends StatefulWidget {
  const _GeneratorPane({required this.clipboard});

  final TomProtectedClipboard clipboard;

  @override
  State<_GeneratorPane> createState() => _GeneratorPaneState();
}

class _GeneratorPaneState extends State<_GeneratorPane> {
  String? _made;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: EdgeInsets.all(TomSecretsSpacing.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('A password for something outside the vaults.'),
          SizedBox(height: TomSecretsSpacing.l),
          FilledButton.icon(
            key: const Key('tsm-mobile-generate'),
            icon: const Icon(Icons.password_rounded),
            label: const Text('Generate'),
            onPressed: () async {
              final made = await tomSecretsShowGenerator(context);
              if (made != null) setState(() => _made = made);
            },
          ),
          if (_made != null) ...[
            SizedBox(height: TomSecretsSpacing.l),
            SelectableText(_made!, key: const Key('tsm-mobile-generated')),
            TextButton.icon(
              icon: const Icon(Icons.copy_rounded),
              label: const Text('Copy'),
              onPressed: () => unawaited(widget.clipboard.copy(_made!)),
            ),
          ],
        ],
      ),
    ),
  );
}
