// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The screens' buttons and menu items as registered Tom actions
/// (ui_authorization.md § 4, tsm_i18n4): each runs through a
/// `TomActionTrigger`, so its grade is checked when it is shown (the
/// element's own `tomId`) and again when it runs (the action's
/// `canonicalPath`, the same path).
library;

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

/// A screen's actions, constructed in the scope the screen was constructed
/// in. [trigger] answers the callback of the element `id` (the element's own
/// `tomId`, e.g. `gate.unlockButton`): the action `<scope>.<id>` with [run]
/// as its body, refused unless its grade is `full`.
class TomSecretsActions {
  /// The actions of a screen constructed in [scope] (default: the current
  /// scope).
  TomSecretsActions([TomScope? scope]) : _scope = scope ?? TomScope.current;

  final TomScope _scope;
  final Map<String, TomActionController> _controllers = {};
  final Map<String, _TomSecretsCallbackAction> _actions = {};

  /// The callback for `onPressed` / `onTap` of the element [id], running
  /// [run] (a `Future` is not awaited) when the action's grade is `full`.
  ///
  /// Rows of one list share an element id and so one action: each callback
  /// sets its own [run] as the action's body right before it triggers it.
  VoidCallback trigger(String id, FutureOr<void> Function() run) {
    final action = _callbackAction(id);
    final trigger = TomActionTrigger<TomActionContext, TomActionUndo>(
      action: action,
      contextBuilder: TomActionContext.new,
    );
    return () {
      action.body = run;
      trigger.trigger();
    };
  }

  /// The registered action of the element [id].
  TomAction<TomActionContext, TomActionUndo> action(String id) =>
      _callbackAction(id);

  _TomSecretsCallbackAction _callbackAction(String id) {
    final dot = id.lastIndexOf('.');
    if (dot <= 0) throw ArgumentError.value(id, 'id', 'no section');
    final section = id.substring(0, dot);
    return _actions.putIfAbsent(
      id,
      () => _TomSecretsCallbackAction(
        id.substring(dot + 1),
        _controllers.putIfAbsent(
          section,
          () => TomActionController(controllerId: section, scope: _scope),
        ),
      ),
    );
  }
}

class _TomSecretsCallbackAction extends TomSimpleAction<TomActionContext> {
  _TomSecretsCallbackAction(String id, TomActionController controller)
    : super(actionId: id, controller: controller);

  FutureOr<void> Function() body = _nothing;

  static void _nothing() {}

  @override
  void executeSimple(TomActionContext context, TomActionTransaction tx) {
    final result = body();
    if (result is Future<void>) unawaited(result);
  }
}

/// The scope of the nearest Tom widget above [context] (a
/// `TomStatefulWidget` or a Tom node), else the current scope: where a
/// widget built by code that keeps no scope of its own reads its texts and
/// grades (a screen of a later step of the text move, tsm_i18n5–tsm_i18n8,
/// that constructs one of the moved widgets).
TomScope tomSecretsScopeOf(BuildContext context) {
  TomScope? scopeOf(Widget widget) => switch (widget) {
    TomStatefulWidget(:final constructionScope) => constructionScope,
    TomNodeBase(:final constructionScope) => constructionScope,
    _ => null,
  };
  var found = context is Element ? scopeOf(context.widget) : null;
  if (found == null) {
    context.visitAncestorElements((element) {
      found = scopeOf(element.widget);
      return found == null;
    });
  }
  return found ?? TomScope.current;
}

/// [body] run in [tomSecretsScopeOf] [context].
T tomSecretsInScopeOf<T>(BuildContext context, T Function() body) =>
    tomSecretsScopeOf(context).runInScope(body);

/// [build]'s widget under the grade of the element [id] (resolved under the
/// current scope, so in `buildContent`): nothing for `none`, the theme's
/// read-only or disabled treatment for `read` and `disabled`, as it is for
/// `full`. For a plain Flutter widget no Tom component can replace
/// (ui_authorization.md § 4), e.g. a text field that shows no label.
Widget tomSecretsGraded(
  BuildContext context,
  String id,
  Widget Function() build,
) => TomThemeScope.applyAuthState(
  context,
  TomAuthorization.resolveAuth(TomCtr.resolvePath(id, TomScope.current)!),
  build,
);
