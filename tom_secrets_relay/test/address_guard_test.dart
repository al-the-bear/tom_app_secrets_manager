// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The relay's address filters, denial-of-service rules and blocks on
// tom_core_server's rate limiting (tomSecretsRelayRateLimits), checked as
// the server's middlewares check them: the filters and blocks first, then
// the rules counting the request.

import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

/// A request's peer, as `shelf_io` hands it over.
final class _Peer implements HttpConnectionInfo {
  _Peer(String address) : remoteAddress = InternetAddress(address);

  @override
  final InternetAddress remoteAddress;

  @override
  int get localPort => 47910;

  @override
  int get remotePort => 40000;
}

Request _request(String address, {String path = '/v1/pair'}) => Request(
  'POST',
  Uri.parse('http://relay.example$path'),
  context: {'shelf.io.connection_info': _Peer(address)},
);

enum _Verdict { serve, refuse, ignore }

void main() {
  late DateTime now;
  late TomMemoryAddressBlockStore store;
  setUp(() {
    now = DateTime.utc(2026, 11, 23, 12);
    store = TomMemoryAddressBlockStore();
  });

  TomRateLimits limits([
    TomSecretsRelayConfig config = const TomSecretsRelayConfig(),
  ]) => tomSecretsRelayRateLimits(config, blockStore: store, clock: () => now);

  /// What the server answers a request from [address]: refused by the
  /// filters, ignored while blocked or when this request got it blocked,
  /// else served.
  Future<_Verdict> check(
    TomRateLimits l,
    String address, {
    String path = '/v1/pair',
  }) async {
    final filters = l.addressFilters;
    if (filters != null && filters.refusalOf(address) != null) {
      return _Verdict.refuse;
    }
    if (await l.blocks!.blockedUntil(address) != null) return _Verdict.ignore;
    final (decision, _) = await l.check(_request(address, path: path));
    if (decision != null && !decision.allowed) return _Verdict.ignore;
    return _Verdict.serve;
  }

  group('the address filters', () {
    test('deny refuses, allow serves only its ranges, deny first', () async {
      final l = limits(
        const TomSecretsRelayConfig(
          deny: ['10.9.0.0/16'],
          allow: ['10.0.0.0/8', 'fd00::/8'],
        ),
      );
      expect(await check(l, '10.1.1.1'), _Verdict.serve);
      expect(await check(l, 'fd00::5'), _Verdict.serve);
      expect(await check(l, '::ffff:10.1.2.3'), _Verdict.serve);
      expect(await check(l, '10.9.1.1'), _Verdict.refuse);
      expect(await check(l, '192.168.1.1'), _Verdict.refuse);
    });

    test('without allow ranges every address not denied is served', () async {
      final l = limits(const TomSecretsRelayConfig(deny: ['203.0.113.0/24']));
      expect(await check(l, '198.51.100.7'), _Verdict.serve);
      expect(await check(l, '203.0.113.9'), _Verdict.refuse);
    });

    test('no ranges: no filters', () {
      expect(limits().addressFilters, isNull);
    });

    test('a range that is no CIDR stops the start', () {
      expect(
        () => limits(const TomSecretsRelayConfig(deny: ['10.0.0.0/33'])),
        throwsA(isA<TomAddressRangeException>()),
      );
    });
  });

  group('the denial-of-service protection', () {
    test('an eleventh request in one second blocks the address', () async {
      final l = limits();
      for (var i = 0; i < 10; i++) {
        expect(await check(l, '198.51.100.1'), _Verdict.serve);
      }
      expect(await check(l, '198.51.100.1'), _Verdict.ignore);
      expect(
        await l.blocks!.blockedUntil('198.51.100.1'),
        now.add(const Duration(hours: 24)),
      );
      // Another address is not affected.
      expect(await check(l, '198.51.100.2'), _Verdict.serve);
    });

    test('/health and /ready are not counted', () async {
      final l = limits();
      for (var i = 0; i < 30; i++) {
        expect(await check(l, '198.51.100.9', path: '/health'), _Verdict.serve);
      }
      expect(await check(l, '198.51.100.9'), _Verdict.serve);
    });

    // The three limits are checked together on sliding windows, so at a
    // steady pace the second's limit trips first; each limit is shown alone
    // with the others raised.
    test('121 requests in a minute block the address', () async {
      final l = limits(const TomSecretsRelayConfig(requestsPerSecond: 1000));
      for (var i = 0; i < 120; i++) {
        expect(await check(l, '198.51.100.3'), _Verdict.serve);
        now = now.add(const Duration(milliseconds: 100));
      }
      expect(await check(l, '198.51.100.3'), _Verdict.ignore);
    });

    test('2,001 requests in a day block the address', () async {
      final l = limits(
        const TomSecretsRelayConfig(
          requestsPerSecond: 1000,
          requestsPerMinute: 1000,
        ),
      );
      var verdict = _Verdict.serve;
      var n = 0;
      while (verdict == _Verdict.serve && n < 2500) {
        verdict = await check(l, '198.51.100.4');
        now = now.add(const Duration(seconds: 1));
        n++;
      }
      expect(verdict, _Verdict.ignore);
      expect(n, 2001);
    });

    test('blocks escalate: 24 h, 48 h, a week, then doubling', () async {
      final l = limits();
      Future<Duration> blockOnce() async {
        while (await check(l, '198.51.100.5') == _Verdict.serve) {}
        final until = (await l.blocks!.blockedUntil('198.51.100.5'))!;
        final length = until.difference(now);
        now = until.add(const Duration(seconds: 2));
        return length;
      }

      expect(await blockOnce(), const Duration(hours: 24));
      expect(await blockOnce(), const Duration(hours: 48));
      expect(await blockOnce(), const Duration(days: 7));
      expect(await blockOnce(), const Duration(days: 14));
      final record = (await l.blocks!.list()).singleWhere(
        (b) => b.address == '198.51.100.5',
      );
      expect(record.count, 4);
    });

    test('the configured block hours are the policy', () async {
      final l = limits(
        const TomSecretsRelayConfig(
          blockDurations: [Duration(hours: 1), Duration(hours: 5)],
          blockMemory: Duration(days: 10),
        ),
      );
      expect(l.blocks!.policy.durations, const [
        Duration(hours: 1),
        Duration(hours: 5),
      ]);
      expect(l.blocks!.policy.memory, const Duration(days: 10));
    });

    test('a blocked address is ignored until the block ends', () async {
      final l = limits();
      while (await check(l, '198.51.100.6') == _Verdict.serve) {}
      now = now.add(const Duration(hours: 23));
      expect(await check(l, '198.51.100.6'), _Verdict.ignore);
      now = now.add(const Duration(hours: 2));
      expect(await check(l, '198.51.100.6'), _Verdict.serve);
    });

    test('a block older than the remembered time counts from one', () async {
      final l = limits();
      while (await check(l, '198.51.100.8') == _Verdict.serve) {}
      now = now.add(const Duration(days: 91));
      await l.blocks!.expire();
      while (await check(l, '198.51.100.8') == _Verdict.serve) {}
      expect(
        await l.blocks!.blockedUntil('198.51.100.8'),
        now.add(const Duration(hours: 24)),
      );
    });
  });

  group('the block list of an older relay', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('relay_blocks_migrate');
    });
    tearDown(() => dir.delete(recursive: true));

    test('is taken in once and kept as blocks.json.migrated', () async {
      final file = File('${dir.path}/blocks.json')
        ..writeAsStringSync(
          jsonEncode({
            '198.51.100.20': {
              'count': 2,
              'until': '2026-11-25T12:00:00.000Z',
              'last': '2026-11-23T12:00:00.000Z',
            },
            'not an address': {
              'count': 1,
              'until': '2026-11-25T12:00:00.000Z',
              'last': '2026-11-23T12:00:00.000Z',
            },
          }),
        );
      expect(await tomSecretsRelayMigrateBlockFile(file, store), 1);
      expect(file.existsSync(), isFalse);
      expect(File('${file.path}.migrated').existsSync(), isTrue);
      final l = limits();
      expect(
        await l.blocks!.blockedUntil('198.51.100.20'),
        DateTime.utc(2026, 11, 25, 12),
      );
      // The next block of that address is its third: a week.
      now = DateTime.utc(2026, 11, 26);
      while (await check(l, '198.51.100.20') == _Verdict.serve) {}
      expect(
        await l.blocks!.blockedUntil('198.51.100.20'),
        now.add(const Duration(days: 7)),
      );
      expect(await tomSecretsRelayMigrateBlockFile(file, store), 0);
    });
  });
}
