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

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../ports/desktop_ports.dart';
import 'export_dialog.dart';
import '../state/service_connection.dart';
import '../state/overlays.dart' show TomSecretsGrantUse;
import '../widgets/split_pane.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/development_checks.dart';
import '../widgets/style.dart';
import 'entry_editor.dart';
import 'gate_screens.dart';
import 'new_vault_dialog.dart';
import 'move_vault_dialog.dart';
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
class TomSecretsVaultBrowser extends TomStatelessWidget {
  /// The browser; [clipboard] is the protected clipboard.
  TomSecretsVaultBrowser({super.key, required this.clipboard});

  /// The protected clipboard the editor copies through.
  final TomProtectedClipboard clipboard;

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final session = context.watch<TomSecretsSession>();
    if (session.loading && session.vaults.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    final selected = session.selectedEntry;
    final details = selected == null
        ? Center(child: TomText(tomId: 'vaults.details.chooseEntryText'))
        : TomSecretsEntryEditor(
            key: ValueKey(selected),
            ref: selected,
            clipboard: clipboard,
          );
    final results = session.listView
        ? session.listResults
        : session.groupResults;
    return LayoutBuilder(
      builder: scope.wrap2(
        (BuildContext context, BoxConstraints box) =>
            box.maxWidth < tomSecretsVaultsNarrowWidth
            ? _NarrowBrowser(
                key: ValueKey(session.listView),
                results: results,
                details: details,
              )
            : _wide(context, session, results, details),
      ),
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
          child: session.listView ? _ListFilters() : _GroupTree(),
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
class _NarrowBrowser extends TomStatefulWidget {
  _NarrowBrowser({super.key, required this.results, required this.details});

  final List<TomSecretsEntryView> results;
  final Widget details;

  @override
  State<_NarrowBrowser> createState() => _NarrowBrowserState();
}

class _NarrowBrowserState extends TomState<_NarrowBrowser> {
  /// Whether the tree (or the filters) stands in place of the entries.
  bool _side = false;
  (String?, Object?)? _chosen;

  @override
  Widget buildContent(BuildContext context) {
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
          child: TomSegmentedButton<bool>(
            tomId: 'vaults.narrow.sideSelect',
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
                label: TomText(
                  tomId: list
                      ? tomSecretsId('vaults.narrow.filtersOption')
                      : tomSecretsId('vaults.narrow.groupsOption'),
                ),
              ),
              ButtonSegment(
                value: false,
                icon: const Icon(Icons.view_list_outlined),
                label: TomText(tomId: 'vaults.narrow.entriesOption'),
              ),
            ],
            selected: {_side},
            onSelectionChanged: (s) => setState(() => _side = s.single),
          ),
        ),
        Expanded(
          child: _side
              ? (list ? _ListFilters() : _GroupTree())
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

/// Asks with the dialog [dialogId] (its title) and the text [textId];
/// answers whether the button [buttonId] was chosen. [params] fill the
/// title, the text and the button.
Future<bool> _confirm(
  BuildContext context, {
  required String dialogId,
  required String textId,
  required String buttonId,
  Map<String, Object?>? params,
}) async =>
    await TomDialogs.showDialog<bool>(
      context: context,
      builder: (dialog) {
        final actions = TomSecretsActions();
        return TomAlertDialog(
          tomId: dialogId,
          params: params,
          content: SizedBox(
            width: 420,
            child: TomText(tomId: textId, params: params),
          ),
          actions: [
            TomTextButton(
              tomId: 'common.cancelButton',
              onPressed: actions.trigger(
                'common.cancelButton',
                () => Navigator.of(dialog).pop(false),
              ),
            ),
            TomFilledButton(
              tomId: buttonId,
              params: params,
              key: const Key('tsm-confirm'),
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(dialog).colorScheme.error,
                foregroundColor: Theme.of(dialog).colorScheme.onError,
              ),
              onPressed: actions.trigger(
                buttonId,
                () => Navigator.of(dialog).pop(true),
              ),
            ),
          ],
        );
      },
    ) ??
    false;

/// Asks for one line in the dialog [dialogId] with the field [fieldId].
Future<String?> _ask(
  BuildContext context, {
  required String dialogId,
  required String fieldId,
  String initial = '',
}) => TomDialogs.showDialog<String>(
  context: context,
  builder: (_) =>
      _AskDialog(dialogId: dialogId, fieldId: fieldId, initial: initial),
);

/// A dialog asking for one line of text. It owns its controller, so the
/// field keeps it while the dialog animates out.
class _AskDialog extends TomStatefulWidget {
  _AskDialog({
    required this.dialogId,
    required this.fieldId,
    required this.initial,
  });

  final String dialogId;
  final String fieldId;
  final String initial;

  @override
  State<_AskDialog> createState() => _AskDialogState();
}

class _AskDialogState extends TomState<_AskDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TextEditingController _text = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final ok = _actions.trigger(
      'common.okButton',
      () => Navigator.of(context).pop(_text.text.trim()),
    );
    return TomAlertDialog(
      tomId: widget.dialogId,
      content: TomTextField(
        tomId: widget.fieldId,
        key: const Key('tsm-ask'),
        controller: _text,
        autofocus: true,
        onSubmitted: (_) => ok(),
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
          tomId: 'common.okButton',
          key: const Key('tsm-ask-ok'),
          onPressed: ok,
        ),
      ],
    );
  }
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

