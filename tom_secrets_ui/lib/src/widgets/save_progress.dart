// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// How far a large save has been sent (a vault with attachments, over
/// 1 MiB): a bar and the megabytes, then "writing" while the service checks
/// and writes the file. Nothing for a save that is sent at once.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../state/session_state.dart';
import '../state/text_ref.dart';
import 'actions.dart' show tomSecretsInScopeOf;
import 'style.dart' show TomSecretsSpacing;

/// [bytes] as megabytes with one decimal, as the progress line says them.
String tomSecretsMegabytes(int bytes) =>
    (bytes / (1024 * 1024)).toStringAsFixed(1);

/// The line a save's [progress] reads as.
TomSecretsTextRef tomSecretsSaveProgressText(TomSecretsSaveProgress progress) =>
    progress.isSent
    ? tomSecretsRef(
        'saving.writingMessage',
        params: {
          'store': progress.store,
          'total': tomSecretsMegabytes(progress.total),
        },
      )
    : tomSecretsRef(
        'saving.sendingMessage',
        params: {
          'store': progress.store,
          'sent': tomSecretsMegabytes(progress.sent),
          'total': tomSecretsMegabytes(progress.total),
        },
      );

/// The progress of the session's save, while one over 1 MiB is on its way;
/// an empty box otherwise.
class TomSecretsSaveProgressLine extends StatelessWidget {
  /// The line.
  const TomSecretsSaveProgressLine({super.key});

  @override
  Widget build(BuildContext context) {
    final progress = context.select<TomSecretsSession, TomSecretsSaveProgress?>(
      (s) => s.saveProgress,
    );
    return progress == null
        ? const SizedBox.shrink()
        // Constructed in the scope of the screen above it, so it reads
        // that screen's texts.
        : tomSecretsInScopeOf(
            context,
            () => TomSecretsSaveProgressBar(progress: progress),
          );
  }
}

/// The bar and the line of one save's [progress], its line read under the
/// scope it is constructed in.
class TomSecretsSaveProgressBar extends TomStatelessWidget {
  /// The bar of [progress].
  TomSecretsSaveProgressBar({required this.progress, super.key});

  /// How far the save was sent.
  final TomSecretsSaveProgress progress;

  @override
  Widget buildContent(BuildContext context) {
    return Padding(
      key: const Key('tsm-save-progress'),
      padding: EdgeInsets.only(
        top: TomSecretsSpacing.s,
        bottom: TomSecretsSpacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          LinearProgressIndicator(
            // Sent: the service's part has no measure of its own.
            value: progress.isSent ? null : progress.sent / progress.total,
          ),
          SizedBox(height: TomSecretsSpacing.xs),
          Text(
            tomSecretsText(tomSecretsSaveProgressText(progress)),
            key: const Key('tsm-save-progress-text'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
