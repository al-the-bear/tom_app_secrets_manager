// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The relay's readiness (`GET /ready`) on `tom_core_server`'s
/// `healthcheck`: the framework's checks (every data source answering
/// `SELECT 1`, the migrations of this process) and the relay's own: its
/// storage directory writable, the store's object bucket reachable, and the
/// store's last backup. `GET /health` stays the framework's liveness (the
/// process runs).
library;

import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:tom_core_server/tom_core_server.dart';

import 'relay_state.dart';

/// The relay's readiness analyzer.
final class TomSecretsRelayReadiness extends TomHealthAnalyzer {
  /// The readiness of the relay [state], the framework's checks from
  /// [framework].
  TomSecretsRelayReadiness(
    this.state, {
    TomFrameworkReadinessAnalyzer? framework,
    this.timeout = const Duration(seconds: 2),
  }) : framework = framework ?? TomFrameworkReadinessAnalyzer();

  /// The running relay.
  final TomSecretsRelayState state;

  /// The framework's checks, asked first.
  final TomFrameworkReadinessAnalyzer framework;

  /// How long one of the relay's own checks may take.
  final Duration timeout;

  @override
  Future<TomHealthStatus> analyzeHealth(TomHealthCheck check) async {
    final checks = await this.checks(check);
    final passed = checks.every((c) => c.passed);
    final body = [passed ? 'ready' : 'not ready', ...checks].join('\n');
    return passed
        ? TomHealthStatus.healthy(body)
        : TomHealthStatus.unhealthy(body);
  }

  /// Every check, the framework's first.
  Future<List<TomReadinessCheck>> checks([TomHealthCheck? check]) async => [
    ...await framework.checks(check),
    _storage(),
    ...await _objectStorage(),
    _backup(),
  ];

  /// The storage directory takes a file (the mailbox, the blocks of a relay
  /// without the store, the store's keys and realms are kept there).
  TomReadinessCheck _storage() {
    final dir = state.config.storageDirectory;
    final subject = 'storage $dir';
    final probe = File(
      p.join(dir, '.ready-${Random().nextInt(1 << 32).toRadixString(16)}'),
    );
    try {
      probe.writeAsStringSync('ready', flush: true);
      probe.deleteSync();
      return TomReadinessCheck(subject, passed: true, detail: 'ok');
    } on FileSystemException catch (e) {
      return TomReadinessCheck(
        subject,
        passed: false,
        detail: 'not writable: ${e.osError?.message ?? e.message}',
      );
    }
  }

  /// The store's bucket answers, when it has one.
  Future<List<TomReadinessCheck>> _objectStorage() async {
    final bucket = state.store?.objectStore;
    if (bucket == null) return const [];
    final subject = 'object storage ${bucket.bucket}';
    try {
      await bucket.checkBucket().timeout(timeout);
      return [TomReadinessCheck(subject, passed: true, detail: 'ok')];
    } on Object catch (e) {
      return [TomReadinessCheck(subject, passed: false, detail: '$e')];
    }
  }

  /// The store's last backup: sealed backups written by the server
  /// (protocol.md 6.25) are not built, so there is none to report; the
  /// check says so and does not hold the server back.
  TomReadinessCheck _backup() => TomReadinessCheck(
    'backup',
    passed: true,
    detail: state.store == null
        ? 'no store'
        : 'none written by the server (protocol.md 6.25); back the storage '
              'directory and the database up',
  );
}
