// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The vault browser (part-app, Screens › Vault browser, BP-24): the tree
/// view (group tree, entry list, details) and the list view (one list with
/// vault, type and tag filters, details beside it), each in the vault-aware
/// or the uniform view (BP-25, [tomSecretsEntryDetails]). Overlay groups
/// (`@host:…`) are not folders: they show as the entry's overlays. The
/// product's own groups (`.tom-secrets`, `tsm.grants`, `tsm.sharing`) and
/// each vault's metadata entry are hidden; "Show the app's own groups" (a
/// vault's menu, the list view's filters) shows them read-only, never as a
/// place to move into. Multi-select moves, tags and deletes (to the recycle
/// bin); groups are created, renamed and moved in the tree.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import 'export_dialog.dart';
import '../state/service_connection.dart';
import '../state/overlays.dart' show TomSecretsGrantUse;
import '../widgets/split_pane.dart';
import '../state/session_state.dart';
import '../widgets/development_checks.dart';
import '../widgets/style.dart';
import 'entry_editor.dart';
import 'gate_screens.dart';
import 'new_vault_dialog.dart';
import 'remove_vault_dialog.dart';
import 'rewritten_question.dart';
import 'share_dialogs.dart';
import '../widgets/selectable.dart' show tomSecretsCopyAction;

/// The width below which the vault browser shows two panes (tsm_ux18):
/// below it the entries' pane falls to its minimum beside the tree and an
/// editor of 360 (the three panes' minimums and dividers take 796). The
/// desktop window at its minimum (960) leaves about 880 beside the rail; a
/// 13" tablet in portrait (about 950 beside its rail) keeps three.
const double tomSecretsVaultsNarrowWidth = 900;

/// The browser in the view the session has chosen: three panes (the tree or
/// the list view's filters, the entries, the editor), or below
/// [tomSecretsVaultsNarrowWidth] two (the entries, or the tree or filters
/// in their place, beside the editor).
class TomSecretsVaultBrowser extends StatelessWidget {
  /// The browser; [clipboard] is the protected clipboard.
  const TomSecretsVaultBrowser({super.key, required this.clipboard});

  /// The protected clipboard the editor copies through.
  final TomProtectedClipboard clipboard;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    if (session.loading && session.vaults.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final selected = session.selectedEntry;
    final details = selected == null
        ? const Center(child: Text('Choose an entry.'))
        : TomSecretsEntryEditor(
            key: ValueKey(selected),
            ref: selected,
            clipboard: clipboard,
          );
    final results = session.listView
        ? session.listResults
        : session.groupResults;
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < tomSecretsVaultsNarrowWidth
          ? _NarrowBrowser(
              key: ValueKey(session.listView),
              results: results,
              details: details,
            )
          : _wide(context, session, results, details),
    );
  }

  /// The three panes: the tree (or the list view's filters), the entries,
  /// the editor.
  Widget _wide(
    BuildContext context,
    TomSecretsSession session,
    List<TomSecretsEntryView> results,
    Widget details,
  ) {
    // The dividers drag (tsm_ux13); each layout keeps its own widths.
    return TomSecretsSplitPane(
      key: ValueKey(session.listView),
      preferenceKey: session.listView
          ? TomSecretsLayoutPreferences.vaultsList
          : TomSecretsLayoutPreferences.vaultsTree,
      preferences: context.read<TomSecretsHost>().preferences,
      panes: [
        TomSecretsPane(
          name: session.listView ? 'filters' : 'tree',
          defaultWidth: 260,
          minWidth: 180,
          child: session.listView ? const _ListFilters() : const _GroupTree(),
        ),
        TomSecretsPane(
          name: 'list',
          defaultWidth: 360,
          minWidth: 240,
          child: _EntryList(entries: results, showPath: session.listView),
        ),
        TomSecretsPane(name: 'editor', minWidth: 360, child: details),
      ],
    );
  }
}

/// The vault browser in two panes: on the left the entries, or the tree
/// (the list view's filters) in their place, chosen above them; on the
/// right the editor. Choosing a group or vault in the tree shows its
/// entries.
class _NarrowBrowser extends StatefulWidget {
  const _NarrowBrowser({
    super.key,
    required this.results,
    required this.details,
  });

  final List<TomSecretsEntryView> results;
  final Widget details;

  @override
  State<_NarrowBrowser> createState() => _NarrowBrowserState();
}

