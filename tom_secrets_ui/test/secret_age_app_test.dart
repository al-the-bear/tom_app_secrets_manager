// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The maximum age of system secrets in the session (tsm_vuln28): the ages
/// over the open system vaults, the vault's maximum set from its menu and
/// written to its metadata entry, the device setting read at the load and
/// shortening every age, and an entry's age for the editor. Demo data only.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 50));

void main() {
  late FakeService service;
  late TomSecretsServiceConnection connection;
  late TomSecretsSession session;

  setUp(() async {
    final demo = await systemStores();
    service = FakeService(demo.stores, unserved: [demo.staging]);
    connection = TomSecretsServiceConnection(FakeHost(service));
    session = TomSecretsSession(connection, TomSecretsMemoryPreferences());
    await connection.connect();
    await connection.unlock(demoPassword);
    await settle();
    while (session.loading) {
      await settle();
    }
  });

  tearDown(() {
    session.dispose();
    connection.dispose();
  });

  Map<String, int> days() => {
    for (final a in session.secretAges) a.reference: a.maxAgeDays,
  };

  test('every system vault\'s secret: 365 days by default', () {
    expect(days(), isNotEmpty);
    expect(days().keys, contains('primary/Api/Stripe'));
    expect(days().keys, contains('prod/Stripe'));
    expect(days().values.toSet(), {tomSecretsDefaultMaxAgeDays});
    final now = DateTime.now().toUtc();
    expect(session.secretAges.any((a) => a.remindedAt(now)), isFalse);
  });

  test('the vault\'s maximum age is written to its metadata entry and '
      'reminds from 30 days before', () async {
    expect(session.maxAgeDaysOf('prod'), isNull);
    await session.setVaultMaxAgeDays('prod', 20);
    expect(session.maxAgeDaysOf('prod'), 20);
    expect(service.saves, isNotEmpty);
    final prod = [
      for (final a in session.secretAges)
        if (a.store == 'prod') a,
    ];
    expect(prod.map((a) => a.maxAgeDays).toSet(), {20});
    final report = tomSecretsHealthReport(
      const [],
      now: DateTime.now().toUtc(),
      ages: session.secretAges,
    );
    expect(
      report.of(TomSecretsHealthIssue.maxAge).map((f) => f.store).toSet(),
      {'prod'},
    );
    await session.setVaultMaxAgeDays('prod', null);
    expect(session.maxAgeDaysOf('prod'), isNull);
  });

  test(
    'the device setting shortens every age, read again on request',
    () async {
      final before = session.ageRevision;
      service.device = {...service.device, 'secretMaxAgeDays': 10};
      await session.refreshAgeSettings();
      expect(session.ageRevision, before + 1);
      expect(days().values.toSet(), {10});
      final stripe = session.index.firstWhere(
        (v) => v.title == 'Stripe' && v.ref.store == 'prod',
      );
      expect(session.secretAgeOf(stripe.ref)?.maxAgeDays, 10);
      // Unchanged settings change nothing.
      await session.refreshAgeSettings();
      expect(session.ageRevision, before + 1);
    },
  );
}
