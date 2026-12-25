// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The camera's QR reader (part-mobile): `mobile_scanner` (BSD-3) over
/// Apple's AVFoundation on iOS and Google's ML Kit barcode model on Android,
/// bundled into the APK so no Play services are needed (tsm_b_mobile1,
/// decision (a); ML Kit is closed source, named in THIRD_PARTY.md). It reads
/// the desktop's pairing code and a TOTP secret's code; the camera
/// permission is asked the first time it opens. Its texts are the phone's
/// (`scanner.*`), read under the scope the scanner was constructed in.
library;

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:tom_flutter_ui/tom_flutter_ui.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show TomSecretsSpacing, TomSecretsCodeScanner;

/// [TomSecretsCodeScanner] over `mobile_scanner`: a full-screen camera page
/// that closes on the first QR code it reads.
final class TomSecretsMobileCodeScanner implements TomSecretsCodeScanner {
  /// The scanner; its page reads its texts under the scope it is
  /// constructed in (the phone package's mount).
  TomSecretsMobileCodeScanner() : _scope = TomScope.current;

  final TomScope _scope;

  /// [title] is the caller's text, shown as it is.
  @override
  Future<String?> scan(BuildContext context, {required String title}) =>
      Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => _scope.runInScope(() => _ScanPage(title: title)),
        ),
      );
}

class _ScanPage extends TomStatefulWidget {
  _ScanPage({required this.title});

  final String title;

  @override
  State<_ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends TomState<_ScanPage> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _detected(BarcodeCapture capture) {
    if (_done) return;
    for (final b in capture.barcodes) {
      final value = b.rawValue;
      if (value != null && value.isNotEmpty) {
        _done = true;
        Navigator.of(context).pop(value);
        return;
      }
    }
  }

  @override
  Widget buildContent(BuildContext context) => Scaffold(
    // The caller's title, a text it resolved (data here).
    appBar: AppBar(title: Text(widget.title)),
    body: MobileScanner(
      key: const Key('tsm-mobile-camera'),
      controller: _controller,
      onDetect: _detected,
      // Built by the scanner later: in the page's scope.
      errorBuilder: (context, error) => widget.constructionScope.runInScope(
        () => Center(
          child: Padding(
            padding: EdgeInsets.all(TomSecretsSpacing.xl),
            child: error.errorCode == MobileScannerErrorCode.permissionDenied
                ? TomText(
                    tomId: 'scanner.camera.notAllowedText',
                    textAlign: TextAlign.center,
                  )
                : TomText(
                    tomId: 'scanner.camera.unavailableText',
                    // What the plugin says (data).
                    params: {
                      'reason':
                          error.errorDetails?.message ?? error.errorCode.name,
                    },
                    textAlign: TextAlign.center,
                  ),
          ),
        ),
      ),
    ),
  );
}
