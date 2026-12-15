// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The app's assembled resource files (tsm_i18n2):
/// `assets/resources/tom_secrets_mobile_en.json` and `tom_secrets_mobile_auth.json`, written by
/// `buildkit :tom-resources`, load and install as at start: the texts of
/// `ui` and `mobile` are there, and the all-full policy grades everything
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
    'the assembled files install; ui and mobile texts; everything full',
    () async {
      await tomSecretsInstallAppResources(
        'tom_secrets_mobile',
        read: (path) => File(path).readAsString(),
      );
      final texts = TomTextResourceProvider.getAppResources();
      expect(texts.getText('ui.common.okButton.label'), 'OK');
      expect(texts.getText('mobile.common.cancelButton.label'), 'Cancel');
      for (final path in [
        'ui.common.saveButton',
        'mobile.common.deleteButton',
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