/// What a group named [name] is, when it is an overlay group: a text
/// reference to render with `tomSecretsText` where it is shown.
TomSecretsTextRef tomSecretsOverlayGroupNotice(String name) => tomSecretsRef(
  'vaults.overlayNotice.overlayGroupMessage',
  params: {'name': name},
);

/// Tells the user that the group [name] just created or renamed is an
/// overlay group, with a way to show the overlay groups.
void _tellIfOverlay(BuildContext context, String name) {
  if (!tomSecretsIsOverlayGroup(name) || !context.mounted) return;
  final session = context.read<TomSecretsSession>();
  final texts = tomSecretsInScopeOf(context, TomTexts.new);
  tomShowNotice(
    ScaffoldMessenger.maybeOf(context),
    kind: 'vault-change',
    key: const Key('tsm-overlay-group-notice'),
    message: tomSecretsText(tomSecretsOverlayGroupNotice(name), texts),
    action: session.showOverlayGroups
        ? null
        : tomSecretsInScopeOf(
            context,
            () => TomSnackBarAction(
              tomId: 'vaults.overlayNotice.showGroupsButton',
              key: const Key('tsm-overlay-group-show'),
              onPressed: TomSecretsActions().trigger(
                'vaults.overlayNotice.showGroupsButton',
                () => session.showOverlayGroups = true,
              ),
            ),
          ),
  );
}

