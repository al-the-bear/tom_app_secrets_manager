// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Texts and icons the shared screens show differently on a phone
/// (`TomSecretsHost.handheld`), and the messages that name no raw code or
/// place the user already is.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

void main() {
  test('"Remember the master password": a machine on the desktop, a device '
      'on a phone', () {
    String warning(String label, {bool handheld = false}) => inPackage(
      () => TomTexts().text(
        'gate.unlock.rememberWarningText.label',
        params: {'label': label, 'handheld': handheld, 'gateOnly': false},
      ),
    );
    final desktop = warning('Touch ID');
    expect(desktop, contains('On this machine only; Touch ID also opens'));
    final phone = warning('Face ID', handheld: true);
    expect(phone, contains('On this device only; Face ID also opens'));
    expect(phone, isNot(contains('machine')));
    expect(phone, contains('you may forget it'));
  });

  test('the OS unlock\'s icon: a face for Face ID, else the fingerprint', () {
    expect(tomSecretsOsUnlockIcon('Face ID'), Icons.face_unlock_outlined);
    for (final label in const ['Touch ID', 'Fingerprint', 'Windows Hello']) {
      expect(tomSecretsOsUnlockIcon(label), Icons.fingerprint_rounded);
    }
  });

  test('the memory guard\'s refusal is its own message, without the code', () {
    const message =
        'The vault team needs 256 MiB to open, more than this device '
        'gives: lower its Argon2 memory in the desktop app.';
    expect(
      inPackage(
        () => tomSecretsText(
          tomSecretsDescribeAdminError(
            TomSecretsAdminException(
              'unavailable',
              message,
              details: const {'reason': 'kdf_memory'},
            ),
          ),
        ),
      ),
      message,
    );
  });

  test('a breach run: the notification points to Health, the Health screen '
      'itself does not', () {
    final found = TomSecretsBreachRun(
      checked: 12,
      breached: 2,
      full: true,
      at: DateTime.utc(2026, 11, 30),
    );
    String text(TomSecretsTextRef ref) => inPackage(() => tomSecretsText(ref));
    expect(text(found.body), endsWith('Open Health to change them.'));
    expect(
      text(found.summary),
      'All 12 passwords checked: 2 appear in known breaches.',
    );
    final clean = TomSecretsBreachRun(
      checked: 1,
      breached: 0,
      full: false,
      at: DateTime.utc(2026, 11, 30),
    );
    expect(text(clean.body), text(clean.summary));
    expect(text(clean.summary), isNot(contains('Health')));
  });
}
