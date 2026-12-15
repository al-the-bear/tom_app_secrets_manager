// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A save that waits for GitHub (tsm_ux17): GitHub cannot be reached (or
/// refused the token), so the service keeps the change in memory and writes
/// it, merged when another device wrote meanwhile, at the next refresh that
/// reaches GitHub. The entry editor says so at the save
/// ([tomSecretsWaitingSaveMessage]); [TomSecretsWaitingSaveBanner] shows
/// each vault with such a change until it is written, then says when it
/// was written; Status counts it.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_ui_support/tom_ui_support.dart' show tomShowNotice;

import '../state/session_state.dart';
import '../state/text_ref.dart';
import 'style.dart';

/// What the editor says after a save that waits for GitHub; [state] is the
/// vault's state as the service reports it (`token_expired`: GitHub
/// refused the token).
TomSecretsTextRef tomSecretsWaitingSaveMessage(String? state) =>
    state == 'token_expired'
    ? (id: 'waitingSave.tokenRefusedMessage', params: const {})
    : (id: 'waitingSave.offlineMessage', params: const {});

/// [at] in local time as `HH:MM`.
String _clock(DateTime at) {
  final local = at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(local.hour)}:${two(local.minute)}';
}

/// The vaults with a change that waits for GitHub, one line each, until
/// the service wrote it; then a notice says when it was written. Nothing
/// is shown while no change waits; keep it in the tree so the notice comes.
class TomSecretsWaitingSaveBanner extends TomStatefulWidget {
  /// The banner.
  TomSecretsWaitingSaveBanner({super.key});

  @override
  State<TomSecretsWaitingSaveBanner> createState() => _WaitingState();
}

class _WaitingState extends TomState<TomSecretsWaitingSaveBanner> {
  late final _texts = widget.constructionScope.runInScope(TomTexts.new);
  StreamSubscription<({String store, DateTime since, DateTime at})>? _sub;
  TomSecretsSession? _session;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = context.read<TomSecretsSession>();
    if (identical(session, _session)) return;
    _session = session;
    unawaited(_sub?.cancel());
    _sub = session.written.listen((w) {
      if (!mounted) return;
      // The messenger of the moment (the app's screens change meanwhile).
      tomShowNotice(
        ScaffoldMessenger.maybeOf(context),
        kind: 'save-written',
        message: _texts.text(
          'waitingSave.writtenMessage.text',
          params: {
            'store': w.store,
            'since': _clock(w.since),
            'at': _clock(w.at),
          },
        ),
      );
    });
  }

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    super.dispose();
  }

  @override
  Widget buildContent(BuildContext context) {
    final waiting = context.watch<TomSecretsSession>().waitingSince;
    if (waiting.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final stores = waiting.keys.toList()..sort();
    return Material(
      key: const Key('tsm-waiting-save'),
      color: scheme.tertiaryContainer,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: TomSecretsSpacing.m,
          vertical: TomSecretsSpacing.s,
        ),
        child: Row(
          children: [
            Icon(
              Icons.cloud_upload_outlined,
              color: scheme.onTertiaryContainer,
            ),
            SizedBox(width: TomSecretsSpacing.m),
            Expanded(
              child: TomText(
                tomId: 'waitingSave.waitingText',
                params: {
                  'stores': [
                    for (final s in stores)
                      {'name': s, 'since': _clock(waiting[s]!)},
                  ],
                },
                style: TextStyle(color: scheme.onTertiaryContainer),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
