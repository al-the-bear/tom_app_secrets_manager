// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The texts every test of this package runs with (tsm_i18n2): the package's
/// English file installed under the package name and under `ui`, the app's
/// mount; read through Tom Core as the widgets will.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/texts.dart';

void main() {
  test('installed for every test, under the package name and under ui', () {
    expect(TomTextResourceProvider.isAppResourceProviderInstalled, isTrue);
    final texts = TomTextResourceProvider.getAppResources();
    expect(texts.getText('tom_secrets_ui.common.okButton.label'), 'OK');
    expect(texts.getText('ui.common.cancelButton.label'), 'Cancel');
  });

  test('a component constructed in tomSecretsUiScope reads under ui', () {
    final texts = tomSecretsUiScope.runInScope(TomTexts.new);
    expect(texts.text('common.saveButton.label'), 'Save');
  });

  test('a missing text shows its path', () {
    expect(
      TomTextResourceProvider.getAppResources().getText(
        'ui.common.noButton.label',
      ),
      'ui.common.noButton.label',
    );
  });

  test('mountedTexts nests a scope path', () {
    expect(
      mountedTexts(at: ['a.b'])['a']['b']['common']['okButton']['label'],
      'OK',
    );
  });
}