/// Lets the user pick a group in the dialog [dialogId] (its title), of the
/// vault [only] or of every vault.
Future<_GroupChoice?> _pickGroup(
  BuildContext context,
  String dialogId, {
  String? only,
}) {
  final choices = _groupsOf(context.read<TomSecretsSession>(), only: only);
  return TomDialogs.showDialog<_GroupChoice>(
    context: context,
    builder: (dialog) => TomSimpleDialog(
      tomId: dialogId,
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
/// (a share imported into it, part-sharing) in the dialog [tomId] (a
/// `Dialog` element of the caller, its title): its store, the group (null:
/// the vault's root) and its path; null when cancelled.
Future<({String store, KdbxUuid? group, String path})?> tomSecretsPickGroup(
  BuildContext context, {
  required String tomId,
}) {
  final session = context.read<TomSecretsSession>();
  final choices = [
    for (final c in _groupsOf(session))
      if (session.readOnlyReason(c.store) == null) c,
  ];
  return TomDialogs.showDialog<_GroupChoice>(
    context: context,
    builder: (dialog) => TomSimpleDialog(
      tomId: tomId,
      key: const Key('tsm-pick-group'),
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
  // The notice's texts, under the scope of the component that runs [f].
  final texts = tomSecretsInScopeOf(context, TomTexts.new);
  try {
    await f();
  } on TomSecretsAdminException catch (e) {
    final message = tomSecretsText(tomSecretsDescribeAdminError(e), texts);
    tomShowNotice(
      messenger,
      kind: 'vault-change',
      message: message,
      // An error can be copied (tsm_ux15).
      action: tomSecretsCopyAction(message, texts),
    );
  }
}

class _GroupTree extends TomStatelessWidget {
  _GroupTree();

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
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
            subtitle: Text(tomSecretsText(failure.message)),
          ),
        // [D] A change a save could not write: kept, saved again here.
        for (final MapEntry(key: store, value: why) in session.unsaved.entries)
          ListTile(
            key: Key('tsm-unsaved-$store'),
            dense: true,
            leading: const Icon(Icons.save_outlined),
            title: Text(store),
            subtitle: TomText(
              tomId: 'vaults.tree.unsavedText',
              params: {'reason': tomSecretsText(why)},
            ),
            trailing: TomTextButton(
              tomId: 'vaults.tree.saveAgainButton',
              key: Key('tsm-save-again-$store'),
              onPressed: session.saving.contains(store)
                  ? null
                  : actions.trigger(
                      'vaults.tree.saveAgainButton',
                      () =>
                          tomSecretsGuarded(context, () => session.save(store)),
                    ),
            ),
          ),
        for (final store in waiting)
          ListTile(
            key: Key('tsm-needs-unlock-${store.name}'),
            dense: true,
            leading: const Icon(Icons.lock),
            title: Text(store.name),
            subtitle: TomText(tomId: 'vaults.tree.ownPasswordText'),
            trailing: TomTextButton(
              tomId: 'vaults.tree.openStoreButton',
              onPressed: actions.trigger(
                'vaults.tree.openStoreButton',
                () => tomSecretsUnlockStoreDialog(
                  context,
                  store.name,
                  keyFiles: host.keyFiles,
                ),
              ),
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
          TomListTile(
            tomId: 'vaults.tree.newVaultTile',
            key: const Key('tsm-new-vault'),
            dense: true,
            leading: const Icon(Icons.add_box_outlined),
            onTap: actions.trigger(
              'vaults.tree.newVaultTile',
              () => tomSecretsShowNewVaultDialog(context),
            ),
          ),
      ],
    );
  }
}

class _VaultHeader extends TomStatelessWidget {
  _VaultHeader({required this.vault, required this.state});

  final TomSecretsOpenVault vault;
  final TomSecretsStoreState? state;

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final actions = TomSecretsActions();
    final session = context.watch<TomSecretsSession>();
    final selected =
        session.selectedStore == vault.store && session.selectedGroup == null;
    final offline = (state?.isOffline ?? false) || (state?.keyChanged ?? false);
    final rewritten = state?.rewrittenHead != null;
    final rolledBack = state?.rolledBack ?? false;
    final splitView =
        context.watch<TomSecretsServiceConnection>().splitViewOf(vault.store) !=
        null;

    Future<void> newGroup() async {
      final name = await _ask(
        context,
        dialogId: tomSecretsId('vaults.newGroup.groupDialog'),
        fieldId: tomSecretsId('vaults.newGroup.nameField'),
      );
      if (name == null || name.isEmpty || !context.mounted) return;
      await tomSecretsGuarded(
        context,
        () => session.createGroup(vault.store, null, name),
      );
      if (context.mounted) _tellIfOverlay(context, name);
    }

    Future<void> development() async {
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
    }

    Future<void> maxAge() async {
      final current = session.maxAgeDaysOf(vault.store);
      final text = await _ask(
        context,
        dialogId: tomSecretsId('vaults.vaultMenu.maxAgeDialog'),
        fieldId: tomSecretsId('vaults.vaultMenu.daysField'),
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
    }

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
      subtitle: splitView
          ? TomText(
              tomId: 'vaults.tree.splitViewText',
              key: Key('tsm-split-view-${vault.store}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          : rolledBack
          ? TomText(
              tomId: 'vaults.tree.rolledBackText',
              key: Key('tsm-rolled-back-${vault.store}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          : rewritten
          ? TomText(
              tomId: 'vaults.tree.rewrittenText',
              key: Key('tsm-rewritten-${vault.store}'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            )
          : offline
          ? TomText(
              tomId: 'vaults.tree.offlineText',
              key: Key('tsm-offline-${vault.store}'),
              params: {
                'waiting':
                    context
                        .read<TomSecretsServiceConnection>()
                        .keepsUnwritten &&
                    !state!.keyChanged,
                'reason': switch (state!.offlineReason) {
                  final why? => tomSecretsText(why),
                  null => null,
                },
                'age': state!.fetchedAt == null
                    ? null
                    : tomSecretsText(tomSecretsAge(state!.fetchedAt!)),
                'stale': state!.isStaleAt(DateTime.now()),
              },
              style: state!.isStaleAt(DateTime.now())
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null,
            )
          : null,
      onTap: () => session.selectGroup(vault.store, null),
      trailing: PopupMenuButton<String>(
        onSelected: (v) {
          switch (v) {
            case 'rewritten':
              actions.trigger(
                'vaults.vaultMenu.rewrittenMenuItem',
                () => tomSecretsShowRewrittenQuestion(context, vault.store),
              )();
            case 'split-view':
              actions.trigger(
                'vaults.vaultMenu.splitViewMenuItem',
                () => tomSecretsShowSplitViewQuestion(context, vault.store),
              )();
            case 'rolled-back':
              actions.trigger(
                'vaults.vaultMenu.rolledBackMenuItem',
                () => tomSecretsShowRolledBackQuestion(context, vault.store),
              )();
            case 'export':
              actions.trigger(
                'vaults.vaultMenu.exportMenuItem',
                () => tomSecretsShowExportDialog(context, store: vault.store),
              )();
            case 'move':
              actions.trigger(
                'vaults.vaultMenu.moveMenuItem',
                () => tomSecretsShowMoveVaultDialog(context, vault),
              )();
            case 'remove':
              actions.trigger(
                'vaults.vaultMenu.removeMenuItem',
                () => tomSecretsRemoveVaultDialog(context, vault),
              )();
            case 'product':
              actions.trigger(
                'vaults.vaultMenu.showProductMenuItem',
                () => session.showProductGroups = !session.showProductGroups,
              )();
            case 'overlays':
              actions.trigger(
                'vaults.vaultMenu.showOverlaysMenuItem',
                () => session.showOverlayGroups = !session.showOverlayGroups,
              )();
            case 'development':
              actions.trigger(
                'vaults.vaultMenu.developmentMenuItem',
                development,
              )();
            case 'max-age':
              actions.trigger('vaults.vaultMenu.maxAgeMenuItem', maxAge)();
            case 'ssh-confirm':
              actions.trigger(
                'vaults.vaultMenu.sshConfirmMenuItem',
                () => tomSecretsGuarded(
                  context,
                  () => session.setVaultSshConfirm(
                    vault.store,
                    !session.sshConfirmOf(vault.store),
                  ),
                ),
              )();
            case 'group':
              actions.trigger('vaults.vaultMenu.newGroupMenuItem', newGroup)();
          }
        },
        itemBuilder: scope.wrap1(
          (BuildContext _) => <PopupMenuEntry<String>>[
            TomPopupMenuItem(
              tomId: 'vaults.vaultMenu.newGroupMenuItem',
              value: 'group',
              child: TomText(tomId: 'vaults.vaultMenu.newGroupMenuItem'),
            ),
            TomCheckedPopupMenuItem(
              tomId: 'vaults.vaultMenu.sshConfirmMenuItem',
              key: Key('tsm-vault-ssh-confirm-${vault.store}'),
              value: 'ssh-confirm',
              checked: session.sshConfirmOf(vault.store),
              enabled: session.readOnlyReason(vault.store) == null,
              child: TomText(tomId: 'vaults.vaultMenu.sshConfirmMenuItem'),
            ),
            if (session.kindOf(vault.store)
                case TomSecretsVaultKind.system ||
                    TomSecretsVaultKind.development)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.maxAgeMenuItem',
                key: Key('tsm-vault-max-age-${vault.store}'),
                value: 'max-age',
                enabled: session.readOnlyReason(vault.store) == null,
                child: TomText(tomId: 'vaults.vaultMenu.maxAgeMenuItem'),
              ),
            if (session.kindOf(vault.store) == TomSecretsVaultKind.development)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.developmentMenuItem',
                key: Key('tsm-vault-development-${vault.store}'),
                value: 'development',
                enabled: session.readOnlyReason(vault.store) == null,
                child: TomText(tomId: 'vaults.vaultMenu.developmentMenuItem'),
              ),
            if (rewritten)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.rewrittenMenuItem',
                value: 'rewritten',
                child: TomText(tomId: 'vaults.vaultMenu.rewrittenMenuItem'),
              ),
            if (splitView)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.splitViewMenuItem',
                value: 'split-view',
                child: TomText(tomId: 'vaults.vaultMenu.splitViewMenuItem'),
              ),
            if (rolledBack)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.rolledBackMenuItem',
                value: 'rolled-back',
                child: TomText(tomId: 'vaults.vaultMenu.rolledBackMenuItem'),
              ),
            TomPopupMenuItem(
              tomId: 'vaults.vaultMenu.exportMenuItem',
              key: Key('tsm-vault-export-${vault.store}'),
              value: 'export',
              child: TomText(tomId: 'vaults.vaultMenu.exportMenuItem'),
            ),
            if (session.vaults.first.store != vault.store)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.moveMenuItem',
                key: Key('tsm-vault-move-${vault.store}'),
                value: 'move',
                enabled: session.readOnlyReason(vault.store) == null,
                child: TomText(tomId: 'vaults.vaultMenu.moveMenuItem'),
              ),
            if (session.vaults.first.store != vault.store)
              TomPopupMenuItem(
                tomId: 'vaults.vaultMenu.removeMenuItem',
                key: Key('tsm-vault-remove-${vault.store}'),
                value: 'remove',
                child: TomText(tomId: 'vaults.vaultMenu.removeMenuItem'),
              ),
            const PopupMenuDivider(),
            TomCheckedPopupMenuItem(
              tomId: 'vaults.vaultMenu.showProductMenuItem',
              key: Key('tsm-show-product-${vault.store}'),
              value: 'product',
              checked: session.showProductGroups,
              child: TomText(tomId: 'vaults.vaultMenu.showProductMenuItem'),
            ),
            TomCheckedPopupMenuItem(
              tomId: 'vaults.vaultMenu.showOverlaysMenuItem',
              key: Key('tsm-show-overlays-${vault.store}'),
              value: 'overlays',
              checked: session.showOverlayGroups,
              child: TomText(tomId: 'vaults.vaultMenu.showOverlaysMenuItem'),
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupRow extends TomStatelessWidget {
  _GroupRow({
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
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final actions = TomSecretsActions();
    final session = context.watch<TomSecretsSession>();
    final selected =
        session.selectedStore == store && session.selectedGroup == group.uuid;

    Future<void> emptyRecycleBin() async {
      final contents = session.groupContents(store, group.uuid);
      final sure = await _confirm(
        context,
        dialogId: tomSecretsId('vaults.recycleBin.emptyDialog'),
        textId: tomSecretsId('vaults.recycleBin.emptyText'),
        buttonId: tomSecretsId('vaults.recycleBin.emptyButton'),
        params: {
          'entries': contents.entries,
          'groups': contents.groups,
          'store': store,
        },
      );
      if (!sure || !context.mounted) return;
      await tomSecretsGuarded(context, () => session.emptyRecycleBin(store));
    }

    Future<void> newGroup() async {
      final name = await _ask(
        context,
        dialogId: tomSecretsId('vaults.newGroup.groupDialog'),
        fieldId: tomSecretsId('vaults.newGroup.nameField'),
      );
      if (name == null || name.isEmpty || !context.mounted) return;
      await tomSecretsGuarded(
        context,
        () => session.createGroup(store, group.uuid, name),
      );
      if (context.mounted) _tellIfOverlay(context, name);
    }

    Future<void> rename() async {
      final name = await _ask(
        context,
        dialogId: tomSecretsId('vaults.groupMenu.renameDialog'),
        fieldId: tomSecretsId('vaults.groupMenu.nameField'),
        initial: group.name.get() ?? '',
      );
      if (name == null || name.isEmpty || !context.mounted) return;
      await tomSecretsGuarded(
        context,
        () => session.renameGroup(store, group.uuid, name),
      );
      if (context.mounted) _tellIfOverlay(context, name);
    }

    Future<void> move() async {
      final target = await _pickGroup(
        context,
        tomSecretsId('vaults.groupMenu.moveDialog'),
        only: store,
      );
      if (target == null || !context.mounted) return;
      await tomSecretsGuarded(
        context,
        () => session.moveGroup(store, group.uuid, target.group),
      );
    }

    Future<void> delete() async {
      final contents = session.groupContents(store, group.uuid);
      final empty = contents.entries == 0 && contents.groups == 0;
      final sure = await _confirm(
        context,
        dialogId: tomSecretsId('vaults.groupMenu.deleteDialog'),
        textId: empty
            ? tomSecretsId('vaults.groupMenu.deleteEmptyText')
            : tomSecretsId('vaults.groupMenu.deleteNotEmptyText'),
        buttonId: empty
            ? tomSecretsId('vaults.groupMenu.deleteButton')
            : tomSecretsId('vaults.groupMenu.deleteAllButton'),
        params: {
          'name': group.name.get() ?? '',
          'entries': contents.entries,
          'groups': contents.groups,
          'hasGroups': contents.groups != 0,
          'binned': session.inRecycleBin(store, group.uuid),
        },
      );
      if (!sure || !context.mounted) return;
      await tomSecretsGuarded(
        context,
        () => session.deleteGroup(store, group.uuid),
      );
    }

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
          ? TomTooltip(
              tomId: 'vaults.tree.overlayTooltip',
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
              child: TomTooltip(
                tomId: 'vaults.productTooltip',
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
              onSelected: (v) {
                if (v != 'empty') return;
                actions.trigger(
                  'vaults.recycleBin.emptyMenuItem',
                  emptyRecycleBin,
                )();
              },
              itemBuilder: scope.wrap1(
                (BuildContext _) => <PopupMenuEntry<String>>[
                  TomPopupMenuItem(
                    tomId: 'vaults.recycleBin.emptyMenuItem',
                    key: const Key('tsm-recycle-bin-empty'),
                    value: 'empty',
                    child: TomText(tomId: 'vaults.recycleBin.emptyMenuItem'),
                  ),
                ],
              ),
            )
          : PopupMenuButton<String>(
              onSelected: (v) {
                switch (v) {
                  case 'new':
                    actions.trigger(
                      'vaults.groupMenu.newGroupMenuItem',
                      newGroup,
                    )();
                  case 'rename':
                    actions.trigger(
                      'vaults.groupMenu.renameMenuItem',
                      rename,
                    )();
                  case 'move':
                    actions.trigger('vaults.groupMenu.moveMenuItem', move)();
                  case 'export':
                    actions.trigger(
                      'vaults.groupMenu.exportMenuItem',
                      () => tomSecretsShowExportDialog(
                        context,
                        store: store,
                        group: group.uuid,
                      ),
                    )();
                  case 'delete':
                    actions.trigger(
                      'vaults.groupMenu.deleteMenuItem',
                      delete,
                    )();
                }
              },
              itemBuilder: scope.wrap1(
                (BuildContext _) => isOverlay
                    ? <PopupMenuEntry<String>>[
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.renameMenuItem',
                          value: 'rename',
                          child: TomText(
                            tomId: 'vaults.groupMenu.renameMenuItem',
                          ),
                        ),
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.deleteMenuItem',
                          key: const Key('tsm-group-delete'),
                          value: 'delete',
                          child: TomText(
                            tomId: 'vaults.groupMenu.deleteMenuItem',
                          ),
                        ),
                      ]
                    : <PopupMenuEntry<String>>[
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.newGroupMenuItem',
                          value: 'new',
                          child: TomText(
                            tomId: 'vaults.groupMenu.newGroupMenuItem',
                          ),
                        ),
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.renameMenuItem',
                          value: 'rename',
                          child: TomText(
                            tomId: 'vaults.groupMenu.renameMenuItem',
                          ),
                        ),
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.moveMenuItem',
                          value: 'move',
                          child: TomText(
                            tomId: 'vaults.groupMenu.moveMenuItem',
                          ),
                        ),
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.exportMenuItem',
                          value: 'export',
                          child: TomText(
                            tomId: 'vaults.groupMenu.exportMenuItem',
                          ),
                        ),
                        TomPopupMenuItem(
                          tomId: 'vaults.groupMenu.deleteMenuItem',
                          key: const Key('tsm-group-delete'),
                          value: 'delete',
                          child: TomText(
                            tomId: 'vaults.groupMenu.deleteMenuItem',
                          ),
                        ),
                      ],
              ),
            ),
    );
  }
}

/// The `Option` element of an entry type in the list view's type filter.
String _typeOptionId(TomSecretsEntryType type) => switch (type) {
  TomSecretsEntryType.apiToken => tomSecretsId('vaults.filters.apiTokenOption'),
  TomSecretsEntryType.note => tomSecretsId('vaults.filters.noteOption'),
  TomSecretsEntryType.sshKey => tomSecretsId('vaults.filters.sshKeyOption'),
  _ => tomSecretsId('vaults.filters.loginOption'),
};

class _ListFilters extends TomStatelessWidget {
  _ListFilters();

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    return ListView(
      key: const Key('tsm-list-filters'),
      padding: EdgeInsets.all(TomSecretsSpacing.m),
      children: [
        TomText(
          tomId: 'vaults.filters.vaultText',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        TomDropdownButton<String?>(
          tomId: 'vaults.filters.vaultSelect',
          key: const Key('tsm-filter-vault'),
          isExpanded: true,
          value: session.filterStore,
          items: [
            TomDropdownMenuItem(
              tomId: 'vaults.filters.allVaultsOption',
              value: null,
              child: TomText(tomId: 'vaults.filters.allVaultsOption'),
            ),
            for (final v in session.vaults)
              DropdownMenuItem(value: v.store, child: Text(v.store)),
          ],
          onChanged: (v) => session.filterStore = v,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'vaults.filters.typeText',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        TomDropdownButton<TomSecretsEntryType?>(
          tomId: 'vaults.filters.typeSelect',
          key: const Key('tsm-filter-type'),
          isExpanded: true,
          value: session.filterType,
          items: [
            TomDropdownMenuItem(
              tomId: 'vaults.filters.allTypesOption',
              value: null,
              child: TomText(tomId: 'vaults.filters.allTypesOption'),
            ),
            for (final t in const [
              TomSecretsEntryType.login,
              TomSecretsEntryType.apiToken,
              TomSecretsEntryType.note,
              TomSecretsEntryType.sshKey,
            ])
              TomDropdownMenuItem(
                tomId: _typeOptionId(t),
                value: t,
                child: TomText(tomId: _typeOptionId(t)),
              ),
          ],
          onChanged: (t) => session.filterType = t,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomText(
          tomId: 'vaults.filters.tagText',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        TomDropdownButton<String?>(
          tomId: 'vaults.filters.tagSelect',
          key: const Key('tsm-filter-tag'),
          isExpanded: true,
          value: session.filterTag,
          items: [
            TomDropdownMenuItem(
              tomId: 'vaults.filters.allTagsOption',
              value: null,
              child: TomText(tomId: 'vaults.filters.allTagsOption'),
            ),
            for (final t in session.allTags)
              DropdownMenuItem(value: t, child: Text(t)),
          ],
          onChanged: (t) => session.filterTag = t,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomCheckboxListTile(
          tomId: 'vaults.filters.showProductCheckbox',
          key: const Key('tsm-show-product'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: session.showProductGroups,
          onChanged: (v) => session.showProductGroups = v ?? false,
        ),
        TomCheckboxListTile(
          tomId: 'vaults.filters.showOverlaysCheckbox',
          key: const Key('tsm-show-overlays'),
          dense: true,
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: session.showOverlayGroups,
          onChanged: (v) => session.showOverlayGroups = v ?? false,
        ),
      ],
    );
  }
}

/// The `Text` element of an entry type's name (`common.entryTypes`).
String tomSecretsTypeNameId(TomSecretsEntryType type) => switch (type) {
  TomSecretsEntryType.apiToken => tomSecretsId(
    'common.entryTypes.apiTokenText',
  ),
  TomSecretsEntryType.note => tomSecretsId('common.entryTypes.noteText'),
  TomSecretsEntryType.sshKey => tomSecretsId('common.entryTypes.sshKeyText'),
  TomSecretsEntryType.certificate => tomSecretsId(
    'common.entryTypes.certificateText',
  ),
  TomSecretsEntryType.pgpKey => tomSecretsId('common.entryTypes.pgpKeyText'),
  TomSecretsEntryType.memberKey => tomSecretsId(
    'common.entryTypes.memberKeyText',
  ),
  TomSecretsEntryType.member => tomSecretsId('common.entryTypes.memberText'),
  TomSecretsEntryType.envProfile => tomSecretsId(
    'common.entryTypes.envProfileText',
  ),
  TomSecretsEntryType.config => tomSecretsId('common.entryTypes.configText'),
  TomSecretsEntryType.login => tomSecretsId('common.entryTypes.loginText'),
};

/// The name of an entry type for the user, read under the current scope
/// (a widget's `buildContent`).
String tomSecretsTypeName(TomSecretsEntryType type) {
  final label = '${tomSecretsTypeNameId(type)}.label';
  return TomTexts().text(label);
}

/// The columns an entry's line shows after its path, by the vault-aware or
/// uniform view (BP-25): in the vault-aware view a system vault's entry shows
/// its key, the dimensions it is bound in and which clients read it and
/// when, a personal or shared vault's entry its login and URL; the uniform
/// view shows every one of them the entry has. Text references: render each
/// with [tomSecretsText] where it is shown (a key or a login is a
/// literal, `tomSecretsLiteral`).
List<TomSecretsTextRef> tomSecretsEntryDetails(
  TomSecretsSession session,
  TomSecretsEntryView view,
) {
  final system = session.kindOf(view.ref.store) == TomSecretsVaultKind.system;
  final login = [
    if (view.userName.isNotEmpty) tomSecretsLiteral(view.userName),
    if (view.url.isNotEmpty) tomSecretsLiteral(view.url),
  ];
  if (session.vaultAware && !system) {
    return login.isEmpty && view.key != null
        ? [tomSecretsLiteral(view.key!)]
        : login;
  }
  final indexed = session.indexedOf(view.ref);
  final readers = indexed == null
      ? const <TomSecretsGrantUse>[]
      : session.resolution.readersOf(indexed);
  final last = readers.map((r) => r.lastUsed).nonNulls.firstOrNull;
  final machine = <TomSecretsTextRef>[
    if (view.key case final key?)
      tomSecretsLiteral(key)
    else if (session.vaultAware)
      tomSecretsRef('vaults.details.noKeyMessage'),
    if (indexed != null && indexed.bindings.isNotEmpty)
      tomSecretsRef(
        'vaults.details.boundMessage',
        params: {
          'bindings': [
            for (final MapEntry(:key, :value) in indexed.bindings.entries)
              '$key:$value',
          ].join(','),
        },
      ),
    if (readers.isNotEmpty)
      tomSecretsRef(
        'vaults.details.readersMessage',
        params: {
          'count': readers.length,
          'lastUsed': last == null ? null : tomSecretsAge(last),
        },
      ),
  ];
  return session.vaultAware ? machine : [...login, ...machine];
}

/// How long ago [time] was, for the user ("5 min ago"), as a text
/// reference to render with `tomSecretsText` where it is shown; [now] is
/// the clock (tests).
TomSecretsTextRef tomSecretsAge(DateTime time, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inMinutes < 1) {
    return tomSecretsRef('status.age.justNowMessage');
  }
  if (d.inHours < 1) {
    return tomSecretsRef(
      'status.age.minutesMessage',
      params: {'count': d.inMinutes},
    );
  }
  if (d.inDays < 1) {
    return tomSecretsRef(
      'status.age.hoursMessage',
      params: {'count': d.inHours},
    );
  }
  return tomSecretsRef('status.age.daysMessage', params: {'count': d.inDays});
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
      message: tomSecretsInScopeOf(
        context,
        () => TomTexts().text('vaults.newEntry.overlayGroupMessage.text'),
      ),
    );
    return;
  }
  if (group != null && session.isProductGroup(store, group)) {
    tomShowNotice(
      ScaffoldMessenger.maybeOf(context),
      kind: 'vault-change',
      message: tomSecretsInScopeOf(
        context,
        () => TomTexts().text('vaults.newEntry.productGroupMessage.text'),
      ),
    );
    return;
  }
  final title = await _ask(
    context,
    dialogId: tomSecretsId('vaults.newEntry.entryDialog'),
    fieldId: tomSecretsId('vaults.newEntry.titleField'),
  );
  if (title == null || title.isEmpty || !context.mounted) return;
  await tomSecretsGuarded(
    context,
    () => session.createEntry(store, group: group, title: title, type: type),
  );
}

/// The `MenuItem` element of an entry type in the list's "New entry" menu.
String _newEntryMenuItemId(TomSecretsEntryType type) => switch (type) {
  TomSecretsEntryType.apiToken => tomSecretsId(
    'vaults.list.newApiTokenMenuItem',
  ),
  TomSecretsEntryType.note => tomSecretsId('vaults.list.newNoteMenuItem'),
  TomSecretsEntryType.sshKey => tomSecretsId('vaults.list.newSshKeyMenuItem'),
  TomSecretsEntryType.envProfile => tomSecretsId(
    'vaults.list.newEnvProfileMenuItem',
  ),
  TomSecretsEntryType.config => tomSecretsId('vaults.list.newConfigMenuItem'),
  _ => tomSecretsId('vaults.list.newLoginMenuItem'),
};

class _EntryList extends TomStatelessWidget {
  _EntryList({required this.entries, required this.showPath});

  final List<TomSecretsEntryView> entries;
  final bool showPath;

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final actions = TomSecretsActions();
    final texts = TomTexts();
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
                    TomText(
                      tomId: 'vaults.list.entriesText',
                      params: {'entries': entries.length},
                    ),
                    const Spacer(),
                    TomPopupMenuButton<TomSecretsEntryType>(
                      tomId: 'vaults.list.newEntrySelect',
                      key: const Key('tsm-new-entry'),
                      icon: const Icon(Icons.add),
                      onSelected: (t) => actions.trigger(
                        _newEntryMenuItemId(t),
                        () => tomSecretsNewEntry(context, type: t),
                      )(),
                      itemBuilder: (_) => [
                        for (final t in const [
                          TomSecretsEntryType.login,
                          TomSecretsEntryType.apiToken,
                          TomSecretsEntryType.note,
                          TomSecretsEntryType.sshKey,
                          TomSecretsEntryType.envProfile,
                          TomSecretsEntryType.config,
                        ])
                          TomPopupMenuItem(
                            tomId: _newEntryMenuItemId(t),
                            value: t,
                            child: TomText(tomId: _newEntryMenuItemId(t)),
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
                        texts.count(
                          'vaults.marked.markedMessage',
                          marked.length,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    TomIconButton(
                      tomId: 'vaults.marked.moveIconButton',
                      key: const Key('tsm-move-marked'),
                      icon: const Icon(Icons.drive_file_move_outline),
                      onPressed: actions.trigger(
                        'vaults.marked.moveIconButton',
                        () async {
                          final target = await _pickGroup(
                            context,
                            tomSecretsId('vaults.marked.moveDialog'),
                          );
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
                    ),
                    if (context.read<TomSecretsHost>().sendsShares)
                      TomIconButton(
                        tomId: 'vaults.marked.shareIconButton',
                        key: const Key('tsm-share-marked'),
                        icon: const Icon(Icons.ios_share_rounded),
                        onPressed: actions.trigger(
                          'vaults.marked.shareIconButton',
                          () => tomSecretsShowShareDialog(
                            context,
                            marked.toList(),
                          ),
                        ),
                      ),
                    TomIconButton(
                      tomId: 'vaults.marked.tagIconButton',
                      key: const Key('tsm-tag-marked'),
                      icon: const Icon(Icons.sell_outlined),
                      onPressed: actions.trigger(
                        'vaults.marked.tagIconButton',
                        () async {
                          final tag = await _ask(
                            context,
                            dialogId: tomSecretsId('vaults.marked.tagDialog'),
                            fieldId: tomSecretsId('vaults.marked.tagField'),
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
                    ),
                    TomIconButton(
                      tomId: 'vaults.marked.deleteIconButton',
                      key: const Key('tsm-delete-marked'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: actions.trigger(
                        'vaults.marked.deleteIconButton',
                        () => tomSecretsGuarded(
                          context,
                          () => session.deleteEntries(marked),
                        ),
                      ),
                    ),
                    TomIconButton(
                      tomId: 'vaults.marked.clearIconButton',
                      icon: const Icon(Icons.close),
                      onPressed: actions.trigger(
                        'vaults.marked.clearIconButton',
                        session.clearMarked,
                      ),
                    ),
                  ],
                ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            key: const Key('tsm-entry-list'),
            itemCount: entries.length,
            itemBuilder: scope.wrap2(
              (BuildContext context, int i) => _EntryRow(
                view: entries[i],
                showPath: showPath,
                selected: session.selectedEntry == entries[i].ref,
                marked: marked.contains(entries[i].ref),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _EntryRow extends TomStatelessWidget {
  _EntryRow({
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
  Widget buildContent(BuildContext context) {
    final session = context.read<TomSecretsSession>();
    final expires = view.expires;
    final now = DateTime.now();
    final details = [
      for (final d in tomSecretsEntryDetails(session, view)) tomSecretsText(d),
    ];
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
            child: TomCheckbox(
              tomId: 'vaults.list.markCheckbox',
              value: marked,
              visualDensity: VisualDensity.compact,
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
            child: view.title.isEmpty
                ? TomText(
                    tomId: 'vaults.list.untitledText',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  )
                : Text(
                    view.title,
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
            TomTooltip(
              tomId: 'vaults.productTooltip',
              child: Icon(
                Icons.lock_outline_rounded,
                key: Key('tsm-entry-product-${view.ref}'),
                size: 18,
                color: Theme.of(context).colorScheme.outline,
              ),
            ),
          if (view.overlays > 0)
            Tooltip(
              message: TomTexts().count(
                'vaults.list.overlaysMessage',
                view.overlays,
              ),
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
            TomTooltip(
              tomId: 'vaults.list.totpTooltip',
              child: Icon(
                Icons.pin_outlined,
                key: Key('tsm-entry-totp-${view.ref}'),
                size: 18,
              ),
            ),
          if (expires != null)
            TomTooltip(
              tomId: expires.isBefore(now)
                  ? tomSecretsId('vaults.list.expiredTooltip')
                  : tomSecretsId('vaults.list.expiresTooltip'),
              child: Icon(
                Icons.timer_outlined,
                size: 18,
                color: expires.isBefore(now)
                    ? Theme.of(context).colorScheme.error
                    : null,
              ),
            ),
          if (view.hasConflict)
            TomTooltip(
              tomId: 'vaults.list.conflictTooltip',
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
