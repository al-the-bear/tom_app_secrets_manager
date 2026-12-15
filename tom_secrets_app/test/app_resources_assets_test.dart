// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's assembled resource files (tsm_i18n2):
/// `assets/resources/tom_secrets_app_en.json` and `tom_secrets_app_auth.json`, written by
/// `buildkit :tom-resources`, load and install as at start: the texts of
/// `ui` and `desktop` are there, and the all-full policy grades everything
/// `full`.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

void main() {
  tearDown(() {
    TomTextResourceProvider.clearAppResourceProvider();
    TomAuthorization.reset();
  });

  test(
    'the assembled files install; ui and desktop texts; everything full',
    () async {
      await tomSecretsInstallAppResources(
        'tom_secrets_app',
        read: (path) => File(path).readAsString(),
      );
      final texts = TomTextResourceProvider.getAppResources();
      expect(texts.getText('ui.common.okButton.label'), 'OK');
      expect(
        texts.getText('desktop.files.useKeyFileButton.label'),
        'Use as key file',
      );
      for (final path in [
        'ui.common.saveButton',
        'desktop.files.useKeyFileButton',
        'ui.vaults.notDeclaredButton',
      ]) {
        expect(
          TomAuthorization.resolveAuth(path),
          TomAuthState.full,
          reason: path,
        );
      }
    },
  );
}
