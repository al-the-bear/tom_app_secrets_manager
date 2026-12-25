// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Other builds of the app (part-app, "Tray and menu bar"): the screen a
/// launch shows when another build holds the one-instance channel, and the
/// banner of the other builds' login items.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../ports/desktop_ports.dart';
import '../state/stale_login_items.dart';
import '../widgets/actions.dart';
import '../widgets/style.dart' show TomSecretsSpacing;

/// [path] and [version] as the screens' texts name a build (the parameters
/// of a build's name, `\${build.path}` and `\${build.version}`).
Map<String, Object?> tomSecretsBuildParams(String path, String? version) => {
  'path': path,
  'version': version,
};

/// A launch found another build running: it names it and offers to quit it
/// and start this one, or to leave it (this launch ends).
class TomSecretsOtherInstanceScreen extends TomStatefulWidget {
  /// The screen for the build at [path] of [version] (both null: a build
  /// that does not say which it is); [onQuit] ends it and answers whether
  /// it ended, [onStart] starts this one then, [onCancel] ends this launch.
  TomSecretsOtherInstanceScreen({
    super.key,
    required this.path,
    required this.version,
    required this.onQuit,
    required this.onStart,
    required this.onCancel,
  });

  /// Where the running build is, when it said.
  final String? path;

  /// Its version, when it said.
  final String? version;

  /// Ends the running build; whether it ended.
  final Future<bool> Function() onQuit;

  /// Starts this launch as the app, once the other ended.
  final VoidCallback onStart;

  /// Leaves the running build; this launch ends.
  final VoidCallback onCancel;

  @override
  State<TomSecretsOtherInstanceScreen> createState() => _OtherInstanceState();
}

class _OtherInstanceState extends TomState<TomSecretsOtherInstanceScreen> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _busy = false;
  bool _notEnded = false;

  Future<void> _quit() async {
    setState(() {
      _busy = true;
      _notEnded = false;
    });
    final ended = await widget.onQuit();
    if (!mounted) return;
    if (ended) {
      widget.onStart();
      return;
    }
    setState(() {
      _busy = false;
      _notEnded = true;
    });
  }

  @override
  Widget buildContent(BuildContext context) {
    final path = widget.path;
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TomText(
                  tomId: 'otherBuilds.otherInstance.titleText',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                SizedBox(height: TomSecretsSpacing.m),
                TomSelectableText(
                  tomId: 'otherBuilds.otherInstance.runningText',
                  key: const Key('tsm-other-instance'),
                  params: {
                    'build': path == null
                        ? null
                        : tomSecretsBuildParams(path, widget.version),
                  },
                ),
                SizedBox(height: TomSecretsSpacing.s),
                TomText(tomId: 'otherBuilds.otherInstance.oneCopyText'),
                if (_notEnded) ...[
                  SizedBox(height: TomSecretsSpacing.m),
                  TomText(
                    tomId: 'otherBuilds.otherInstance.notEndedText',
                    key: const Key('tsm-other-instance-problem'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                SizedBox(height: TomSecretsSpacing.l),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    TomFilledButton(
                      tomId: 'otherBuilds.otherInstance.quitButton',
                      key: const Key('tsm-other-instance-quit'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'otherBuilds.otherInstance.quitButton',
                              _quit,
                            ),
                    ),
                    TomTextButton(
                      tomId: 'otherBuilds.otherInstance.keepButton',
                      key: const Key('tsm-other-instance-cancel'),
                      onPressed: _busy
                          ? null
                          : _actions.trigger(
                              'otherBuilds.otherInstance.keepButton',
                              widget.onCancel,
                            ),
                    ),
                  ],
                ),
                if (_busy)
                  Padding(
                    padding: EdgeInsets.only(top: TomSecretsSpacing.l),
                    child: LinearProgressIndicator(),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The banner of the other builds' login items: "Remove them", "Keep them";
/// then, for what the app cannot remove, where to switch it off.
class TomSecretsStaleLoginItemsBanner extends TomStatelessWidget {
  /// The banner.
  TomSecretsStaleLoginItemsBanner({super.key});

  @override
  Widget buildContent(BuildContext context) {
    final model = context.watch<TomSecretsStaleLoginItemsModel?>();
    if (model == null) return const SizedBox.shrink();
    final actions = TomSecretsActions();
    List<Map<String, Object?>> builds(List<TomSecretsStaleLoginItem> items) => [
      for (final i in items) tomSecretsBuildParams(i.path, i.version),
    ];
    if (model.items.isNotEmpty) {
      return MaterialBanner(
        key: const Key('tsm-stale-login-items'),
        leading: const Icon(Icons.login_rounded),
        content: TomText(
          tomId: 'otherBuilds.staleLoginItems.removeText',
          params: {'builds': builds(model.items)},
        ),
        actions: [
          TomTextButton(
            tomId: 'otherBuilds.staleLoginItems.keepButton',
            key: const Key('tsm-stale-login-items-keep'),
            onPressed: model.busy
                ? null
                : actions.trigger(
                    'otherBuilds.staleLoginItems.keepButton',
                    model.keep,
                  ),
          ),
          TomFilledButton(
            tomId: 'otherBuilds.staleLoginItems.removeButton',
            key: const Key('tsm-stale-login-items-remove'),
            onPressed: model.busy
                ? null
                : actions.trigger(
                    'otherBuilds.staleLoginItems.removeButton',
                    model.removeAll,
                  ),
          ),
        ],
      );
    }
    if (model.forSettings.isNotEmpty) {
      return MaterialBanner(
        key: const Key('tsm-stale-login-items-settings'),
        leading: const Icon(Icons.settings_rounded),
        content: TomText(
          tomId: 'otherBuilds.staleLoginItems.settingsText',
          params: {'builds': builds(model.forSettings)},
        ),
        actions: [
          TomTextButton(
            tomId: 'otherBuilds.staleLoginItems.doneButton',
            key: const Key('tsm-stale-login-items-done'),
            onPressed: actions.trigger(
              'otherBuilds.staleLoginItems.doneButton',
              model.settingsDone,
            ),
          ),
          TomFilledButton(
            tomId: 'otherBuilds.staleLoginItems.openButton',
            key: const Key('tsm-stale-login-items-open'),
            onPressed: actions.trigger(
              'otherBuilds.staleLoginItems.openButton',
              model.openSettings,
            ),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}
