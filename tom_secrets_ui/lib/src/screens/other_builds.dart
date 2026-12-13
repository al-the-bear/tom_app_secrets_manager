// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Other builds of the app (part-app, "Tray and menu bar"): the screen a
/// launch shows when another build holds the one-instance channel, and the
/// banner of the other builds' login items.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ports/desktop_ports.dart';
import '../state/stale_login_items.dart';
import '../widgets/style.dart' show TomSecretsSpacing;

/// [path] and [version] as the screens name a build.
String tomSecretsBuildName(String path, String? version) =>
    version == null ? path : '$path, $version';

/// A launch found another build running: it names it and offers to quit it
/// and start this one, or to leave it (this launch ends).
class TomSecretsOtherInstanceScreen extends StatefulWidget {
  /// The screen for the build at [path] of [version] (both null: a build
  /// that does not say which it is); [onQuit] ends it and answers whether
  /// it ended, [onStart] starts this one then, [onCancel] ends this launch.
  const TomSecretsOtherInstanceScreen({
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

class _OtherInstanceState extends State<TomSecretsOtherInstanceScreen> {
  bool _busy = false;
  String? _problem;

  Future<void> _quit() async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final ended = await widget.onQuit();
    if (!mounted) return;
    if (ended) {
      widget.onStart();
      return;
    }
    setState(() {
      _busy = false;
      _problem =
          'It did not end. Quit it from its icon in the menu bar or tray '
          '(Quit), then start this one again.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final path = widget.path;
    final running = path == null
        ? 'an older build that does not say where it is'
        : tomSecretsBuildName(path, widget.version);
    return Scaffold(
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Another copy is running',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: TomSecretsSpacing.m),
                SelectableText(
                  'Another copy of Tom Secrets Manager is running: '
                  '$running. Quit it?',
                  key: const Key('tsm-other-instance'),
                ),
                const SizedBox(height: TomSecretsSpacing.s),
                const Text(
                  'Only one copy runs at a time. This one is not started '
                  'while the other runs.',
                ),
                if (_problem case final p?) ...[
                  const SizedBox(height: TomSecretsSpacing.m),
                  Text(
                    p,
                    key: const Key('tsm-other-instance-problem'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: TomSecretsSpacing.l),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      key: const Key('tsm-other-instance-quit'),
                      onPressed: _busy ? null : () => unawaited(_quit()),
                      child: const Text('Quit it and start this one'),
                    ),
                    TextButton(
                      key: const Key('tsm-other-instance-cancel'),
                      onPressed: _busy ? null : widget.onCancel,
                      child: const Text('Keep it running'),
                    ),
                  ],
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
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
class TomSecretsStaleLoginItemsBanner extends StatelessWidget {
  /// The banner.
  const TomSecretsStaleLoginItemsBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final model = context.watch<TomSecretsStaleLoginItemsModel?>();
    if (model == null) return const SizedBox.shrink();
    String names(List<TomSecretsStaleLoginItem> items) => [
      for (final i in items) tomSecretsBuildName(i.path, i.version),
    ].join('; ');
    if (model.items.isNotEmpty) {
      return MaterialBanner(
        key: const Key('tsm-stale-login-items'),
        leading: const Icon(Icons.login_rounded),
        content: Text(
          'Other builds of Tom Secrets Manager start at login: '
          '${names(model.items)}. Remove them? They start next to this one, '
          'or instead of it.',
        ),
        actions: [
          TextButton(
            key: const Key('tsm-stale-login-items-keep'),
            onPressed: model.busy ? null : () => unawaited(model.keep()),
            child: const Text('Keep them'),
          ),
          FilledButton(
            key: const Key('tsm-stale-login-items-remove'),
            onPressed: model.busy ? null : () => unawaited(model.removeAll()),
            child: const Text('Remove them'),
          ),
        ],
      );
    }
    if (model.forSettings.isNotEmpty) {
      return MaterialBanner(
        key: const Key('tsm-stale-login-items-settings'),
        leading: const Icon(Icons.settings_rounded),
        content: Text(
          'Switch these off in System Settings › General › Login Items '
          '(an older build removes its own item only): '
          '${names(model.forSettings)}.',
        ),
        actions: [
          TextButton(
            key: const Key('tsm-stale-login-items-done'),
            onPressed: model.settingsDone,
            child: const Text('Done'),
          ),
          FilledButton(
            key: const Key('tsm-stale-login-items-open'),
            onPressed: () => unawaited(model.openSettings()),
            child: const Text('Open Login Items'),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}