class _NarrowBrowserState extends State<_NarrowBrowser> {
  /// Whether the tree (or the filters) stands in place of the entries.
  bool _side = false;
  (String?, Object?)? _chosen;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    // A group or vault chosen in the tree: its entries are what the user
    // looks for next.
    final chosen = (session.selectedStore, session.selectedGroup);
    if (_chosen != null && chosen != _chosen && _side && !session.listView) {
      _side = false;
    }
    _chosen = chosen;
    final list = session.listView;
    final left = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          child: SegmentedButton<bool>(
            key: const Key('tsm-narrow-side'),
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: true,
                icon: Icon(
                  list
                      ? Icons.filter_list_rounded
                      : Icons.account_tree_outlined,
                ),
                label: Text(list ? 'Filters' : 'Groups'),
              ),
              const ButtonSegment(
                value: false,
                icon: Icon(Icons.view_list_outlined),
                label: Text('Entries'),
              ),
            ],
            selected: {_side},
            onSelectionChanged: (s) => setState(() => _side = s.single),
          ),
        ),
        Expanded(
          child: _side
              ? (list ? const _ListFilters() : const _GroupTree())
              : _EntryList(entries: widget.results, showPath: list),
        ),
      ],
    );
    return TomSecretsSplitPane(
      preferenceKey: TomSecretsLayoutPreferences.vaultsNarrow,
      preferences: context.read<TomSecretsHost>().preferences,
      panes: [
        TomSecretsPane(
          name: 'side',
          defaultWidth: 320,
          minWidth: 240,
          child: left,
        ),
        TomSecretsPane(name: 'editor', minWidth: 360, child: widget.details),
      ],
    );
  }
}

/// Asks [title] with [text]; answers whether [action] was chosen.
Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(title),
        content: SizedBox(width: 420, child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-confirm'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialog).colorScheme.error,
              foregroundColor: Theme.of(dialog).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialog).pop(true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

Future<String?> _ask(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) => showDialog<String>(
  context: context,
  builder: (_) => _AskDialog(title: title, label: label, initial: initial),
);

/// A dialog asking for one line of text. It owns its controller, so the
/// field keeps it while the dialog animates out.
class _AskDialog extends StatefulWidget {
  const _AskDialog({
    required this.title,
    required this.label,
    required this.initial,
  });

  final String title;
  final String label;
  final String initial;

  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends State<_AskDialog> {
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      key: const Key('tsm-ask'),
      controller: _text,
      autofocus: true,
      decoration: InputDecoration(labelText: widget.label),
      onSubmitted: (v) => Navigator.of(context).pop(v.trim()),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const Key('tsm-ask-ok'),
        onPressed: () => Navigator.of(context).pop(_text.text.trim()),
        child: const Text('OK'),
      ),
    ],
  );
}

/// A group of a vault to pick, as a path.
typedef _GroupChoice = ({String store, KdbxUuid? group, String path});

List<_GroupChoice> _groupsOf(TomSecretsSession session, {String? only}) => [
  for (final vault in session.vaults)
    if (only == null || vault.store == only) ...[
      (store: vault.store, group: null, path: vault.store),
      // Never a place to move or import into: the product's own groups.
      for (final (group, path) in _walk(
        vault.file.body.rootGroup,
        const [],
        product: false,
      ))
        if (vault.file.recycleBin?.uuid != group.uuid)
          (
            store: vault.store,
            group: group.uuid,
            path: [vault.store, ...path].join(' / '),
          ),
    ],
];

/// The groups below [group] with their paths, unless [overlays] without the
/// overlay groups and unless [product] without the product's own groups.
Iterable<(KdbxGroup, List<String>)> _walk(
  KdbxGroup group,
  List<String> path, {
  required bool product,
  bool overlays = false,
}) sync* {
  for (final child in group.groups) {
    final name = child.name.get() ?? '';
    if (!overlays && tomSecretsIsOverlayGroup(name)) continue;
    final here = [...path, name];
    if (!product && tomSecretsIsProductPath(here)) continue;
    yield (child, here);
    yield* _walk(child, here, product: product, overlays: overlays);
  }
}

/// What a group named [name] is, when it is an overlay group.
String tomSecretsOverlayGroupNotice(String name) =>
    '$name is an overlay group: its entries are edited in an entry\'s '
    'overlay editor, and the tree hides it.';

/// Tells the user that the group [name] just created or renamed is an
/// overlay group, with a way to show the overlay groups.
void _tellIfOverlay(BuildContext context, String name) {
  if (!tomSecretsIsOverlayGroup(name) || !context.mounted) return;
  final session = context.read<TomSecretsSession>();
  tomShowNotice(
    ScaffoldMessenger.maybeOf(context),
    kind: 'vault-change',
    key: const Key('tsm-overlay-group-notice'),
    message: tomSecretsOverlayGroupNotice(name),
    action: session.showOverlayGroups
        ? null
        : SnackBarAction(
            key: const Key('tsm-overlay-group-show'),
            label: 'Show overlay groups',
            onPressed: () => session.showOverlayGroups = true,
          ),
  );
}

