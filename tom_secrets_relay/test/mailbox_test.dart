// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'package:shelf/shelf.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:tom_core_relay/tom_core_relay.dart'
    show TomRelayMailbox, TomRelayProofs, TomRelayRefused, tomRelaySender;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_age/tom_secrets_age.dart';
import 'package:tom_secrets_relay/tom_secrets_relay.dart';

Matcher _refused(int status) =>
    throwsA(isA<TomRelayRefused>().having((e) => e.status, 'status', status));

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

void main() {
  late DateTime now;
  late Directory dir;
  late TomRelayMailbox mailbox;
  final r = 'a' * 52;

  setUp(() async {
    now = DateTime.utc(2026, 11, 23, 12);
    dir = await Directory.systemTemp.createTemp('relay_mailbox');
    mailbox = TomRelayMailbox(
      TomDirectoryBlobStore(dir),
      const TomSecretsRelayConfig(
        itemsPerRecipient: 3,
        bytesPerRecipient: 10,
      ).toRelayConfig(),
      clock: () => now,
      isRecipient: tomSecretsRelayIsRecipient,
    );
  });
  tearDown(() => dir.delete(recursive: true));

  Uint8List bytes(int n) => Uint8List.fromList(List.filled(n, 7));

  group('the mailbox', () {
    test('put, list, fetch, delete', () async {
      final expires = now.add(const Duration(days: 30));
      await mailbox.put(r, 'one', bytes(3), expires, sender: 'token:team');
      final items = await mailbox.list(r);
      expect(items.single.id, 'one');
      expect(items.single.size, 3);
      expect(items.single.received, now);
      expect(items.single.expires, expires);
      expect(await mailbox.fetch(r, 'one'), bytes(3));
      expect(await mailbox.delete(r, 'one'), isTrue);
      expect(await mailbox.delete(r, 'one'), isFalse);
      expect(await mailbox.list(r), isEmpty);
      expect(await mailbox.fetch(r, 'one'), isNull);
    });

    test('an existing item id is refused', () async {
      await mailbox.put(
        r,
        'one',
        bytes(1),
        now.add(const Duration(days: 1)),
        sender: 'token:team',
      );
      await expectLater(
        mailbox.put(
          r,
          'one',
          bytes(1),
          now.add(const Duration(days: 1)),
          sender: 'token:team',
        ),
        _refused(409),
      );
    });

    test('at most 30 days, never in the past', () async {
      expect(
        () => mailbox.put(
          r,
          'x',
          bytes(1),
          now.add(const Duration(days: 31)),
          sender: 'token:team',
        ),
        _refused(400),
      );
      expect(
        () => mailbox.put(
          r,
          'x',
          bytes(1),
          now.subtract(const Duration(seconds: 1)),
          sender: 'token:team',
        ),
        _refused(400),
      );
    });

    test('1 MB per item', () {
      final m = TomRelayMailbox(
        TomDirectoryBlobStore(dir),
        const TomSecretsRelayConfig().toRelayConfig(),
        clock: () => now,
        isRecipient: tomSecretsRelayIsRecipient,
      );
      expect(
        () => m.put(
          r,
          'x',
          bytes(1024 * 1024 + 1),
          now.add(const Duration(days: 1)),
          sender: 'token:team',
        ),
        _refused(413),
      );
    });

    test('the items and bytes per recipient', () async {
      final e = now.add(const Duration(days: 1));
      await mailbox.put(r, 'a', bytes(4), e, sender: 'token:team');
      await mailbox.put(r, 'b', bytes(4), e, sender: 'token:team');
      // 4 + 4 + 4 > 10 bytes.
      await expectLater(
        mailbox.put(r, 'c', bytes(4), e, sender: 'token:team'),
        _refused(429),
      );
      await mailbox.put(r, 'c', bytes(1), e, sender: 'token:team');
      // Three items.
      await expectLater(
        mailbox.put(r, 'd', bytes(1), e, sender: 'token:team'),
        _refused(429),
      );
      // Another recipient has its own.
      await mailbox.put('b' * 52, 'd', bytes(1), e, sender: 'token:team');
    });

    test('one sender fills no mailbox: items and bytes per sender', () async {
      final m = TomRelayMailbox(
        TomDirectoryBlobStore(dir),
        const TomSecretsRelayConfig(
          itemsPerRecipient: 10,
          bytesPerRecipient: 100,
          itemsPerSender: 2,
          bytesPerSender: 6,
        ).toRelayConfig(),
        clock: () => now,
        isRecipient: tomSecretsRelayIsRecipient,
      );
      final e = now.add(const Duration(days: 1));
      final flooder = tomRelaySender(address: '203.0.113.9');
      await m.put(r, 'f1', bytes(1), e, sender: flooder);
      await m.put(r, 'f2', bytes(1), e, sender: flooder);
      // Two items from that sender: its third is refused ...
      await expectLater(
        m.put(r, 'f3', bytes(1), e, sender: flooder),
        _refused(429),
      );
      // ... while another sender's share still gets in.
      await m.put(r, 's1', bytes(5), e, sender: 'token:team');
      // 5 + 2 > 6 bytes from one sender.
      await expectLater(
        m.put(r, 's2', bytes(2), e, sender: 'token:team'),
        _refused(429),
      );
      // Its item deleted, the sender has room again.
      expect(await m.delete(r, 'f1'), isTrue);
      await m.put(r, 'f3', bytes(1), e, sender: flooder);
      // The listing does not tell the recipient who sent what.
      expect(
        (await m.list(r)).map((i) => i.toJson().containsKey('sender')),
        everyElement(isFalse),
      );
    });

    test('a sender is its token\'s name, else a hash of its address', () {
      expect(
        tomRelaySender(token: 'team', address: '203.0.113.9'),
        'token:team',
      );
      final a = tomRelaySender(address: '203.0.113.9');
      expect(a, startsWith('address:'));
      expect(a, isNot(contains('203.0.113.9')));
      expect(tomRelaySender(address: '203.0.113.10'), isNot(a));
    });

    test('the expiry job deletes expired items', () async {
      await mailbox.put(
        r,
        'short',
        bytes(1),
        now.add(const Duration(hours: 1)),
        sender: 'token:team',
      );
      await mailbox.put(
        r,
        'long',
        bytes(1),
        now.add(const Duration(days: 2)),
        sender: 'token:team',
      );
      now = now.add(const Duration(hours: 2));
      expect((await mailbox.list(r)).map((i) => i.id), ['long']);
      expect(await mailbox.expire(), 1);
      now = now.add(const Duration(days: 3));
      expect(await mailbox.expire(), 1);
      expect(await mailbox.list(r), isEmpty);
    });

    test('ids are checked', () {
      expect(() => mailbox.list('X' * 52), _refused(400));
      expect(
        () => mailbox.put(
          r,
          '../x',
          bytes(1),
          now.add(const Duration(days: 1)),
          sender: 'token:team',
        ),
        _refused(400),
      );
      expect(() => mailbox.fetch(r, '.hidden'), _refused(400));
    });
  });

  group('the recipient\'s proof', () {
    late TomSecretsMemberKey key;
    late TomRelayProofs proofs;
    setUpAll(() async => key = await TomSecretsMemberKey.generate());
    tearDownAll(() => key.dispose());
    setUp(
      () => proofs = TomRelayProofs(
        const TomSecretsRelayConfig().toRelayConfig(),
        proof: const TomSecretsAgeRecipientProof(),
        isRecipient: tomSecretsRelayIsRecipient,
        clock: () => now,
      ),
    );

    Future<String> challenge({String relay = 'relay.example'}) async {
      final id = key.recipient.fingerprint;
      final file = await proofs.challenge(
        id,
        key.recipient.encoded,
        relay: relay,
      );
      return utf8.decode(
        await tomSecretsAgeDecrypt(file, [TomSecretsAgeHybridIdentity(key)]),
      );
    }

    String tokenOf(String text) => text.split(' ').last;

    test('the text names the relay and the mailbox', () async {
      final text = await challenge(relay: 'relay.example:8443');
      final words = text.split(' ');
      expect(words, hasLength(4));
      expect(words[0], tomSecretsRelayProofVersion);
      expect(words[1], 'relay.example:8443');
      expect(words[2], key.recipient.fingerprint);
      expect(
        text,
        tomSecretsRelayProofText(
          'relay.example:8443',
          key.recipient.fingerprint,
          words[3],
        ),
      );
    });

    test('only the key holder reads the token, valid 5 minutes', () async {
      final id = key.recipient.fingerprint;
      expect(proofs.verify(id, tokenOf(await challenge())), isTrue);
      expect(proofs.verify('b' * 52, tokenOf(await challenge())), isFalse);
      expect(proofs.verify(id, 'guessed'), isFalse);
      final late = tokenOf(await challenge());
      now = now.add(const Duration(minutes: 5, seconds: 1));
      expect(proofs.verify(id, late), isFalse);
    });

    test('a token is good for one request', () async {
      final id = key.recipient.fingerprint;
      final token = tokenOf(await challenge());
      expect(proofs.verify(id, token), isTrue);
      expect(proofs.verify(id, token), isFalse);
      // Sent with the wrong mailbox, it is used up all the same.
      final other = tokenOf(await challenge());
      expect(proofs.verify('b' * 52, other), isFalse);
      expect(proofs.verify(id, other), isFalse);
    });

    test('a recipient that does not hash to the id is refused', () async {
      await expectLater(
        proofs.challenge(
          'a' * 52,
          key.recipient.encoded,
          relay: 'relay.example',
        ),
        _refused(400),
      );
      await expectLater(
        proofs.challenge(
          key.recipient.fingerprint,
          'age1nothing',
          relay: 'relay.example',
        ),
        _refused(400),
      );
    });

    test('the challenges are counted per caller, not per recipient: a '
        'stranger does not lock a member out', () async {
      // The server's rate-limit rule proofChallenges (tomSecretsRelayLimits),
      // which the rate-limit middleware applies before the challenge.
      final limit = tomSecretsRelayLimits(
        const TomSecretsRelayConfig(challengesPerHour: 5),
      ).singleWhere((l) => l.rule.name == 'proofChallenges');
      final limits = TomRateLimits(
        rules: [limit.rule],
        limiter: TomMemoryRateLimiter(clock: () => now),
      );
      final path = '/v1/mailbox/${key.recipient.fingerprint}/challenge';
      Future<bool> allowed(String caller) async {
        final (decision, _) = await limits.check(
          Request(
            'POST',
            Uri.parse('http://relay.example$path'),
            context: {'shelf.io.connection_info': _Peer(caller)},
          ),
        );
        return decision?.allowed ?? true;
      }

      for (var i = 0; i < 5; i++) {
        expect(await allowed('203.0.113.66'), isTrue);
      }
      expect(await allowed('203.0.113.66'), isFalse);
      expect(limit.rule.blocks, isFalse);
      expect(
        limit.message(Request('POST', Uri.parse('http://relay.example$path'))),
        'at most 5 challenges per address per hour',
      );
      // The member, from its own address, still gets its challenge.
      expect(await allowed('198.51.100.7'), isTrue);
      expect(
        proofs.verify(key.recipient.fingerprint, tokenOf(await challenge())),
        isTrue,
      );
      // A sliding window: free again once both hours have passed.
      now = now.add(const Duration(hours: 2));
      expect(await allowed('203.0.113.66'), isTrue);
    });
  });
}
