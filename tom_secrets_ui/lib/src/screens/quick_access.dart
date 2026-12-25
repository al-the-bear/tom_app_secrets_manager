// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The quick-access popup (part-app): a search over the open vaults' logins
/// and API tokens, opened by the global hotkey, the tray or the global
/// auto-type hotkey (then listing the entries that fit the active window).
///
/// - **Enter** copies the password (the protected clipboard, cleared after
///   its timeout);
/// - **Shift+Enter** copies the user name;
/// - **Alt+Enter** (Option on macOS) types it into the window that was
///   active (auto-type, part-password-manager);
/// - **Escape** closes it; the window hides again when it was hidden.
///
/// Each row has the same three as buttons.
library;

import 'package:material_ui/material_ui.dart';

import '../widgets/style.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart' show TomProtectedClipboard;
import 'package:tom_core_kernel/tom_core_kernel.dart' show ScopeCapture;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';

import '../state/auto_type.dart';
import '../state/session_state.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';

/// Shows the quick-access popup for [request] until it is closed.
Future<void> tomSecretsShowQuickAccess(
  BuildContext context, {
  required TomSecretsQuickAccessRequest request,
  required TomProtectedClipboard clipboard,
}) => TomDialogs.showDialog<void>(
  context: context,
  builder: (_) =>
      TomSecretsQuickAccessDialog(request: request, clipboard: clipboard),
);

/// The popup.
class TomSecretsQuickAccessDialog extends TomStatefulWidget {
  /// For [request], copying through [clipboard].
  TomSecretsQuickAccessDialog({
    super.key,
    required this.request,
    required this.clipboard,
  });

  /// What it was opened for.
  final TomSecretsQuickAccessRequest request;

  /// The protected clipboard.
  final TomProtectedClipboard clipboard;

  @override
  State<TomSecretsQuickAccessDialog> createState() => _QuickAccessState();
}

