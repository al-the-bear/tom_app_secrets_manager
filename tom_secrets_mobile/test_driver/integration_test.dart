// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The host side of `integration_test/baseline_test.dart`: writes each
/// screenshot the app takes as `<TSM_BASELINE_OUT>/<name>.png` (default
/// `build/simulator_baseline`).
library;

import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() async {
  final out =
      Platform.environment['TSM_BASELINE_OUT'] ?? 'build/simulator_baseline';
  await integrationDriver(
    onScreenshot: (name, bytes, [args]) async {
      File('$out/$name.png')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      return true;
    },
  );
}
