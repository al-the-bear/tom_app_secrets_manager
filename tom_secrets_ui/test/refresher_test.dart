// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The refresher against the fake service: the Refresh action (the
/// service's `reload`) with the time of the last fetch and a failure kept,
/// and the check while the app is open, every interval while it is in front
/// and unlocked, off in the background or when the setting says so. Demo
/// data only.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';

Future<void> settle([int ms = 50]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

void main() {
  late FakeService service;
  late TomSecretsServiceConnection connection;
  late TomSecretsMemoryPreferences prefs;
  late TomSecretsRefresher refresher;
  var now = DateTime.utc(2026, 12, 8, 21, 30);

  setUp(() async {
    service = FakeService(await demoStores());
    connection = TomSecretsServiceConnection(FakeHost(service));
    prefs = TomSecretsMemoryPreferences();
    now = DateTime.utc(2026, 12, 8, 21, 30);
  });

  tearDown(() {
    refresher.dispose();
    connection.dispose();
  });

  TomSecretsRefresher make() =>
      refresher = TomSecretsRefresher(
        connection: connection,
        preferences: prefs,
        clock: () => now,
      );

  Future<void> unlocked() async {
    await connection.connect();
    await connection.unlock(demoPassword);
    await settle();
  }

  test('the interval: 30 seconds unless set; 0 turns the check off', () async {
    make();
    expect(refresher.interval, const Duration(seconds: 30));
    await refresher.setIntervalSeconds(15);
    expect(refresher.interval, const Duration(seconds: 15));
    expect(prefs.read(TomSecretsRefresher.intervalKey), '15');
    await refresher.setIntervalSeconds(0);
    expect(refresher.interval, isNull);
  });

  test('Refresh reloads every vault and keeps when; a failure is kept and '
      'never thrown; nothing is asked while locked', () async {
    make();
    await connection.connect();
    await refresher.refresh();
    expect(service.reloads, 0, reason: 'locked');
    await connection.unlock(demoPassword);
    await settle();
    await refresher.refresh();
    expect(service.reloads, 1);
    expect(refresher.problem, isNull);
    expect(refresher.lastFetch, isNotNull);
    expect(refresher.lastFetch!.isBefore(now), isFalse);
    service.failReloads = TomSecretsAdminException(
      'offline',
      'GitHub could not be reached',
    );
    await refresher.refresh();
    expect(service.reloads, 2);
    expect(refresher.problem, 'GitHub could not be reached');
    expect(refresher.refreshing, isFalse);
    service.failReloads = null;
    await refresher.refresh();
    expect(refresher.problem, isNull);
  });

  test('while open and in front the vaults are checked every interval; not '
      'in the background, not when off, not once locked', () async {
    await prefs.write(TomSecretsRefresher.intervalKey, '1');
    make();
    await unlocked();
    await settle(2300);
    expect(service.reloads, greaterThanOrEqualTo(2));

    refresher.foreground = false;
    final inBackground = service.reloads;
    await settle(1500);
    expect(service.reloads, inBackground);

    refresher.foreground = true;
    await settle(1300);
    expect(service.reloads, greaterThan(inBackground));

    await refresher.setIntervalSeconds(0);
    final off = service.reloads;
    await settle(1500);
    expect(service.reloads, off);

    await refresher.setIntervalSeconds(1);
    await connection.lock();
    await settle();
    final locked = service.reloads;
    await settle(1500);
    expect(service.reloads, locked);
  });
}