Future<_GroupChoice?> _pickGroup(
  BuildContext context,
  String title, {
  String? only,
}) {
  final choices = _groupsOf(context.read<TomSecretsSession>(), only: only);
  return showDialog<_GroupChoice>(
    context: context,
    builder: (dialog) => SimpleDialog(
      title: Text(title),
      children: [
        for (final c in choices)
          SimpleDialogOption(
            onPressed: () => Navigator.of(dialog).pop(c),
            child: Text(c.path),
          ),
      ],
    ),
  );
}

/// **[C]** Lets the user pick a group of a vault that can be written now
/// (a share imported into it, part-sharing): its store, the group (null:
/// the vault's root) and its path; null when cancelled.
Future<({String store, KdbxUuid? group, String path})?> tomSecretsPickGroup(
  BuildContext context,
  String title,
) {
  final session = context.read<TomSecretsSession>();
  final choices = [
    for (final c in _groupsOf(session))
      if (session.readOnlyReason(c.store) == null) c,
  ];
  return showDialog<_GroupChoice>(
    context: context,
    builder: (dialog) => SimpleDialog(
      key: const Key('tsm-pick-group'),
      title: Text(title),
      children: [
        for (final c in choices)
          SimpleDialogOption(
            key: Key('tsm-pick-group-${c.path}'),
            onPressed: () => Navigator.of(dialog).pop(c),
            child: Text(c.path),
          ),
      ],
    ),
  );
}

/// Runs [f], showing a refused change (an admin error) as a notice.
Future<void> tomSecretsGuarded(
  BuildContext context,
  Future<void> Function() f,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await f();
  } on TomSecretsAdminException catch (e) {
    tomShowNotice(
      messenger,
      kind: 'vault-change',
      message: tomSecretsDescribeAdminError(e),
      // An error can be copied (tsm_ux15).
      action: tomSecretsCopyAction(tomSecretsDescribeAdminError(e)),
    );
  }
}

class _GroupTree extends StatelessWidget {
  const _GroupTree();

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final connection = context.watch<TomSecretsServiceConnection>();
    final host = context.read<TomSecretsHost>();
    final waiting = connection.stores.values
        // A store whose key changed on another device is served read-only
        // from its old copy (its header says so), not waiting for a password.
        .where((s) => s.state == 'needs_unlock' && !s.keyChanged)
        .toList();
    return ListView(
      key: const Key('tsm-group-tree'),
      children: [
        for (final failure in session.failures)
          ListTile(
            dense: true,
            leading: const Icon(Icons.error_outline),
            title: Text(failure.store),
            subtitle: Text(failure.message),
          ),
        for (final store in waiting)
          ListTile(
            key: Key('tsm-needs-unlock-${store.name}'),
            dense: true,
            leading: const Icon(Icons.lock),
            title: Text(store.name),
            subtitle: const Text('has a password of its own'),
            trailing: TextButton(
              onPressed: () => unawaited(
                tomSecretsUnlockStoreDialog(
                  context,
                  store.name,
                  keyFiles: host.keyFiles,
                ),
              ),
              child: const Text('Open…'),
            ),
          ),
        for (final vault in session.vaults) ...[
          _VaultHeader(vault: vault, state: connection.stores[vault.store]),
          for (final (group, path) in _walk(
            vault.file.body.rootGroup,
            const [],
            product: session.showProductGroups,
            overlays: session.showOverlayGroups,
          ))
            _GroupRow(
              store: vault.store,
              group: group,
              depth: path.length,
              isRecycleBin: vault.file.recycleBin?.uuid == group.uuid,
              isProduct: tomSecretsIsProductPath(path),
              isOverlay: path.any(tomSecretsIsOverlayGroup),
            ),
        ],
        if (session.vaults.isNotEmpty)
          ListTile(
            key: const Key('tsm-new-vault'),
            dense: true,
            leading: const Icon(Icons.add_box_outlined),
            title: const Text('New vault…'),
            onTap: () => unawaited(tomSecretsShowNewVaultDialog(context)),
          ),
      ],
    );
  }
}

class _VaultHeader extends StatelessWidget {
  const _VaultHeader({required this.vault, required this.state});

