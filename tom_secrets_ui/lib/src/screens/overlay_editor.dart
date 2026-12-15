// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Overlay editor (part-app, Screens › Overlay editor): one entry and
/// its overlays as a matrix — one row per dimension value, the value that row
/// gets and where it comes from (the shared entry, an overlay, another
/// environment's file). A cell is edited in place; a click on a cell without
/// an overlay of its own creates one (`@host:<value>/…`, copied from the
/// shared entry); an overlay is removed with its menu. "Which value does …
/// get?" resolves a set of qualifiers step by step; ambiguities are red.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show ScopeCapture, TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/overlays.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import '../widgets/protected_field.dart';
import '../widgets/style.dart';
import 'vault_browser.dart' show tomSecretsGuarded;
import '../widgets/selectable.dart' show TomSecretsNoSelect;

/// Opens the overlay editor of [ref] as a dialog.
Future<void> tomSecretsShowOverlayEditor(
  BuildContext context,
  TomSecretsEntryRef ref, {
  required TomProtectedClipboard clipboard,
}) {
  final session = context.read<TomSecretsSession>();
  return TomDialogs.showDialog<void>(
    context: context,
    builder: (_) => ChangeNotifierProvider.value(
      value: session,
      child: Dialog(
        insetPadding: EdgeInsets.all(TomSecretsSpacing.xl),
        child: SizedBox(
          width: 1040,
          height: 720,
          child: TomSecretsOverlayEditor(entry: ref, clipboard: clipboard),
        ),
      ),
    ),
  );
}

/// The overlay editor of [entry].
class TomSecretsOverlayEditor extends TomStatefulWidget {
  /// The editor of [entry]; values are copied through [clipboard].
  TomSecretsOverlayEditor({
    super.key,
    required this.entry,
    required this.clipboard,
  });

  /// The shared entry.
  final TomSecretsEntryRef entry;

  /// The protected clipboard.
  final TomProtectedClipboard clipboard;

  @override
  State<TomSecretsOverlayEditor> createState() => _OverlayEditorState();
}