class _QuickAccessState extends TomState<TomSecretsQuickAccessDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  final _query = TextEditingController();
  int _selected = 0;

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<TomSecretsEntryView> _results(TomSecretsSession session) {
    final candidates = widget.request.candidates.toSet();
    final query = _query.text.trim().toLowerCase();
    return [
      for (final v in session.index)
        if ((candidates.isEmpty || candidates.contains(v.ref)) &&
            (v.type == TomSecretsEntryType.login ||
                v.type == TomSecretsEntryType.apiToken) &&
            (query.isEmpty || v.searchText.contains(query)))
          v,
    ]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  Future<void> _finish() async {
    final quick = context.read<TomSecretsQuickAccess>();
    if (mounted) Navigator.of(context).pop();
    await quick.close();
  }

  Future<void> _copy(TomSecretsEntryView view, String field) async {
    final value = view.entry.getString(KdbxKey(field))?.getText() ?? '';
    await widget.clipboard.copy(value);
    await _finish();
  }

  Future<void> _type(TomSecretsEntryView view) async {
    final quick = context.read<TomSecretsQuickAccess>();
    if (mounted) Navigator.of(context).pop();
    await quick.typeInto(view.ref);
  }

  KeyEventResult _onKey(
    KeyEvent event,
    List<TomSecretsEntryView> results,
    bool canType,
  ) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _actions.trigger(
          tomSecretsId('quickAccess.keys.nextAction'),
          () => setState(
            () => _selected = (_selected + 1).clamp(0, results.length - 1),
          ),
        )();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _actions.trigger(
          tomSecretsId('quickAccess.keys.previousAction'),
          () => setState(
            () => _selected = (_selected - 1).clamp(0, results.length - 1),
          ),
        )();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        _actions.trigger(
          tomSecretsId('quickAccess.keys.closeAction'),
          _finish,
        )();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter:
        if (results.isEmpty) return KeyEventResult.handled;
        final view = results[_selected.clamp(0, results.length - 1)];
        if (keys.isAltPressed) {
          if (canType) {
            _actions.trigger(
              tomSecretsId('quickAccess.keys.typeAction'),
              () => _type(view),
            )();
          }
        } else if (keys.isShiftPressed) {
          _actions.trigger(
            tomSecretsId('quickAccess.keys.copyUserNameAction'),
            () => _copy(view, 'UserName'),
          )();
        } else {
          _actions.trigger(
            tomSecretsId('quickAccess.keys.copyPasswordAction'),
            () => _copy(view, 'Password'),
          )();
        }
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final scope = ScopeCapture();
    final session = context.watch<TomSecretsSession>();
    final quick = context.watch<TomSecretsQuickAccess>();
    final support = quick.support;
    final results = _results(session);
    final theme = Theme.of(context);
    final title = widget.request.windowTitle;
    // The program the keys go to, so a window that only borrowed a site's
    // title is seen for what it is.
    final program = widget.request.window?.programName;
    return Dialog(
      key: const Key('tsm-quick-access'),
      alignment: Alignment.topCenter,
      insetPadding: EdgeInsets.only(
        top: 80,
        left: TomSecretsSpacing.xl,
        right: TomSecretsSpacing.xl,
      ),
      child: SizedBox(
        width: 560,
        height: 440,
        child: Focus(
          onKeyEvent: (_, event) => _onKey(event, results, support.available),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.all(TomSecretsSpacing.m),
                child: TomTextField(
                  tomId: 'quickAccess.search.loginsSearchField',
                  key: const Key('tsm-quick-access-search'),
                  controller: _query,
                  autofocus: true,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    isDense: true,
                  ),
                  onChanged: (_) => setState(() => _selected = 0),
                ),
              ),
              if (widget.request.message case final message?)
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: TomSecretsSpacing.m,
                  ),
                  child: Text(
                    tomSecretsText(message),
                    key: const Key('tsm-quick-access-message'),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: TomSecretsSpacing.m),
                child: TomText(
                  tomId: 'quickAccess.search.keysText',
                  params: {
                    'canType': support.available,
                    'title': title,
                    'program': program,
                    'reason': switch (support.reason) {
                      final reason? => tomSecretsText(reason),
                      null => null,
                    },
                  },
                  style: theme.textTheme.bodySmall,
                ),
              ),
              const Divider(),
              Expanded(
                child: results.isEmpty
                    ? Center(
                        child: TomText(tomId: 'quickAccess.results.emptyText'),
                      )
                    : ListView.builder(
                        itemCount: results.length,
                        itemBuilder: scope.wrap2((context, i) {
                          final v = results[i];
                          return TomListTile(
                            tomId: 'quickAccess.results.entryTile',
                            params: {'title': v.title},
                            key: Key('tsm-quick-access-${v.ref}'),
                            dense: true,
                            selected: i == _selected,
                            subtitle: TomText(
                              tomId: 'quickAccess.results.whereText',
                              params: {
                                'store': v.ref.store,
                                'userName': v.userName,
                              },
                            ),
                            onTap: _actions.trigger(
                              'quickAccess.results.entryTile',
                              () => setState(() => _selected = i),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                TomIconButton(
                                  tomId: tomSecretsId(
                                    'quickAccess.results.copyPasswordIconButton',
                                  ),
                                  key: Key('tsm-quick-access-password-$i'),
                                  icon: const Icon(Icons.key),
                                  onPressed: _actions.trigger(
                                    tomSecretsId(
                                      'quickAccess.results.copyPasswordIconButton',
                                    ),
                                    () => _copy(v, 'Password'),
                                  ),
                                ),
                                TomIconButton(
                                  tomId: tomSecretsId(
                                    'quickAccess.results.copyUserNameIconButton',
                                  ),
                                  key: Key('tsm-quick-access-user-$i'),
                                  icon: const Icon(Icons.person),
                                  onPressed: _actions.trigger(
                                    tomSecretsId(
                                      'quickAccess.results.copyUserNameIconButton',
                                    ),
                                    () => _copy(v, 'UserName'),
                                  ),
                                ),
                                TomIconButton(
                                  tomId: 'quickAccess.results.typeIconButton',
                                  key: Key('tsm-quick-access-type-$i'),
                                  // Not available: why not, as the auto-type
                                  // support says it (tsm_i18n9).
                                  tooltip: switch (support.reason) {
                                    final reason? when !support.available =>
                                      tomSecretsText(reason),
                                    _ => null,
                                  },
                                  icon: const Icon(Icons.keyboard),
                                  onPressed: support.available
                                      ? _actions.trigger(
                                          tomSecretsId(
                                            'quickAccess.results.typeIconButton',
                                          ),
                                          () => _type(v),
                                        )
                                      : null,
                                ),
                              ],
                            ),
                          );
                        }),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
