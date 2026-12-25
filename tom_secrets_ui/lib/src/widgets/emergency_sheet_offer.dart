// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The offer of the emergency sheet (BP-37): print it through the host's
/// print path or save it as a PDF, where the First run wizard creates a
/// vault and where a rotation changed a key.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';

import '../ports/desktop_ports.dart';
import '../state/emergency_sheet.dart';
import '../state/text_ref.dart' show tomSecretsId;
import 'actions.dart';
import 'selectable.dart' show TomSecretsErrorText;

/// What became of the sheet.
enum _Done { printed, saved }

/// "Print the emergency sheet…" and "Save it as a PDF…" for the sheet
/// [sheet] makes when asked (it reads the keys as they are then).
class TomSecretsEmergencySheetOffer extends TomStatefulWidget {
  /// The offer of [sheet].
  TomSecretsEmergencySheetOffer({required this.sheet, super.key});

  /// Makes the sheet.
  final Future<TomSecretsEmergencySheet> Function() sheet;

  @override
  State<TomSecretsEmergencySheetOffer> createState() => _OfferState();
}

class _OfferState extends TomState<TomSecretsEmergencySheetOffer> {
  late final _actions = TomSecretsActions(widget.constructionScope);
  bool _busy = false;
  _Done? _done;
  Object? _failure;

  Future<void> _run(
    Future<bool> Function(String name, Uint8List pdf) out,
    _Done done,
  ) async {
    setState(() {
      _busy = true;
      _failure = null;
    });
    try {
      // The sheet reads its texts under the scope it is made in: the
      // offer's (this callback runs outside any zone).
      final sheet = await widget.constructionScope.runInScope(widget.sheet);
      final pdf = await sheet.toPdf();
      if (await out(sheet.fileName, pdf) && mounted) {
        setState(() => _done = done);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _failure = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget buildContent(BuildContext context) {
    final host = context.read<TomSecretsHost>();
    final printer = host.printer;
    final files = host.files;
    final theme = Theme.of(context);
    return Column(
      key: const Key('tsm-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TomText(
          tomId: 'emergencySheetOffer.introText',
          style: theme.textTheme.bodySmall,
        ),
        Wrap(
          spacing: 8,
          children: [
            if (printer != null)
              TomOutlinedButton(
                tomId: 'emergencySheetOffer.printButton',
                key: const Key('tsm-sheet-print'),
                icon: const Icon(Icons.print_outlined),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'emergencySheetOffer.printButton',
                        () => _run(
                          (name, pdf) => printer.printPdf(name, pdf),
                          _Done.printed,
                        ),
                      ),
              ),
            if (files != null)
              TomOutlinedButton(
                tomId: 'emergencySheetOffer.saveButton',
                key: const Key('tsm-sheet-save'),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                onPressed: _busy
                    ? null
                    : _actions.trigger(
                        'emergencySheetOffer.saveButton',
                        () => _run(
                          (name, pdf) => files.save(name, pdf),
                          _Done.saved,
                        ),
                      ),
              ),
          ],
        ),
        if (_done case final done?)
          TomText(
            tomId: switch (done) {
              _Done.printed => tomSecretsId('emergencySheetOffer.printedText'),
              _Done.saved => tomSecretsId('emergencySheetOffer.savedText'),
            },
            key: const Key('tsm-sheet-done'),
          ),
        if (_failure case final failure?)
          TomSecretsErrorText(
            TomCtr.text(
              TomCtr.resolvePath(
                'emergencySheetOffer.failedMessage',
                widget.constructionScope,
              ),
              'text',
              {'error': '$failure'},
            ),
          ),
      ],
    );
  }
}
