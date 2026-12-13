// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The start-up choice of the service the app uses (part-app, "Which
/// service"): the app's own service first, then the services used before,
/// last used first, then another running service, then the remote services
/// paired (protocol.md 6.9), last used first, with "Pair with a service…"
/// and Forget; "Remember my choice".
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../ports/service_host.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';
import 'gate_screens.dart';
import '../widgets/style.dart' show TomSecretsSpacing;

/// The choice of the service.
class TomSecretsServiceChoiceScreen extends StatefulWidget {
  /// The screen.
  const TomSecretsServiceChoiceScreen({super.key});

  @override
  State<TomSecretsServiceChoiceScreen> createState() =>
      _TomSecretsServiceChoiceScreenState();
}

class _TomSecretsServiceChoiceScreenState
    extends State<TomSecretsServiceChoiceScreen> {
  late final TomSecretsServiceChoice _choice = context
      .read<TomSecretsServiceChoice>();
  late TomSecretsServiceKind _kind = _choice.preselected;
  // Remembered unless the user asks at every start; a first choice is
  // remembered by default, so the dialog does not come at every start.
  late bool _remember = _choice.remembered != null || _choice.history.isEmpty;

  static String _date(DateTime d) {
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }

  Future<void> _pair() async {
    final paired = await showDialog<TomSecretsRemoteService>(
      context: context,
      builder: (_) => TomSecretsRemotePairDialog(choice: _choice),
    );
    if (paired != null && mounted) setState(() => _kind = paired.kind);
  }

  Future<void> _forget(TomSecretsRemoteService remote) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Forget ${remote.service}?'),
        content: Text(
          'This app no longer offers the service at ${remote.address}, and '
          'this device is revoked there if it can be reached now. To use it '
          'again, pair again (tsm remote pair there).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('tsm-service-choice-forget-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (sure != true) return;
    await _choice.forgetRemote(remote.kind);
    if (mounted && _kind == remote.kind) {
      setState(() => _kind = _choice.kinds.first);
    }
  }

  @override
  Widget build(BuildContext context) {
    final choice = context.watch<TomSecretsServiceChoice>();
    final attached =
        context.watch<TomSecretsServiceConnection>().phase ==
        TomSecretsConnectionPhase.attached;
    final theme = Theme.of(context);
    final used = {
      for (final s in choice.history)
        if (s.kind != TomSecretsServiceKind.inApp) s.kind: s,
    };
    final remotes = [...?choice.remotes?.services]
      ..sort((a, b) {
        final ua = used[a.kind]?.lastUsed ?? a.pairedAt;
        final ub = used[b.kind]?.lastUsed ?? b.pairedAt;
        return ub.compareTo(ua);
      });
    return TomSecretsGateCard(
      title: 'Which secrets service?',
      icon: Icons.dns_outlined,
      children: [
        if (choice.reason case final reason?) ...[
          Text(
            'The service chosen before did not answer: $reason',
            key: const Key('tsm-service-choice-reason'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          const SizedBox(height: TomSecretsSpacing.m),
        ],
        RadioGroup<TomSecretsServiceKind>(
          groupValue: _kind,
          onChanged: (k) => setState(() => _kind = k ?? _kind),
          child: Column(
            children: [
              if (choice.kinds.contains(TomSecretsServiceKind.inApp))
                const RadioListTile<TomSecretsServiceKind>(
                  key: Key('tsm-service-choice-in-app'),
                  value: TomSecretsServiceKind.inApp,
                  title: Text('Run the service in this app'),
                  subtitle: Text(
                    'Connect directly. It ends with the app; programs on '
                    'this machine (tsm get, ssh, git, the browser) need a '
                    'service of its own (Settings › This machine).',
                  ),
                ),
              for (final s in used.values)
                if (!s.kind.isRemote)
                  RadioListTile<TomSecretsServiceKind>(
                    key: Key('tsm-service-choice-used-${s.kind.name}'),
                    value: s.kind,
                    title: const Text('This machine\'s running service'),
                    subtitle: Text(
                      [?s.words, 'last used ${_date(s.lastUsed)}'].join(' · '),
                    ),
                  ),
              if (choice.kinds.contains(TomSecretsServiceKind.local) &&
                  !used.containsKey(TomSecretsServiceKind.local))
                const RadioListTile<TomSecretsServiceKind>(
                  key: Key('tsm-service-choice-another'),
                  value: TomSecretsServiceKind.local,
                  title: Text('Connect to another running service…'),
                  subtitle: Text(
                    'A service running on this machine on its own (tsm '
                    'install, tsm start), which programs reach too. You '
                    'compare its words before the app sends it anything.',
                  ),
                ),
              for (final r in remotes)
                RadioListTile<TomSecretsServiceKind>(
                  key: Key('tsm-service-choice-remote-${r.id}'),
                  value: r.kind,
                  title: Text('${r.service} (${r.address})'),
                  subtitle: Text(
                    [
                      r.words,
                      if (used[r.kind] case final u?)
                        'last used ${_date(u.lastUsed)}'
                      else
                        'paired ${_date(r.pairedAt)}',
                    ].join(' · '),
                  ),
                  secondary: IconButton(
                    key: Key('tsm-service-choice-forget-${r.id}'),
                    tooltip: 'Forget this service',
                    icon: const Icon(Icons.link_off),
                    onPressed: () => unawaited(_forget(r)),
                  ),
                ),
            ],
          ),
        ),
        if (choice.remotes != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const Key('tsm-service-choice-pair'),
              icon: const Icon(Icons.add_link),
              label: const Text('Pair with a service…'),
              onPressed: () => unawaited(_pair()),
            ),
          ),
        CheckboxListTile(
          key: const Key('tsm-service-choice-remember'),
          value: _remember,
          onChanged: (v) => setState(() => _remember = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('Remember my choice'),
          subtitle: const Text(
            'Change it in Settings › This machine, or hold Shift (Alt on '
            'Windows) while the app starts.',
          ),
        ),
        const SizedBox(height: TomSecretsSpacing.m),
        FilledButton(
          key: const Key('tsm-service-choice-continue'),
          onPressed: () => unawaited(choice.choose(_kind, remember: _remember)),
          child: const Text('Continue'),
        ),
        if (attached) ...[
          const SizedBox(height: TomSecretsSpacing.s),
          OutlinedButton(
            key: const Key('tsm-service-choice-cancel'),
            onPressed: choice.cancel,
            child: const Text('Keep the service in use'),
          ),
        ],
      ],
    );
  }
}

/// "Pair with a service…" (protocol.md 6.9): the address and the one-time
/// code `tsm remote pair` printed on the service's machine; then the
/// service's words, to compare with `tsm status` there. Pops the service
/// paired, or null.
class TomSecretsRemotePairDialog extends StatefulWidget {
  /// The dialog pairing through [choice].
  const TomSecretsRemotePairDialog({required this.choice, super.key});

  /// The choice that pairs.
  final TomSecretsServiceChoice choice;

  @override
  State<TomSecretsRemotePairDialog> createState() =>
      _TomSecretsRemotePairDialogState();
}

class _TomSecretsRemotePairDialogState
    extends State<TomSecretsRemotePairDialog> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _code = TextEditingController();
  bool _busy = false;
  String? _error;
  TomSecretsRemoteService? _paired;

  /// The words were not the same: the service was forgotten (and this
  /// device revoked there).
  bool _rejected = false;

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final paired = await widget.choice.pairRemote(
        _address.text.trim(),
        _code.text.trim(),
      );
      if (mounted) setState(() => _paired = paired);
    } on TomSecretsRemotePairingException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Not the same": forgets the service just paired, which revokes this
  /// device there.
  Future<void> _notTheSame(TomSecretsRemoteService paired) async {
    setState(() => _busy = true);
    try {
      await widget.choice.forgetRemote(paired.kind);
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _rejected = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final paired = _paired;
    if (paired != null && _rejected) {
      return AlertDialog(
        key: const Key('tsm-remote-pair-rejected'),
        title: const Text('Not paired'),
        content: Text(
          'The words differ, so ${paired.address} is not the service you '
          'meant. This app forgot it and revoked this device there. Check '
          'the address, then run tsm remote pair on the right machine and '
          'pair again.',
        ),
        actions: [
          FilledButton(
            key: const Key('tsm-remote-pair-close'),
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      );
    }
    if (paired != null) {
      return AlertDialog(
        title: Text('Paired with ${paired.service}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Its words are below. Compare them with what tsm status shows '
              'on that machine (identity): they must be the same.',
            ),
            const SizedBox(height: TomSecretsSpacing.s),
            SelectableText(
              paired.words,
              key: const Key('tsm-remote-pair-words'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (_busy) ...[
              const SizedBox(height: TomSecretsSpacing.m),
              const LinearProgressIndicator(),
            ],
          ],
        ),
        actions: [
          TextButton(
            key: const Key('tsm-remote-pair-not-same'),
            onPressed: _busy ? null : () => unawaited(_notTheSame(paired)),
            child: const Text('Not the same'),
          ),
          FilledButton(
            key: const Key('tsm-remote-pair-done'),
            onPressed: _busy ? null : () => Navigator.pop(context, paired),
            child: const Text('The same'),
          ),
        ],
      );
    }
    return AlertDialog(
      title: const Text('Pair with a service'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'On the machine the service runs on, run tsm remote pair and '
            'enter what it prints. The code pairs one device within 5 '
            'minutes.',
          ),
          const SizedBox(height: TomSecretsSpacing.m),
          TextField(
            key: const Key('tsm-remote-pair-address'),
            controller: _address,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Address',
              hintText: '10.8.0.6:47740',
            ),
          ),
          TextField(
            key: const Key('tsm-remote-pair-code'),
            controller: _code,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Code',
              hintText: '7-guitar-orbit',
            ),
            onSubmitted: (_) => unawaited(_go()),
          ),
          if (_error case final error?) ...[
            const SizedBox(height: TomSecretsSpacing.m),
            Text(
              error,
              key: const Key('tsm-remote-pair-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_busy) ...[
            const SizedBox(height: TomSecretsSpacing.m),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('tsm-remote-pair-go'),
          onPressed: _busy ? null : () => unawaited(_go()),
          child: const Text('Pair'),
        ),
      ],
    );
  }
}