  final TomSecretsOpenVault vault;
  final TomSecretsStoreState? state;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final selected =
        session.selectedStore == vault.store && session.selectedGroup == null;
    final offline = (state?.isOffline ?? false) || (state?.keyChanged ?? false);
    final rewritten = state?.rewrittenHead != null;
    final rolledBack = state?.rolledBack ?? false;
    return ListTile(
      key: Key('tsm-vault-${vault.store}'),
      selected: selected,
      leading: TomSecretsAvatar(
        icon: offline ? Icons.cloud_off_rounded : Icons.inventory_2_rounded,
        colour: offline
            ? Theme.of(context).colorScheme.error
            : tomSecretsVaultColour(vault.store),
        size: 26,
      ),
      title: Text(
        vault.store,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: rolledBack
          ? Text(
              'an older file was put back: choose how to go on',
              key: Key('tsm-rolled-back-${vault.store}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          : rewritten
          ? Text(
              'the branch on GitHub was rewritten: choose how to go on',
              key: Key('tsm-rewritten-${vault.store}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          : offline
          ? Text(
              '${context.read<TomSecretsServiceConnection>().keepsUnwritten && !state!.keyChanged ? 'offline, changes wait in memory' : 'offline copy'}: ${state!.offlineReason}'
              '${state!.fetchedAt == null ? '' : ', from ${tomSecretsAge(state!.fetchedAt!)}'}'
              '${state!.isStaleAt(DateTime.now()) ? ' — it may be out of date' : ''}',
              key: Key('tsm-offline-${vault.store}'),
              style: state!.isStaleAt(DateTime.now())
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null,
            )
          : null,
      onTap: () => session.selectGroup(vault.store, null),
      trailing: PopupMenuButton<String>(
        onSelected: (v) async {
          if (v == 'rewritten') {
            await tomSecretsShowRewrittenQuestion(context, vault.store);
            return;
          }
          if (v == 'rolled-back') {
            await tomSecretsShowRolledBackQuestion(context, vault.store);
            return;
          }
          if (v == 'export') {
            await tomSecretsShowExportDialog(context, store: vault.store);
            return;
          }
          if (v == 'remove') {
            await tomSecretsRemoveVaultDialog(context, vault);
            return;
          }
          if (v == 'product') {
            session.showProductGroups = !session.showProductGroups;
            return;
          }
          if (v == 'overlays') {
            session.showOverlayGroups = !session.showOverlayGroups;
            return;
          }
          if (v == 'development') {
            final chosen = await tomSecretsShowDevelopmentChecksDialog(
              context,
              store: vault.store,
              initial: session.relaxationsOf(vault.store),
            );
            if (chosen == null || !context.mounted) return;
            await tomSecretsGuarded(
              context,
              () => session.setDevelopmentRelaxations(vault.store, chosen),
            );
            return;
          }
          if (v == 'max-age') {
            final current = session.maxAgeDaysOf(vault.store);
            final text = await _ask(
              context,
              title: 'Maximum age of its secrets',
              label: 'Days (empty: 365)',
              initial: current == null ? '' : '$current',
            );
            if (text == null || !context.mounted) return;
            await tomSecretsGuarded(
              context,
              () => session.setVaultMaxAgeDays(
                vault.store,
                tomSecretsMaxAgeDaysOf(text),
              ),
            );
            return;
          }
          if (v == 'ssh-confirm') {
            await tomSecretsGuarded(
              context,
              () => session.setVaultSshConfirm(
                vault.store,
                !session.sshConfirmOf(vault.store),
              ),
            );
            return;
          }
          if (v != 'group') return;
          final name = await _ask(context, title: 'New group', label: 'Name');
          if (name == null || name.isEmpty || !context.mounted) return;
          await tomSecretsGuarded(
            context,
            () => session.createGroup(vault.store, null, name),
          );
          if (context.mounted) _tellIfOverlay(context, name);
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'group', child: Text('New group')),
          CheckedPopupMenuItem(
            key: Key('tsm-vault-ssh-confirm-${vault.store}'),
            value: 'ssh-confirm',
            checked: session.sshConfirmOf(vault.store),
            enabled: session.readOnlyReason(vault.store) == null,
            child: const Text('Confirm every SSH signature'),
          ),
          if (session.kindOf(vault.store)
              case TomSecretsVaultKind.system ||
                  TomSecretsVaultKind.development)
            PopupMenuItem(
              key: Key('tsm-vault-max-age-${vault.store}'),
              value: 'max-age',
              enabled: session.readOnlyReason(vault.store) == null,
              child: const Text('Maximum age of its secrets…'),
            ),
          if (session.kindOf(vault.store) == TomSecretsVaultKind.development)
            PopupMenuItem(
              key: Key('tsm-vault-development-${vault.store}'),
              value: 'development',
              enabled: session.readOnlyReason(vault.store) == null,
              child: const Text('Development checks…'),
            ),
          if (rewritten)
            const PopupMenuItem(
              value: 'rewritten',
              child: Text('The rewritten branch…'),
            ),
          if (rolledBack)
            const PopupMenuItem(
              value: 'rolled-back',
              child: Text('The older file…'),
            ),
          PopupMenuItem(
            key: Key('tsm-vault-export-${vault.store}'),
            value: 'export',
            child: const Text('Export…'),
          ),
          if (session.vaults.first.store != vault.store)
            PopupMenuItem(
              key: Key('tsm-vault-remove-${vault.store}'),
              value: 'remove',
              child: const Text('Remove the vault…'),
            ),
          const PopupMenuDivider(),
          CheckedPopupMenuItem(
            key: Key('tsm-show-product-${vault.store}'),
            value: 'product',
            checked: session.showProductGroups,
            child: const Text(_showProductLabel),
          ),
          CheckedPopupMenuItem(
            key: Key('tsm-show-overlays-${vault.store}'),
            value: 'overlays',
            checked: session.showOverlayGroups,
            child: const Text(_showOverlaysLabel),
          ),
        ],
      ),
    );
  }
}

/// The switch that shows the product's own groups, in every vault's menu
/// and the list view's filters.
const String _showProductLabel = 'Show the app\'s own groups';

/// The switch for the overlay groups, in the vault menu and the list view's
/// filters.
const String _showOverlaysLabel = 'Show overlay groups';

/// What the mark on an overlay group says.
const String _overlayTooltip =
    'An overlay group: its entries are edited in an entry\'s overlay '
    'editor. Here it can be renamed or deleted.';

/// What the lock on a product group or entry says.
const String _productTooltip =
    'Kept by Tom Secrets Manager itself: read-only here. Change it in '
    'Keys, Clients, Pairing or Sharing.';

class _GroupRow extends StatelessWidget {
  const _GroupRow({
    required this.store,
    required this.group,
    required this.depth,
    required this.isRecycleBin,
    required this.isProduct,
    this.isOverlay = false,
  });

  final String store;
  final KdbxGroup group;
  final int depth;
  final bool isRecycleBin;

  /// One of the product's own groups: shown read-only, without a menu.
  final bool isProduct;

  /// An overlay group or a group in one: shown only while the overlay
  /// groups are, its menu Rename and Delete only.
  final bool isOverlay;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final selected =
        session.selectedStore == store && session.selectedGroup == group.uuid;
    return ListTile(
      key: Key('tsm-group-$store-${group.name.get()}'),
      dense: true,
      selected: selected,
      contentPadding: EdgeInsets.only(
        left: 18.0 + 14 * depth,
        right: TomSecretsSpacing.xs,
      ),
      leading: Icon(
        isRecycleBin
            ? Icons.delete_outline_rounded
            : isProduct
            ? Icons.folder_special_rounded
            : isOverlay
            ? Icons.layers_rounded
            : Icons.folder_rounded,
        size: 18,
        color: isRecycleBin || isProduct || isOverlay
            ? Theme.of(context).colorScheme.outline
            : tomSecretsOnSurface(context, tomSecretsVaultColour(store)),
      ),
      title: isOverlay
          ? Tooltip(
              message: _overlayTooltip,
              child: Text(
                group.name.get() ?? '',
                key: Key('tsm-group-overlay-$store-${group.name.get()}'),
              ),
            )
          : Text(group.name.get() ?? ''),
      onTap: () => session.selectGroup(store, group.uuid),
      trailing: isProduct
          ? Padding(
              padding: EdgeInsets.only(right: TomSecretsSpacing.ml),
              child: Tooltip(
                message: _productTooltip,
                child: Icon(
                  Icons.lock_outline_rounded,
                  key: Key('tsm-group-product-$store-${group.name.get()}'),
                  size: 16,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            )
          : isRecycleBin
          ? PopupMenuButton<String>(
              key: Key('tsm-recycle-bin-menu-$store'),
              onSelected: (v) async {
                if (v != 'empty') return;
                final contents = session.groupContents(store, group.uuid);
                final sure = await _confirm(
                  context,
                  title: 'Empty the recycle bin?',
                  text:
                      'The ${_count(contents.entries, 'entry', 'entries')} '
                      'and ${_count(contents.groups, 'group', 'groups')} in '
                      'the recycle bin of $store are deleted for '
                      'good. They cannot be restored.',
                  action: 'Empty it',
                );
                if (!sure || !context.mounted) return;
                await tomSecretsGuarded(
                  context,
                  () => session.emptyRecycleBin(store),
                );
              },
              itemBuilder: (_) => const [
                PopupMenuItem(
                  key: Key('tsm-recycle-bin-empty'),
                  value: 'empty',
                  child: Text('Empty the recycle bin…'),
                ),
              ],
            )
          : PopupMenuButton<String>(
              onSelected: (v) async {
                switch (v) {
                  case 'new':
                    final name = await _ask(
                      context,
                      title: 'New group',
                      label: 'Name',
                    );
                    if (name == null || name.isEmpty || !context.mounted) {
                      return;
                    }
                    await tomSecretsGuarded(
                      context,
                      () => session.createGroup(store, group.uuid, name),
                    );
                    if (context.mounted) _tellIfOverlay(context, name);
                  case 'rename':
                    final name = await _ask(
                      context,
                      title: 'Rename group',
                      label: 'Name',
                      initial: group.name.get() ?? '',
                    );
                    if (name == null || name.isEmpty || !context.mounted) {
                      return;
                    }
                    await tomSecretsGuarded(
                      context,
                      () => session.renameGroup(store, group.uuid, name),
                    );
                    if (context.mounted) _tellIfOverlay(context, name);
                  case 'move':
                    final target = await _pickGroup(
                      context,
                      'Move the group into',
                      only: store,
                    );
                    if (target == null || !context.mounted) return;
                    await tomSecretsGuarded(
                      context,
                      () => session.moveGroup(store, group.uuid, target.group),
                    );
                  case 'export':
                    await tomSecretsShowExportDialog(
                      context,
                      store: store,
                      group: group.uuid,
                    );
                  case 'delete':
                    final name = group.name.get() ?? '';
                    final contents = session.groupContents(store, group.uuid);
                    final binned = session.inRecycleBin(store, group.uuid);
                    final empty = contents.entries == 0 && contents.groups == 0;
                    final sure = await _confirm(
                      context,
                      title: 'Delete the group $name?',
                      text: empty
                          ? 'The group is empty.'
                          : 'The group is not empty: it holds '
                                '${_count(contents.entries, 'entry', 'entries')}'
                                '${contents.groups == 0 ? '' : ' in it and in ${_count(contents.groups, 'group', 'groups')} below it'}. '
                                '${binned ? 'They are deleted for good with it: they cannot be restored.' : 'They are deleted with it: the entries go to the recycle bin, where they can be restored.'}',
                      action: empty
                          ? 'Delete the group'
                          : 'Delete the group and its '
                                '${_count(contents.entries, 'entry', 'entries')}',
                    );
                    if (!sure || !context.mounted) return;
                    await tomSecretsGuarded(
                      context,
                      () => session.deleteGroup(store, group.uuid),
                    );
                }
              },
              itemBuilder: (_) => isOverlay
                  ? const [
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(
                        key: Key('tsm-group-delete'),
                        value: 'delete',
                        child: Text('Delete…'),
                      ),
                    ]
                  : const [
                      PopupMenuItem(
                        value: 'new',
                        child: Text('New group in it'),
                      ),
                      PopupMenuItem(value: 'rename', child: Text('Rename')),
                      PopupMenuItem(value: 'move', child: Text('Move…')),
                      PopupMenuItem(value: 'export', child: Text('Export…')),
                      PopupMenuItem(
                        key: Key('tsm-group-delete'),
                        value: 'delete',
                        child: Text('Delete…'),
                      ),
                    ],
            ),
    );
  }
}

class _ListFilters extends StatelessWidget {
  const _ListFilters();

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    return ListView(
      key: const Key('tsm-list-filters'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        Text('Vault', style: Theme.of(context).textTheme.titleSmall),
        DropdownButton<String?>(
          key: const Key('tsm-filter-vault'),
          isExpanded: true,
          value: session.filterStore,
          items: [
            const DropdownMenuItem(value: null, child: Text('All vaults')),
            for (final v in session.vaults)
              DropdownMenuItem(value: v.store, child: Text(v.store)),
          ],
          onChanged: (v) => session.filterStore = v,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        Text('Type', style: Theme.of(context).textTheme.titleSmall),
        DropdownButton<TomSecretsEntryType?>(
          key: const Key('tsm-filter-type'),
          isExpanded: true,
          value: session.filterType,
          items: [
            const DropdownMenuItem(value: null, child: Text('All types')),
            for (final t in const [
              TomSecretsEntryType.login,
              TomSecretsEntryType.apiToken,
              TomSecretsEntryType.note,
              TomSecretsEntryType.sshKey,
            ])
              DropdownMenuItem(value: t, child: Text(tomSecretsTypeName(t))),
          ],
          onChanged: (t) => session.filterType = t,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        Text('Tag', style: Theme.of(context).textTheme.titleSmall),
        DropdownButton<String?>(
          key: const Key('tsm-filter-tag'),
          isExpanded: true,
          value: session.filterTag,
          items: [
            const DropdownMenuItem(value: null, child: Text('All tags')),
            for (final t in session.allTags)
              DropdownMenuItem(value: t, child: Text(t)),
          ],
          onChanged: (t) => session.filterTag = t,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        CheckboxListTile(
          key: const Key('tsm-show-product'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(_showProductLabel),
          subtitle: const Text('read-only'),
          value: session.showProductGroups,
          onChanged: (v) => session.showProductGroups = v ?? false,
        ),
        CheckboxListTile(
          key: const Key('tsm-show-overlays'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text(_showOverlaysLabel),
          subtitle: const Text('in the tree, to rename or delete them'),
          value: session.showOverlayGroups,
          onChanged: (v) => session.showOverlayGroups = v ?? false,
        ),
      ],
    );
  }
}

/// The name of an entry type for the user.
String tomSecretsTypeName(TomSecretsEntryType type) => switch (type) {
  TomSecretsEntryType.apiToken => 'API token',
  TomSecretsEntryType.note => 'Secure note',
  TomSecretsEntryType.sshKey => 'SSH key',
  TomSecretsEntryType.certificate => 'Certificate',
  TomSecretsEntryType.pgpKey => 'PGP key',
  TomSecretsEntryType.memberKey => 'Member key',
  TomSecretsEntryType.member => 'Member',
  TomSecretsEntryType.login => 'Login',
};

/// The columns an entry's line shows after its path, by the vault-aware or
/// uniform view (BP-25): in the vault-aware view a system vault's entry shows
/// its key, the dimensions it is bound in and which clients read it and
/// when, a personal or shared vault's entry its login and URL; the uniform
/// view shows every one of them the entry has.
List<String> tomSecretsEntryDetails(
  TomSecretsSession session,
  TomSecretsEntryView view,
) {
  final system = session.kindOf(view.ref.store) == TomSecretsVaultKind.system;
  final login = [
    if (view.userName.isNotEmpty) view.userName,
    if (view.url.isNotEmpty) view.url,
  ];
  if (session.vaultAware && !system) {
    return login.isEmpty && view.key != null ? [view.key!] : login;
  }
  final indexed = session.indexedOf(view.ref);
  final readers = indexed == null
      ? const <TomSecretsGrantUse>[]
      : session.resolution.readersOf(indexed);
  final last = readers.map((r) => r.lastUsed).nonNulls.firstOrNull;
  final machine = [
    if (view.key case final key?) key else if (session.vaultAware) '(no key)',
    if (indexed != null && indexed.bindings.isNotEmpty)
      'bound ${[for (final MapEntry(:key, :value) in indexed.bindings.entries) '$key:$value'].join(',')}',
    if (readers.isNotEmpty)
      '${readers.length} client${readers.length == 1 ? '' : 's'}'
          '${last == null ? ', not used yet' : ', last ${tomSecretsAge(last)}'}',
  ];
  return session.vaultAware ? machine : [...login, ...machine];
}

/// How long ago [time] was, for the user.
String tomSecretsAge(DateTime time, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}

/// Creates an entry where the user is: the tree view's group, else the first
/// vault's root; opens it in the editor.
Future<void> tomSecretsNewEntry(
  BuildContext context, {
  TomSecretsEntryType type = TomSecretsEntryType.login,
}) async {
  final session = context.read<TomSecretsSession>();
  final store = session.selectedStore ?? session.vaults.firstOrNull?.store;
  if (store == null) return;
  if (session.readOnlyReason(store) != null) return;
  final group = session.selectedStore == store ? session.selectedGroup : null;
  if (group != null && session.isOverlayGroup(store, group)) {
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'vault-change',
      message:
          'This is an overlay group: an overlay is made in an entry\'s '
          'overlay editor. Choose another group for the new entry.',
    );
    return;
  }
  if (group != null && session.isProductGroup(store, group)) {
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'vault-change',
      message:
          'This group is the app\'s own and read-only: choose another '
          'group for the new entry.',
    );
    return;
  }
  final title = await _ask(context, title: 'New entry', label: 'Title');
  if (title == null || title.isEmpty || !context.mounted) return;
  await tomSecretsGuarded(
    context,
    () => session.createEntry(store, group: group, title: title, type: type),
  );
}

class _EntryList extends StatelessWidget {
  const _EntryList({required this.entries, required this.showPath});

  final List<TomSecretsEntryView> entries;
  final bool showPath;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final marked = session.marked;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.all(TomSecretsSpacing.s),
          child: marked.isEmpty
              ? Row(
                  children: [
                    Text(_count(entries.length, 'entry', 'entries')),
                    const Spacer(),
                    PopupMenuButton<TomSecretsEntryType>(
                      key: const Key('tsm-new-entry'),
                      tooltip: 'New entry',
                      icon: const Icon(Icons.add),
                      onSelected: (t) =>
                          unawaited(tomSecretsNewEntry(context, type: t)),
                      itemBuilder: (_) => [
                        for (final t in const [
                          TomSecretsEntryType.login,
                          TomSecretsEntryType.apiToken,
                          TomSecretsEntryType.note,
                          TomSecretsEntryType.sshKey,
                        ])
                          PopupMenuItem(
                            value: t,
                            child: Text(tomSecretsTypeName(t)),
                          ),
                      ],
                    ),
                  ],
                )
              : Row(
                  key: const Key('tsm-marked-actions'),
                  children: [
                    Expanded(
                      child: Text(
                        '${marked.length} marked',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      key: const Key('tsm-move-marked'),
                      tooltip: 'Move…',
                      icon: const Icon(Icons.drive_file_move_outline),
                      onPressed: () async {
                        final target = await _pickGroup(context, 'Move into');
                        if (target == null || !context.mounted) return;
                        await tomSecretsGuarded(
                          context,
                          () => session.moveEntries(
                            marked,
                            target.store,
                            target.group,
                          ),
                        );
                      },
                    ),
                    if (context.read<TomSecretsHost>().sendsShares)
                      IconButton(
                        key: const Key('tsm-share-marked'),
                        tooltip: 'Share…',
                        icon: const Icon(Icons.ios_share_rounded),
                        onPressed: () => unawaited(
                          tomSecretsShowShareDialog(context, marked.toList()),
                        ),
                      ),
                    IconButton(
                      key: const Key('tsm-tag-marked'),
                      tooltip: 'Tag…',
                      icon: const Icon(Icons.sell_outlined),
                      onPressed: () async {
                        final tag = await _ask(
                          context,
                          title: 'Add a tag',
                          label: 'Tag',
                        );
                        if (tag == null || tag.isEmpty || !context.mounted) {
                          return;
                        }
                        await tomSecretsGuarded(
                          context,
                          () => session.tagEntries(marked, tag),
                        );
                      },
                    ),
                    IconButton(
                      key: const Key('tsm-delete-marked'),
                      tooltip: 'Move to the recycle bin',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => tomSecretsGuarded(
                        context,
                        () => session.deleteEntries(marked),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Clear the marks',
                      icon: const Icon(Icons.close),
                      onPressed: session.clearMarked,
                    ),
                  ],
                ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            key: const Key('tsm-entry-list'),
            itemCount: entries.length,
            itemBuilder: (context, i) => _EntryRow(
              view: entries[i],
              showPath: showPath,
              selected: session.selectedEntry == entries[i].ref,
              marked: marked.contains(entries[i].ref),
            ),
          ),
        ),
      ],
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({
    required this.view,
    required this.showPath,
    required this.selected,
    required this.marked,
  });

  final TomSecretsEntryView view;
  final bool showPath;
  final bool selected;
  final bool marked;

  @override
  Widget build(BuildContext context) {
    final session = context.read<TomSecretsSession>();
    final expires = view.expires;
    final now = DateTime.now();
    final details = tomSecretsEntryDetails(session, view);
    final hasTotp = TomSecretsTotp.fromEntry(view.entry) != null;
    final showTotp =
        hasTotp &&
        (!session.vaultAware ||
            session.kindOf(view.ref.store) != TomSecretsVaultKind.system);
    return ListTile(
      key: Key('tsm-entry-${view.ref}'),
      dense: true,
      selected: selected,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 24,
            child: Checkbox(
              value: marked,
              visualDensity: VisualDensity.compact,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: view.isProduct
                  ? null
                  : (_) => session.toggleMarked(view.ref),
            ),
          ),
          SizedBox(width: TomSecretsSpacing.s),
          TomSecretsTypeAvatar(view.type),
        ],
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              view.title.isEmpty ? '(untitled)' : view.title,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          for (final tag in view.tags.take(3))
            Padding(
              padding: EdgeInsets.only(left: TomSecretsSpacing.xs),
              child: TomSecretsChip(tag, colour: tomSecretsTagColour(tag)),
            ),
        ],
      ),
      subtitle: Text(
        key: Key('tsm-entry-details-${view.ref}'),
        [
          if (showPath) [view.ref.store, ...view.groups].join(' / '),
          ...details,
        ].join(' · '),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Wrap(
        spacing: TomSecretsSpacing.s,
        children: [
          if (view.isProduct)
            Tooltip(
              message: _productTooltip,
              child: Icon(
                Icons.lock_outline_rounded,
                key: Key('tsm-entry-product-${view.ref}'),
                size: 18,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          if (view.overlays > 0)
            Tooltip(
              message: '${view.overlays} overlays',
              child: Badge.count(
                count: view.overlays,
                backgroundColor: Theme.of(context).colorScheme.tertiary,
                child: Icon(
                  Icons.layers_rounded,
                  size: 18,
                  color: Theme.of(context).colorScheme.tertiary,
                ),
              ),
            ),
          if (showTotp)
            Tooltip(
              message: 'one-time code (TOTP)',
              child: Icon(
                Icons.pin_outlined,
                key: Key('tsm-entry-totp-${view.ref}'),
                size: 18,
              ),
            ),
          if (expires != null)
            Tooltip(
              message: expires.isBefore(now) ? 'expired' : 'expires',
              child: Icon(
                Icons.timer_outlined,
                size: 18,
                color: expires.isBefore(now)
                    ? Theme.of(context).colorScheme.error
                    : null,
              ),
            ),
          if (view.hasConflict)
            Tooltip(
              message: 'conflict',
              child: Icon(
                Icons.warning_amber,
                size: 18,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
        ],
      ),
      onTap: () => session.selectedEntry = view.ref,
    );
  }
}

/// [n] with its noun: "1 entry", "3 entries".
String _count(int n, String one, String many) => '$n ${n == 1 ? one : many}';