class _OverlayEditorState extends TomState<TomSecretsOverlayEditor> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final TomSecretsRevealController _reveal = TomSecretsRevealController();
  final TextEditingController _which = TextEditingController();
  String _field = KdbxKeyCommon.PASSWORD.key;
  String? _editing;
  final TextEditingController _edit = TextEditingController();
  TomSecretsResolved? _answer;
  TomSecretsTextRef? _whichError;

  @override
  void dispose() {
    _reveal.dispose();
    _which.dispose();
    _edit.dispose();
    super.dispose();
  }

  void _startEdit(String cell, String text) => setState(() {
    _editing = cell;
    _edit.text = text;
  });

  Future<void> _commit(TomSecretsEntryRef target) async {
    final session = context.read<TomSecretsSession>();
    await tomSecretsGuarded(
      context,
      () => session.setField(target, _field, _edit.text),
    );
    if (mounted) setState(() => _editing = null);
  }

  Future<void> _cellTapped(
    TomSecretsIndexedEntry base,
    TomSecretsMatrixRow row,
    String cell,
  ) async {
    final session = context.read<TomSecretsSession>();
    if (row.ownOverlay case final own?) {
      _startEdit(cell, _text(own.entry));
      return;
    }
    final bound = session.resolution.store(base.store)?.metadata.binding;
    final fileBinding = bound?[row.dimension];
    if (fileBinding != null && fileBinding != row.value) {
      // The file is bound to another value of this dimension: an overlay
      // here would bind it twice. Its value lives in that value's file.
      final winner = row.resolved.winner;
      if (winner == null) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          TomSnackBar(
            tomId: 'overlays.matrix.noFileMessage',
            scope: widget.constructionScope,
            params: {'dimension': row.dimension, 'value': row.value},
          ),
        );
        return;
      }
      _startEdit(cell, _text(winner.entry));
      return;
    }
    TomSecretsEntryRef? created;
    await tomSecretsGuarded(context, () async {
      created = await session.createOverlay(
        widget.entry,
        row.dimension,
        row.value,
      );
    });
    final overlay = created == null ? null : session.entryOf(created!);
    if (overlay != null && mounted) _startEdit(cell, _text(overlay));
  }

  String _text(KdbxEntry entry) =>
      entry.getString(KdbxKey(_field))?.getText() ?? '';

  void _resolveWhich(
    TomSecretsResolutionModel model,
    TomSecretsIndexedEntry b,
  ) {
    try {
      final qualifiers = TomSecretsResolutionModel.parseQualifiers(_which.text);
      setState(() {
        _whichError = null;
        _answer = model.resolve(b, qualifiers);
      });
    } on FormatException catch (e) {
      setState(() {
        _whichError = tomSecretsRefusedText(e);
        _answer = null;
      });
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final session = context.watch<TomSecretsSession>();
    final model = session.resolution;
    final base = model.indexed(widget.entry.store, widget.entry.uuid);
    final theme = Theme.of(context);
    String text(String id, String key) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key);
    if (base == null) {
      return Center(child: TomText(tomId: 'overlays.goneText'));
    }
    final readOnly = session.readOnlyReason(base.store);
    final rows = model.matrix(base);
    final fields = <String>{
      KdbxKeyCommon.PASSWORD.key,
      KdbxKeyCommon.USER_NAME.key,
      KdbxKeyCommon.URL.key,
      KdbxKeyCommon.NOTES.key,
      for (final e in base.entry.stringEntries)
        if (!e.key.key.startsWith('tsm.') && e.key != KdbxKeyCommon.TITLE)
          e.key.key,
    }.toList();
    final dimensionOrder = [for (final d in model.config.dimensions) d.name];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: theme.colorScheme.surfaceContainerLow,
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.l,
            TomSecretsSpacing.xs,
            TomSecretsSpacing.s,
            TomSecretsSpacing.xs,
          ),
          // The title row holds the title and the close button alone, the
          // button in the dialog's corner as in the app's other dialogs: the
          // title takes the row's free width (a Flexible beside a Spacer
          // would get half of it and leave the button mid-row; tsm_ux7).
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(Icons.layers_rounded, size: 20),
                    SizedBox(width: TomSecretsSpacing.s),
                    TomText(
                      tomId: 'overlays.header.titleText',
                      style: theme.textTheme.titleMedium,
                    ),
                    Flexible(
                      child: switch (base.entry.label) {
                        final label? => Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        null => TomText(
                          tomId: 'overlays.header.untitledText',
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      },
                    ),
                    SizedBox(width: TomSecretsSpacing.s),
                    TomSecretsChip(
                      base.store,
                      colour: tomSecretsVaultColour(base.store),
                      icon: Icons.inventory_2_outlined,
                    ),
                  ],
                ),
              ),
              TomIconButton(
                tomId: 'overlays.header.closeIconButton',
                key: const Key('tsm-overlay-close'),
                icon: const Icon(Icons.close),
                onPressed: _actions.trigger(
                  'overlays.header.closeIconButton',
                  () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(
            TomSecretsSpacing.l,
            TomSecretsSpacing.sm,
            TomSecretsSpacing.l,
            TomSecretsSpacing.sm,
          ),
          child: Row(
            children: [
              TomText(
                tomId: 'overlays.reference.namedText',
                style: theme.textTheme.bodySmall,
              ),
              SelectableText(
                model.referenceOf(base),
                key: const Key('tsm-overlay-reference'),
                style: tomSecretsMonospace(fontSize: 12),
              ),
              TomIconButton(
                tomId: 'overlays.reference.copyIconButton',
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.copy),
                onPressed: _actions.trigger(
                  'overlays.reference.copyIconButton',
                  () => Clipboard.setData(
                    ClipboardData(text: model.referenceOf(base)),
                  ),
                ),
              ),
              const Spacer(),
              if (readOnly != null) ...[
                Text(
                  tomSecretsText(readOnly),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                SizedBox(width: TomSecretsSpacing.l),
              ],
              TomText(tomId: 'overlays.reference.fieldText'),
              TomDropdownButton<String>(
                itemHeight: kMinInteractiveDimension,
                tomId: 'overlays.reference.fieldSelect',
                key: const Key('tsm-overlay-field'),
                value: _field,
                isDense: true,
                items: [
                  for (final f in fields)
                    DropdownMenuItem(value: f, child: Text(f)),
                ],
                onChanged: (f) => setState(() {
                  _field = f ?? _field;
                  _editing = null;
                }),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView(
            key: const Key('tsm-overlay-matrix'),
            padding: EdgeInsets.symmetric(
              horizontal: TomSecretsSpacing.m,
              vertical: TomSecretsSpacing.sm,
            ),
            children: [
              _MatrixRowView(
                cell: 'shared',
                label: text(
                  tomSecretsId('overlays.matrix.sharedText'),
                  'label',
                ),
                labelStyle: const TextStyle(fontWeight: FontWeight.w600),
                value: _text(base.entry),
                protected:
                    base.entry.getString(KdbxKey(_field)) is ProtectedValue,
                source: TomSecretsChip(
                  text(tomSecretsId('overlays.source.sharedChip'), 'label'),
                  icon: Icons.inventory_2_outlined,
                ),
                reveal: _reveal,
                clipboard: widget.clipboard,
                editing: _editing == 'shared',
                edit: _edit,
                onTap: readOnly != null
                    ? null
                    : () => _startEdit('shared', _text(base.entry)),
                onCommit: () => _commit(widget.entry),
                onCancel: () => setState(() => _editing = null),
              ),
              for (final dimension in dimensionOrder) ...[
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    TomSecretsSpacing.xs,
                    TomSecretsSpacing.m,
                    TomSecretsSpacing.xs,
                    TomSecretsSpacing.xs,
                  ),
                  child: TomText(
                    tomId: 'overlays.matrix.dimensionText',
                    params: {
                      'dimension': dimension,
                      'priority': dimensionOrder.indexOf(dimension) + 1,
                    },
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
                for (final row in rows.where((r) => r.dimension == dimension))
                  _row(context, model, base, row, readOnly),
              ],
              SizedBox(height: TomSecretsSpacing.m),
              _WhichBox(
                controller: _which,
                error: switch (_whichError) {
                  final e? => tomSecretsText(e),
                  null => null,
                },
                answer: _answer,
                field: _field,
                dimensions: dimensionOrder,
                base: base,
                onResolve: () => _resolveWhich(model, base),
              ),
              if (model.warnings.isNotEmpty)
                Padding(
                  padding: EdgeInsets.only(top: TomSecretsSpacing.s),
                  child: Text(
                    [
                      for (final w in model.warnings) tomSecretsText(w),
                    ].join('\n'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row(
    BuildContext context,
    TomSecretsResolutionModel model,
    TomSecretsIndexedEntry base,
    TomSecretsMatrixRow row,
    TomSecretsTextRef? readOnly,
  ) {
    final session = context.read<TomSecretsSession>();
    // One set of actions per row: an action runs the callback its trigger
    // was last built with.
    final actions = TomSecretsActions(widget.constructionScope);
    final cell = '${row.dimension}:${row.value}';
    final winner = row.resolved.winner;
    final own = row.ownOverlay;
    final shown = own ?? winner;
    final target = own ?? winner;
    final value = shown?.entry.getString(KdbxKey(_field));
    return _MatrixRowView(
      key: Key('tsm-matrix-$cell'),
      cell: cell,
      label: row.value,
      value: value?.getText() ?? '',
      inherited: own == null,
      protected: value is ProtectedValue,
      source: _SourceChip(row.resolved, base),
      reveal: _reveal,
      clipboard: widget.clipboard,
      editing: _editing == cell,
      edit: _edit,
      onTap: readOnly != null ? null : () => _cellTapped(base, row, cell),
      onCommit: target == null
          ? null
          : () => _commit(TomSecretsEntryRef(target.store, target.entry.uuid)),
      onCancel: () => setState(() => _editing = null),
      menu: own == null || readOnly != null
          ? null
          : TomPopupMenuButton<String>(
              tomId: 'overlays.matrix.overlaySelect',
              key: Key('tsm-matrix-menu-$cell'),
              iconSize: 18,
              itemBuilder: (_) => [
                TomPopupMenuItem(
                  tomId: 'overlays.matrix.removeMenuItem',
                  value: 'remove',
                  onTap: actions.trigger(
                    'overlays.matrix.removeMenuItem',
                    () => tomSecretsGuarded(
                      context,
                      () => session.deleteEntries([
                        TomSecretsEntryRef(own.store, own.entry.uuid),
                      ]),
                    ),
                  ),
                  child: TomText(tomId: 'overlays.matrix.removeMenuItem'),
                ),
              ],
            ),
    );
  }
}

/// One line of the matrix: the value name, the value cell and the source.
class _MatrixRowView extends TomStatelessWidget {
  _MatrixRowView({
    super.key,
    required this.cell,
    required this.label,
    required this.value,
    required this.protected,
    required this.source,
    required this.reveal,
    required this.clipboard,
    required this.editing,
    required this.edit,
    required this.onTap,
    required this.onCommit,
    required this.onCancel,
    this.inherited = false,
    this.labelStyle,
    this.menu,
  });

  final String cell;
  final String label;
  final String value;
  final bool protected;
  final bool inherited;
  final Widget source;
  final TomSecretsRevealController reveal;
  final TomProtectedClipboard clipboard;
  final bool editing;
  final TextEditingController edit;
  final VoidCallback? onTap;
  final VoidCallback? onCommit;
  final VoidCallback onCancel;
  final TextStyle? labelStyle;
  final Widget? menu;

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final scope = ScopeCapture();
    final actions = TomSecretsActions();
    String textOf(String id, [Map<String, Object?>? params]) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), 'label', params);
    final Widget valueCell;
    if (editing) {
      valueCell = Row(
        children: [
          Expanded(
            // A protected value: paste only while masked (tsm_ux14).
            child: TomSecretsMaskGuard(
              masked: protected && reveal.revealed != cell,
              child: tomSecretsGraded(
                'overlays.cell.valueField',
                context,
                () => TextField(
                  key: Key('tsm-matrix-edit-$cell'),
                  controller: edit,
                  autofocus: true,
                  obscureText: protected && reveal.revealed != cell,
                  contextMenuBuilder: tomSecretsMaskedContextMenu(
                    masked: protected && reveal.revealed != cell,
                  ),
                  autocorrect: false,
                  enableSuggestions: false,
                  style: tomSecretsMonospace(fontSize: 13),
                  decoration: const InputDecoration(isDense: true),
                  onSubmitted: (_) => switch (onCommit) {
                    final commit? => actions.trigger(
                      'overlays.cell.saveIconButton',
                      commit,
                    )(),
                    null => null,
                  },
                ),
              ),
            ),
          ),
          TomIconButton(
            tomId: 'overlays.cell.saveIconButton',
            key: Key('tsm-matrix-save-$cell'),
            iconSize: 18,
            icon: const Icon(Icons.check),
            onPressed: switch (onCommit) {
              final commit? => actions.trigger(
                'overlays.cell.saveIconButton',
                commit,
              ),
              null => null,
            },
          ),
          TomIconButton(
            tomId: 'overlays.cell.cancelIconButton',
            iconSize: 18,
            icon: const Icon(Icons.close),
            onPressed: actions.trigger(
              'overlays.cell.cancelIconButton',
              onCancel,
            ),
          ),
        ],
      );
    } else {
      valueCell = ListenableBuilder(
        listenable: reveal,
        builder: scope.wrap2((context, _) {
          final shown = !protected || reveal.revealed == cell;
          final text = value.isEmpty
              ? (inherited
                    ? ''
                    : textOf(tomSecretsId('overlays.cell.emptyText')))
              : shown
              ? value
              : '•' * 10;
          return InkWell(
            key: Key('tsm-matrix-cell-$cell'),
            onTap: switch (onTap) {
              final tap? => actions.trigger(
                tomSecretsId('overlays.cell.editAction'),
                tap,
              ),
              null => null,
            },
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: TomSecretsSpacing.s,
                vertical: TomSecretsSpacing.sm,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: inherited
                      ? theme.dividerColor
                      : theme.colorScheme.tertiary,
                ),
                color: inherited
                    ? null
                    : theme.colorScheme.tertiaryContainer.withValues(
                        alpha: 0.35,
                      ),
              ),
              child: Row(
                children: [
                  Expanded(
                    // A value never joins a selection (tsm_ux15).
                    child: TomSecretsNoSelect(
                      child: Text(
                        text.isEmpty
                            ? textOf(tomSecretsId('overlays.cell.ownValueText'))
                            : inherited
                            ? textOf(
                                tomSecretsId('overlays.cell.inheritedText'),
                                {'value': text},
                              )
                            : text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: text.isEmpty
                              ? null
                              : tomSecretsMonospace().fontFamily,
                          fontSize: 13,
                          color: inherited
                              ? theme.colorScheme.onSurfaceVariant
                              : null,
                          fontStyle: text.isEmpty ? FontStyle.italic : null,
                        ),
                      ),
                    ),
                  ),
                  if (protected && value.isNotEmpty) ...[
                    if (shown)
                      TomIconButton(
                        tomId: 'overlays.cell.hideIconButton',
                        key: Key('tsm-matrix-reveal-$cell'),
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.visibility_off),
                        onPressed: actions.trigger(
                          'overlays.cell.hideIconButton',
                          () => reveal.toggle(cell),
                        ),
                      )
                    else
                      TomIconButton(
                        tomId: 'overlays.cell.revealIconButton',
                        key: Key('tsm-matrix-reveal-$cell'),
                        iconSize: 16,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.visibility),
                        onPressed: actions.trigger(
                          'overlays.cell.revealIconButton',
                          () => reveal.toggle(cell),
                        ),
                      ),
                    TomIconButton(
                      tomId: 'overlays.cell.copyIconButton',
                      iconSize: 16,
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.copy),
                      onPressed: actions.trigger(
                        'overlays.cell.copyIconButton',
                        () => clipboard.copy(value),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        }),
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xxs),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: labelStyle,
            ),
          ),
          Expanded(child: valueCell),
          SizedBox(width: TomSecretsSpacing.s),
          SizedBox(
            width: 230,
            child: Align(alignment: Alignment.centerLeft, child: source),
          ),
          SizedBox(width: 40, child: menu),
        ],
      ),
    );
  }
}

/// Where a row's value comes from, as a chip; ambiguous in red.
class _SourceChip extends TomStatelessWidget {
  _SourceChip(this.resolved, this.base);

  final TomSecretsResolved resolved;
  final TomSecretsIndexedEntry base;

  @override
  Widget buildContent(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final winner = resolved.winner;
    String text(String id, [Map<String, Object?>? params]) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), 'label', params);
    return switch (resolved.source) {
      TomSecretsValueSource.shared => TomSecretsChip(
        text(tomSecretsId('overlays.source.sharedChip')),
        icon: Icons.inventory_2_outlined,
      ),
      TomSecretsValueSource.overlay => TomSecretsChip(
        tomSecretsOverlayLabel(winner!),
        colour: scheme.tertiary,
        icon: Icons.layers_rounded,
      ),
      TomSecretsValueSource.otherFile => TomSecretsChip(
        text(tomSecretsId('overlays.source.otherFileChip'), {
          'store': winner!.store,
        }),
        colour: tomSecretsVaultColour(winner.store),
        icon: Icons.description_outlined,
      ),
      TomSecretsValueSource.none => TomSecretsChip(
        text(tomSecretsId('overlays.source.noneChip')),
        icon: Icons.block,
      ),
      TomSecretsValueSource.ambiguous => TomTooltip(
        tomId: 'overlays.source.tiedTooltip',
        params: {
          'tied': [
            for (final t in resolved.tied)
              {
                'store': t.store,
                'path': t.pathText,
                'bindings': '${t.bindings}',
              },
          ],
        },
        child: TomSecretsChip(
          TomTexts().count(
            'overlays.source.ambiguousMessage',
            resolved.tied.length,
          ),
          colour: scheme.error,
          icon: Icons.error_outline,
        ),
      ),
      TomSecretsValueSource.malformed => TomSecretsChip(
        resolved.error ?? text(tomSecretsId('overlays.source.refusedChip')),
        colour: scheme.error,
        icon: Icons.error_outline,
      ),
    };
  }
}

