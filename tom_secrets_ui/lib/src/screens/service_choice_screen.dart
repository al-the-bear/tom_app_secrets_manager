// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The start-up choice of the service the app uses (part-app, "Which
/// service"): the app's own service first, then the services used before,
/// last used first, then another running service, then the remote services
/// paired (protocol.md 6.9), last used first, with "Pair with a service…"
/// and Forget; "Remember my choice".
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../ports/service_host.dart';
import '../state/service_choice.dart';
import '../state/service_connection.dart';
import '../state/text_ref.dart';
import '../widgets/actions.dart';
import 'gate_screens.dart';
import '../widgets/style.dart' show TomSecretsSpacing;

/// The choice of the service.
class TomSecretsServiceChoiceScreen extends TomStatefulWidget {
  /// The screen.
  TomSecretsServiceChoiceScreen({super.key});

  @override
  State<TomSecretsServiceChoiceScreen> createState() =>
      _TomSecretsServiceChoiceScreenState();
}

class _TomSecretsServiceChoiceScreenState
    extends TomState<TomSecretsServiceChoiceScreen> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  late final TomSecretsServiceChoice _choice = context
      .read<TomSecretsServiceChoice>();
  late TomSecretsServiceKind _kind = _choice.preselected;
  // Remembered unless the user asks at every start; a first choice is
  // remembered by default, so the dialog does not come at every start.
  late bool _remember = _choice.remembered != null || _choice.history.isEmpty;

  /// [d] as the screen shows a date (the local `yyyy-MM-dd`), a parameter
  /// of its texts.
  static String _date(DateTime d) {
    final l = d.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${l.year}-${two(l.month)}-${two(l.day)}';
  }

  Future<void> _pair() async {
    final paired = await TomDialogs.showDialog<TomSecretsRemoteService>(
      context: context,
      builder: (_) => TomSecretsRemotePairDialog(choice: _choice),
    );
    if (paired != null && mounted) setState(() => _kind = paired.kind);
  }

  Future<void> _forget(TomSecretsRemoteService remote) async {
    final sure = await TomDialogs.showDialog<bool>(
      context: context,
      builder: (context) => TomAlertDialog(
        tomId: 'serviceChoice.forget.forgetDialog',
        params: {'service': remote.service},
        content: TomText(
          tomId: 'serviceChoice.forget.forgetText',
          params: {'address': remote.address},
        ),
        actions: [
          TomTextButton(
            tomId: 'common.cancelButton',
            onPressed: _actions.trigger(
              'common.cancelButton',
              () => Navigator.pop(context, false),
            ),
          ),
          TomFilledButton(
            tomId: 'serviceChoice.forget.forgetButton',
            key: const Key('tsm-service-choice-forget-confirm'),
            onPressed: _actions.trigger(
              'serviceChoice.forget.forgetButton',
              () => Navigator.pop(context, true),
            ),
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
  Widget buildContent(BuildContext context) {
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
      titleId: tomSecretsId('serviceChoice.choice.titleText'),
      icon: Icons.dns_outlined,
      children: [
        if (choice.reason case final reason?) ...[
          TomText(
            tomId: 'serviceChoice.choice.reasonText',
            params: {'reason': tomSecretsText(reason)},
            key: const Key('tsm-service-choice-reason'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          SizedBox(height: TomSecretsSpacing.m),
        ],
        RadioGroup<TomSecretsServiceKind>(
          groupValue: _kind,
          onChanged: (k) => setState(() => _kind = k ?? _kind),
          child: Column(
            children: [
              if (choice.kinds.contains(TomSecretsServiceKind.inApp))
                TomRadioListTile<TomSecretsServiceKind>(
                  tomId: 'serviceChoice.choice.inAppRadio',
                  key: const Key('tsm-service-choice-in-app'),
                  value: TomSecretsServiceKind.inApp,
                ),
              for (final s in used.values)
                if (!s.kind.isRemote)
                  TomRadioListTile<TomSecretsServiceKind>(
                    tomId: 'serviceChoice.choice.usedRadio',
                    params: {'words': s.words, 'lastUsed': _date(s.lastUsed)},
                    key: Key('tsm-service-choice-used-${s.kind.name}'),
                    value: s.kind,
                  ),
              if (choice.kinds.contains(TomSecretsServiceKind.local) &&
                  !used.containsKey(TomSecretsServiceKind.local))
                TomRadioListTile<TomSecretsServiceKind>(
                  tomId: 'serviceChoice.choice.anotherRadio',
                  key: const Key('tsm-service-choice-another'),
                  value: TomSecretsServiceKind.local,
                ),
              for (final r in remotes)
                TomRadioListTile<TomSecretsServiceKind>(
                  tomId: 'serviceChoice.choice.remoteRadio',
                  params: {
                    'service': r.service,
                    'address': r.address,
                    'words': r.words,
                    'lastUsed': switch (used[r.kind]) {
                      final u? => _date(u.lastUsed),
                      null => null,
                    },
                    'pairedAt': _date(r.pairedAt),
                  },
                  key: Key('tsm-service-choice-remote-${r.id}'),
                  value: r.kind,
                  secondary: TomIconButton(
                    tomId: 'serviceChoice.choice.forgetIconButton',
                    key: Key('tsm-service-choice-forget-${r.id}'),
                    icon: const Icon(Icons.link_off),
                    onPressed: _actions.trigger(
                      'serviceChoice.choice.forgetIconButton',
                      () => _forget(r),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (choice.remotes != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TomTextButton(
              tomId: 'serviceChoice.choice.pairButton',
              key: const Key('tsm-service-choice-pair'),
              icon: const Icon(Icons.add_link),
              onPressed: _actions.trigger(
                'serviceChoice.choice.pairButton',
                _pair,
              ),
            ),
          ),
        TomCheckboxListTile(
          tomId: 'serviceChoice.choice.rememberCheckbox',
          key: const Key('tsm-service-choice-remember'),
          value: _remember,
          onChanged: (v) => setState(() => _remember = v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        SizedBox(height: TomSecretsSpacing.m),
        TomFilledButton(
          tomId: 'serviceChoice.choice.continueButton',
          key: const Key('tsm-service-choice-continue'),
          onPressed: _actions.trigger(
            'serviceChoice.choice.continueButton',
            () => choice.choose(_kind, remember: _remember),
          ),
        ),
        if (attached) ...[
          SizedBox(height: TomSecretsSpacing.s),
          TomOutlinedButton(
            tomId: 'serviceChoice.choice.keepButton',
            key: const Key('tsm-service-choice-cancel'),
            onPressed: _actions.trigger(
              'serviceChoice.choice.keepButton',
              choice.cancel,
            ),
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
class TomSecretsRemotePairDialog extends TomStatefulWidget {
  /// The dialog pairing through [choice].
  TomSecretsRemotePairDialog({required this.choice, super.key});

  /// The choice that pairs.
  final TomSecretsServiceChoice choice;

  @override
  State<TomSecretsRemotePairDialog> createState() =>
      _TomSecretsRemotePairDialogState();
}

class _TomSecretsRemotePairDialogState
    extends TomState<TomSecretsRemotePairDialog> {
  late final _actions = TomSecretsActions(widget.constructionScope);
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
      // The pairing's own message (data, not a text of these screens).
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
  Widget buildContent(BuildContext context) {
    final paired = _paired;
    if (paired != null && _rejected) {
      return TomAlertDialog(
        tomId: 'serviceChoice.notPaired.notPairedDialog',
        key: const Key('tsm-remote-pair-rejected'),
        content: TomText(
          tomId: 'serviceChoice.notPaired.differText',
          params: {'address': paired.address},
        ),
        actions: [
          TomFilledButton(
            tomId: 'common.closeButton',
            key: const Key('tsm-remote-pair-close'),
            onPressed: _actions.trigger(
              'common.closeButton',
              () => Navigator.pop(context),
            ),
          ),
        ],
      );
    }
    if (paired != null) {
      return TomAlertDialog(
        tomId: 'serviceChoice.paired.pairedDialog',
        params: {'service': paired.service},
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TomText(tomId: 'serviceChoice.paired.compareText'),
            SizedBox(height: TomSecretsSpacing.s),
            SelectableText(
              paired.words,
              key: const Key('tsm-remote-pair-words'),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (_busy) ...[
              SizedBox(height: TomSecretsSpacing.m),
              const LinearProgressIndicator(),
            ],
          ],
        ),
        actions: [
          TomTextButton(
            tomId: 'serviceChoice.paired.notSameButton',
            key: const Key('tsm-remote-pair-not-same'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'serviceChoice.paired.notSameButton',
                    () => _notTheSame(paired),
                  ),
          ),
          TomFilledButton(
            tomId: 'serviceChoice.paired.sameButton',
            key: const Key('tsm-remote-pair-done'),
            onPressed: _busy
                ? null
                : _actions.trigger(
                    'serviceChoice.paired.sameButton',
                    () => Navigator.pop(context, paired),
                  ),
          ),
        ],
      );
    }
    return TomAlertDialog(
      tomId: 'serviceChoice.pair.pairDialog',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TomText(tomId: 'serviceChoice.pair.introText'),
          SizedBox(height: TomSecretsSpacing.m),
          TomTextField(
            tomId: 'serviceChoice.pair.addressField',
            key: const Key('tsm-remote-pair-address'),
            controller: _address,
            enabled: !_busy,
          ),
          TomTextField(
            tomId: 'serviceChoice.pair.codeField',
            key: const Key('tsm-remote-pair-code'),
            controller: _code,
            enabled: !_busy,
            onSubmitted: (_) =>
                _actions.trigger('serviceChoice.pair.pairButton', _go)(),
          ),
          if (_error case final error?) ...[
            SizedBox(height: TomSecretsSpacing.m),
            Text(
              error,
              key: const Key('tsm-remote-pair-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          if (_busy) ...[
            SizedBox(height: TomSecretsSpacing.m),
            const LinearProgressIndicator(),
          ],
        ],
      ),
      actions: [
        TomTextButton(
          tomId: 'common.cancelButton',
          onPressed: _busy
              ? null
              : _actions.trigger(
                  'common.cancelButton',
                  () => Navigator.pop(context),
                ),
        ),
        TomFilledButton(
          tomId: 'serviceChoice.pair.pairButton',
          key: const Key('tsm-remote-pair-go'),
          onPressed: _busy
              ? null
              : _actions.trigger('serviceChoice.pair.pairButton', _go),
        ),
      ],
    );
  }
}
