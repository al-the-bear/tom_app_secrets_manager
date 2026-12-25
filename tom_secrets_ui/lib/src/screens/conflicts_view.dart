// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Conflicts screen (part-app, Screens › Conflicts): the entries with an
/// unsettled conflict (`tsm.conflict`), and per entry the attributes both
/// sides changed, side by side with masked values (`TomMergeView`). The user
/// keeps one side or edits; confirming writes the value, takes the attribute
/// off the record (the last one clears it) and saves.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_sync_ui/tom_sync_ui.dart'
    show
        TomMergeBodyRequest,
        TomMergeFieldTable,
        TomMergeRendererRegistry,
        TomMergeView;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import '../state/conflicts.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/protected_field.dart'
    show TomSecretsMaskGuard, tomSecretsMaskedContextMenu;
import '../widgets/style.dart';
import 'gate_screens.dart' show tomSecretsDescribeAdminError;
import '../widgets/selectable.dart' show TomSecretsNoSelect;
import '../package_scope.dart';

/// The Conflicts screen: one line per conflicted entry, and the merge view.
class TomSecretsConflictsView extends TomStatelessWidget {
  /// The screen.
  TomSecretsConflictsView({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final actions = TomSecretsActions();
    final session = context.watch<TomSecretsSession>();
    final rows = session.conflictRows;
    final theme = Theme.of(context);
    final byEntry = <TomSecretsEntryRef, List<TomSecretsConflictRow>>{};
    for (final r in rows) {
      byEntry.putIfAbsent(r.ref, () => []).add(r);
    }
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
              Icon(Icons.call_split_rounded, color: theme.colorScheme.error),
              SizedBox(width: TomSecretsSpacing.s),
              TomText(
                tomId: 'conflicts.header.titleText',
                style: theme.textTheme.titleMedium,
              ),
              SizedBox(width: TomSecretsSpacing.s),
              Text(
                TomTexts().count(
                  'conflicts.header.countMessage',
                  byEntry.length,
                  params: {'fields': rows.length},
                ),
                style: theme.textTheme.bodySmall,
              ),
              const Spacer(),
              TomFilledButton(
                tomId: 'conflicts.header.resolveButton',
                key: const Key('tsm-resolve-conflicts'),
                icon: const Icon(Icons.merge_type_rounded),
                onPressed: rows.isEmpty
                    ? null
                    : actions.trigger(
                        'conflicts.header.resolveButton',
                        () => tomSecretsShowConflicts(context),
                      ),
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
          child: TomText(
            tomId: 'conflicts.header.explanationText',
            style: theme.textTheme.bodySmall,
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: byEntry.isEmpty
              ? Center(child: TomText(tomId: 'conflicts.list.emptyText'))
              : ListView(
                  key: const Key('tsm-conflict-list'),
                  children: [
                    for (final MapEntry(key: ref, value: fields)
                        in byEntry.entries)
                      TomListTile(
                        tomId: 'conflicts.list.entryTile',
                        key: Key('tsm-conflict-$ref'),
                        dense: true,
                        leading: Icon(
                          Icons.warning_amber,
                          color: theme.colorScheme.error,
                        ),
                        title: TomText(
                          tomId: 'conflicts.list.entryTile',
                          params: {'title': fields.first.title},
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        subtitle: Text(fields.first.where),
                        trailing: Wrap(
                          spacing: TomSecretsSpacing.s,
                          children: [
                            for (final f in fields)
                              TomSecretsChip(
                                tomSecretsText(
                                  tomSecretsAttributeLabel(f.attribute),
                                ),
                                colour: theme.colorScheme.error,
                              ),
                            TomSecretsChip(
                              ref.store,
                              colour: tomSecretsVaultColour(ref.store),
                              icon: Icons.inventory_2_outlined,
                            ),
                          ],
                        ),
                        onTap: actions.trigger(
                          'conflicts.list.entryTile',
                          () => tomSecretsShowConflicts(context, entry: ref),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// The renderers of the conflict rows: the attribute's value, masked when
/// protected (revealed on request), edited in place in the result pane.
///
/// The bodies read their texts under the scope this is called in.
TomMergeRendererRegistry tomSecretsConflictRenderers() {
  final scope = ScopeCapture();
  return TomMergeRendererRegistry()..register(
    tomSecretsConflictKind,
    scope.wrap2((context, request) => _AttributeBody(request: request)),
  );
}

/// Opens the merge view over the open conflicts (those of [entry] only when
/// given).
Future<void> tomSecretsShowConflicts(
  BuildContext context, {
  TomSecretsEntryRef? entry,
}) {
  final session = context.read<TomSecretsSession>();
  final renderers = tomSecretsInScopeOf(context, tomSecretsConflictRenderers);
  return TomDialogs.showDialog<void>(
    context: context,
    builder: (_) {
      final scope = ScopeCapture();
      return ChangeNotifierProvider.value(
        value: session,
        child: Dialog(
          child: Builder(
            builder: scope.wrap1((context) {
              // The merge view (another package's widget) reads the rows'
              // texts outside any scope: they read them under this one.
              final texts = TomTexts();
              final rows = context
                  .watch<TomSecretsSession>()
                  .conflictRows
                  .where((r) => entry == null || r.ref == entry)
                  .map((r) => r.shownWith(texts))
                  .toList();
              // The title in this package's words; the view itself in
              // tom_sync_ui's scope, where its own words are read.
              final title = TomCtr.text(
                TomCtr.resolvePath(
                  'conflicts.resolve.mergeView',
                  TomScope.current,
                ),
                'title',
              );
              return tomSecretsInPackageScope(
                'tom_sync_ui',
                () => TomMergeView(
                  title: title,
                  rows: rows,
                  renderers: renderers,
                  onConfirm: (row, resolution) async {
                    final messenger = ScaffoldMessenger.maybeOf(context);
                    try {
                      await session.settleConflict(
                        row as TomSecretsConflictRow,
                        resolution.value as TomSecretsConflictValue?,
                      );
                    } on TomSecretsAdminException catch (e) {
                      messenger?.showSnackBar(
                        TomSnackBar(
                          content: Text(
                            tomSecretsText(
                              tomSecretsDescribeAdminError(e),
                              texts,
                            ),
                          ),
                        ),
                      );
                    }
                  },
                ),
              );
            }),
          ),
        ),
      );
    },
  );
}

class _AttributeBody extends TomStatefulWidget {
  _AttributeBody({required this.request});

  final TomMergeBodyRequest request;

  @override
  State<_AttributeBody> createState() => _AttributeBodyState();
}

class _AttributeBodyState extends TomState<_AttributeBody> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TextEditingController _text = TextEditingController(
    text: _value.text,
  );
  bool _revealed = false;

  TomSecretsConflictValue get _value =>
      widget.request.value as TomSecretsConflictValue;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final request = widget.request;
    final value = _value;
    final row = request.row as TomSecretsConflictRow;
    final label = tomSecretsText(tomSecretsAttributeLabel(row.attribute));
    final masked = value.isProtected && !_revealed;
    void toggle() => setState(() => _revealed = !_revealed);
    final reveal = !value.isProtected
        ? null
        : _revealed
        ? TomIconButton(
            tomId: 'conflicts.resolve.hideIconButton',
            key: Key('tsm-conflict-reveal-${request.label}'),
            icon: const Icon(Icons.visibility_off),
            onPressed: _actions.trigger(
              'conflicts.resolve.hideIconButton',
              toggle,
            ),
          )
        : TomIconButton(
            tomId: 'conflicts.resolve.revealIconButton',
            key: Key('tsm-conflict-reveal-${request.label}'),
            icon: const Icon(Icons.visibility),
            onPressed: _actions.trigger(
              'conflicts.resolve.revealIconButton',
              toggle,
            ),
          );
    if (!request.readOnly) {
      return Padding(
        padding: EdgeInsets.all(TomSecretsSpacing.m),
        // A protected value: paste only while masked (tsm_ux14).
        child: TomSecretsMaskGuard(
          masked: masked,
          child: TomTextField(
            tomId: 'conflicts.resolve.valueField',
            key: const Key('tsm-conflict-result'),
            params: {'label': label},
            controller: _text,
            obscureText: masked,
            contextMenuBuilder: tomSecretsMaskedContextMenu(masked: masked),
            autocorrect: false,
            enableSuggestions: false,
            maxLines: masked ? 1 : null,
            decoration: InputDecoration(suffixIcon: reveal),
            onChanged: (t) {
              value.text = t;
              request.onChanged?.call();
            },
          ),
        ),
      );
    }
    return Stack(
      children: [
        // A value never joins a selection (tsm_ux15).
        TomSecretsNoSelect(
          child: TomMergeFieldTable(
            fields: [
              (
                label,
                masked
                    ? '•' * 10
                    : (value.shown().isEmpty
                          ? TomCtr.text(
                              TomCtr.resolvePath(
                                tomSecretsId(
                                  'conflicts.resolve.emptyValueText',
                                ),
                                TomScope.current,
                              ),
                              'label',
                            )
                          : value.shown()),
              ),
            ],
          ),
        ),
        if (reveal != null) Positioned(right: 4, top: 4, child: reveal),
      ],
    );
  }
}