/// An overlay as `@host:server1`, several bindings comma-separated.
String tomSecretsOverlayLabel(TomSecretsIndexedEntry e) => [
  for (final MapEntry(:key, :value) in e.overlayBindings.entries)
    '$tomSecretsOverlayPrefix$key:$value',
].join(', ');

/// "Which value does … get?": qualifiers in, the resolution step by step out.
class _WhichBox extends TomStatelessWidget {
  _WhichBox({
    required this.controller,
    required this.error,
    required this.answer,
    required this.field,
    required this.dimensions,
    required this.base,
    required this.onResolve,
  });

  final TextEditingController controller;
  final String? error;
  final TomSecretsResolved? answer;
  final String field;
  final List<String> dimensions;
  final TomSecretsIndexedEntry base;
  final VoidCallback onResolve;

  @override
  Widget buildContent(BuildContext context) {
    final theme = Theme.of(context);
    final answer = this.answer;
    final bad = TextStyle(color: theme.colorScheme.error);
    final actions = TomSecretsActions();
    final resolve = actions.trigger('overlays.which.resolveButton', onResolve);
    String text(String id, String key, [Map<String, Object?>? params]) =>
        TomCtr.text(TomCtr.resolvePath(id, TomScope.current), key, params);
    return TomSecretsSection(
      title: text(tomSecretsId('overlays.which.whichSection'), 'title'),
      icon: Icons.help_outline_rounded,
      children: [
        Row(
          children: [
            Expanded(
              child: TomTextField(
                tomId: 'overlays.which.qualifiersSearchField',
                key: const Key('tsm-which-input'),
                controller: controller,
                params: {'dimensions': dimensions},
                decoration: InputDecoration(isDense: true, errorText: error),
                onSubmitted: (_) => resolve(),
              ),
            ),
            SizedBox(width: TomSecretsSpacing.s),
            TomFilledButton(
              tomId: 'overlays.which.resolveButton',
              key: const Key('tsm-which-resolve'),
              tonal: true,
              onPressed: resolve,
            ),
          ],
        ),
        if (answer != null) ...[
          SizedBox(height: TomSecretsSpacing.m),
          Text(answer.reference, style: tomSecretsMonospace(fontSize: 12)),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'overlays.which.requestText',
            style: theme.textTheme.labelLarge,
          ),
          Wrap(
            spacing: TomSecretsSpacing.s,
            runSpacing: TomSecretsSpacing.s,
            children: [
              for (final MapEntry(:key, :value) in answer.request.entries)
                TomSecretsChip(
                  text(tomSecretsId('overlays.which.requestChip'), 'label', {
                    'dimension': key,
                    'value': value,
                  }),
                ),
            ],
          ),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'overlays.which.candidatesText',
            params: {'count': answer.steps.length},
            style: theme.textTheme.labelLarge,
          ),
          for (final step in answer.steps)
            Padding(
              key: Key('tsm-which-step-${step.entry.store}-${step.entry.uuid}'),
              padding: EdgeInsets.symmetric(vertical: TomSecretsSpacing.xxs),
              child: Row(
                children: [
                  Icon(
                    step.kept ? Icons.check_circle_outline : Icons.cancel,
                    size: 16,
                    color: step.kept
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outline,
                  ),
                  SizedBox(width: TomSecretsSpacing.s),
                  Expanded(
                    child: TomText(
                      tomId: 'overlays.which.candidateText',
                      params: {
                        'store': step.entry.store,
                        'path': step.entry.pathText,
                        'bindings': step.entry.bindings.isEmpty
                            ? null
                            : _bindings(step.entry),
                        'kept': step.kept,
                        'rank': step.kept ? step.vector!.join(' ') : null,
                        'reason': switch (answer.dropReasonOf(step)) {
                          final why? => tomSecretsText(why),
                          null => null,
                        },
                      },
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          SizedBox(height: TomSecretsSpacing.s),
          TomText(
            tomId: 'overlays.which.answerText',
            style: theme.textTheme.labelLarge,
          ),
          switch (answer.source) {
            TomSecretsValueSource.ambiguous => Text(
              key: const Key('tsm-which-answer'),
              TomTexts().count(
                'overlays.which.ambiguousMessage',
                answer.tied.length,
              ),
              style: bad,
            ),
            TomSecretsValueSource.none => TomText(
              tomId: 'overlays.which.noneText',
              key: const Key('tsm-which-answer'),
              style: bad,
            ),
            TomSecretsValueSource.malformed => TomText(
              tomId: 'overlays.which.refusedText',
              key: const Key('tsm-which-answer'),
              params: {'error': answer.error},
              style: bad,
            ),
            TomSecretsValueSource.shared => TomText(
              tomId: 'overlays.which.sharedText',
              key: const Key('tsm-which-answer'),
              params: {'field': field},
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            TomSecretsValueSource.overlay => TomText(
              tomId: 'overlays.which.overlayText',
              key: const Key('tsm-which-answer'),
              params: {
                'field': field,
                'overlay': tomSecretsOverlayLabel(answer.winner!),
              },
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            TomSecretsValueSource.otherFile => TomText(
              tomId: 'overlays.which.otherFileText',
              key: const Key('tsm-which-answer'),
              params: {
                'field': field,
                'store': answer.winner!.store,
                'path': answer.winner!.pathText,
              },
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          },
        ],
      ],
    );
  }

  static String _bindings(TomSecretsIndexedEntry e) => [
    for (final MapEntry(:key, :value) in e.bindings.entries) '$key:$value',
  ].join(',');
}
