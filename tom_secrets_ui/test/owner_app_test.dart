// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The Servers screen (protocol.md 6.18, 6.26) over a fake tsm
/// server with two owner keys and threshold 2: an owner key made and kept
/// in the keychain, its public key copied; a server looked up and pinned
/// once its words are the same; a new client proposed (it waits); a
/// proposal of the other owner read with what it does, who proposed it and
/// until when, signed here (applied), another declined (no longer told);
/// the clients, realms and invitations shown; a notification while the
/// window is hidden. The requests against a real server are
/// tom_secrets_relay's `owner_client_test.dart`. Demo keys only.
library;

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';

final class _Keychain implements TomSecretStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String handle) async => values[handle];

  @override
  Future<void> write(String handle, String secret) async =>
      values[handle] = secret;

  @override
  Future<void> delete(String handle) async => values.remove(handle);
}

final class _Notifier implements TomSecretsNotifier {
  final told = <(String, String)>[];

  @override
  Future<void> notify({
    required String title,
    required String body,
    void Function()? onClick,
    List<TomSecretsNotificationAction> actions = const [],
  }) async => told.add((title, body));
}

/// A tsm server's owner side with the owners `operator` (this device) and
/// `client`, threshold 2.
final class _Server implements TomSecretsOwnerApi {
  _Server(this.me);

  final String me;
  static const client = 'f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2f2';
  final clientRows = <Map<String, Object?>>[];
  final proposalList = <Map<String, Object?>>[];
  final sent = <Map<String, Object?>>[];
  final cosigned = <String>[];
  var _next = 0;

  TomSecretsServerOwners get owners => TomSecretsServerOwners([
    TomSecretsServerOwnerKey('operator', me),
    const TomSecretsServerOwnerKey('client', client),
  ], 2);

  Map<String, Object?> propose(Map<String, Object?> request, String by) {
    final p = {
      'id': 'p${_next++}',
      'body': jsonEncode(request),
      'request': request,
      'nonce': 'bm9uY2U=',
      'time': '2026-12-21T09:00:00Z',
      'signers': [by],
      'signerLabels': [by == me ? 'operator' : 'client'],
      'needed': 1,
      'threshold': 2,
      'proposedBy': by,
      'created': '2026-12-21T09:00:00Z',
      'expires': '2026-12-28T09:00:00Z',
    };
    proposalList.add(p);
    return p;
  }

  @override
  Future<
    ({
      TomSecretsServerOwners owners,
      List<TomSecretsWaitingOwnerRequest> proposals,
    })
  >
  proposals() async => (
    owners: owners,
    proposals: [
      for (final p in proposalList) TomSecretsWaitingOwnerRequest.fromJson(p)!,
    ],
  );

  @override
  Future<List<Map<String, Object?>>> clients() async => clientRows;

  @override
  Future<List<Map<String, Object?>>> realms() async => [
    {
      'client': 'acme',
      'realm': 'main',
      'storage': 'local',
      'vaults': 2,
      'bytes': 4096,
    },
  ];

  @override
  Future<List<Map<String, Object?>>> invitations() async => [
    {
      'invitation': 'inv1',
      'client': 'acme',
      'state': 'open',
      'expires': '2026-12-28T09:00:00Z',
    },
  ];

  @override
  Future<List<Map<String, Object?>>> backups() async => [
    {
      'file': 'tsm-backup-20261221T030000Z.tar',
      'size': 4096,
      'created': '2026-12-21T03:00:00Z',
      'sealed': false,
    },
  ];

  @override
  Future<TomSecretsOwnerResult> send(Map<String, Object?> request) async {
    sent.add(request);
    return TomSecretsOwnerResult.of({
      'op': 'owner.proposal',
      ...propose(request, me),
    });
  }

  @override
  Future<TomSecretsOwnerResult> cosign(
    TomSecretsWaitingOwnerRequest proposal,
  ) async {
    cosigned.add(proposal.id);
    proposalList.removeWhere((p) => p['id'] == proposal.id);
    final request = proposal.request;
    if (request['op'] == 'owner.client.create') {
      clientRows.add({
        'client': request['client'],
        'name': request['name'],
        'state': 'active',
        'realms': const [],
        'usage': {'bytes': 0},
      });
    }
    return TomSecretsOwnerResult.of({'op': 'owner.clientInfo'});
  }
}

void main() {
  late _Keychain keychain;
  late _Notifier notifier;
  late TomSecretsMemoryPreferences preferences;
  late TomSecretsOwnerConsole console;
  _Server? server;
  final identity = Uint8List.fromList(List.filled(1984, 7));

  setUp(() {
    keychain = _Keychain();
    notifier = _Notifier();
    preferences = TomSecretsMemoryPreferences();
    server = null;
    console = inPackage(
      () => TomSecretsOwnerConsole(
        keychain: () async => keychain,
        preferences: preferences,
        notifier: notifier,
        interval: const Duration(hours: 1),
        lookUp: (address) async => TomSecretsOwnerServerInfo(
          address: address,
          identity: identity,
          owners: const TomSecretsServerOwners([
            TomSecretsServerOwnerKey('operator', 'f1'),
            TomSecretsServerOwnerKey('client', 'f2'),
          ], 2),
        ),
        client: (info, key) => server ??= _Server(key.fingerprint),
      ),
    );
  });

  tearDown(() => console.dispose());

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(console.start);
    await tester.pumpWidget(
      inPackage(
        () => MaterialApp(
          home: Scaffold(
            body: MultiProvider(
              providers: [
                Provider<TomSecretsHost>.value(
                  value: TomSecretsHost(
                    service: _NoService(),
                    preferences: preferences,
                  ),
                ),
                ChangeNotifierProvider.value(value: console),
              ],
              child: TomSecretsOwnerView(tenantKeys: false),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  String text(WidgetTester tester, Key key) {
    final keyed = tester.widget(find.byKey(key));
    final w = keyed is Text
        ? keyed
        : tester.widget<Text>(
            find
                .descendant(of: find.byKey(key), matching: find.byType(Text))
                .first,
          );
    return w.data ?? w.textSpan!.toPlainText();
  }

  testWidgets('an owner key is made, kept in the keychain and its public key '
      'copied', (tester) async {
    await open(tester);
    expect(find.text('No owner key on this device yet.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-owner-key-make')));
    await settle(tester);
    final key = console.key!;
    expect(keychain.values[tomSecretsOwnerKeyHandle], isNotNull);
    expect(text(tester, const Key('tsm-owner-key-words')), contains(key.words));

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await tester.tap(find.byKey(const Key('tsm-owner-key-copy')));
    await settle(tester);
    expect(copied, base64.encode(key.publicKey));
  });

  testWidgets('a key file from owner keygen is imported; one that is none '
      'is refused', (tester) async {
    final made = await tester.runAsync(TomSecretsOwnerSigningKey.generate);
    addTearDown(made!.dispose);
    await open(tester);
    await tester.tap(find.byKey(const Key('tsm-owner-key-import')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('tsm-owner-key-file')),
        matching: find.byType(TextField),
      ),
      '{"publicKey": "x"}',
    );
    await tester.tap(find.byKey(const Key('tsm-owner-key-file-keep')));
    await settle(tester);
    expect(console.key, isNull);
    expect(find.byKey(const Key('tsm-owner-error')), findsOneWidget);

    await tester.tap(find.byKey(const Key('tsm-owner-key-import')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('tsm-owner-key-file')),
        matching: find.byType(TextField),
      ),
      made.toKeyFile(),
    );
    await tester.tap(find.byKey(const Key('tsm-owner-key-file-keep')));
    await settle(tester);
    expect(console.key!.fingerprint, made.fingerprint);
  });

  testWidgets('a server is pinned once its words are the same; a change is '
      'proposed; the other owner\'s proposal is signed, another declined', (
    tester,
  ) async {
    await tester.runAsync(console.makeKey);
    await open(tester);

    // Looked up, its words shown; "Not the same" pins nothing.
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('tsm-owner-address')),
        matching: find.byType(TextField),
      ),
      'tsm.example.org',
    );
    await tester.tap(find.byKey(const Key('tsm-owner-look-up')));
    await settle(tester);
    final words = TomSecretsOwnerServerInfo(
      address: Uri.parse('https://tsm.example.org'),
      identity: identity,
      owners: const TomSecretsServerOwners([], 1),
    ).words;
    expect(text(tester, const Key('tsm-owner-pin-words')), contains(words));
    await tester.tap(find.byKey(const Key('tsm-owner-pin-different')));
    await settle(tester);
    expect(console.servers, isEmpty);

    await tester.tap(find.byKey(const Key('tsm-owner-look-up')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('tsm-owner-pin-same')));
    await settle(tester);
    final pinned = console.servers.single;
    expect(pinned.address, Uri.parse('https://tsm.example.org'));
    expect(pinned.identity, identity);
    expect(
      text(tester, const Key('tsm-owner-owners')),
      '2 of 2 owner keys sign a change. This device signs as operator.',
    );
    // The server's last backup, in this machine's time.
    final local = DateTime.utc(2026, 12, 21, 3).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    expect(
      text(tester, const Key('tsm-owner-backup')),
      'Last backup: ${local.year}-${two(local.month)}-${two(local.day)} '
      '${two(local.hour)}:${two(local.minute)} '
      '(tsm-backup-20261221T030000Z.tar).',
    );
    expect(find.text('acme/main'), findsOneWidget);
    expect(find.text('acme · inv1'), findsOneWidget);

    // A new client from here waits for the other owner.
    await tester.tap(find.byKey(const Key('tsm-owner-client-new')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const Key('tsm-owner-new-id')),
        matching: find.byType(TextField),
      ),
      'bravo',
    );
    await tester.tap(find.byKey(const Key('tsm-owner-new-create')));
    await settle(tester);
    expect(server!.sent.single['op'], 'owner.client.create');
    expect(
      find.textContaining('Proposed: it waits for one more owner signature'),
      findsOneWidget,
    );
    expect(
      find.byKey(const Key('tsm-owner-proposal-signed-p0')),
      findsOneWidget,
    );

    // The other owner's proposals: one signed here, one declined.
    server!
      ..propose({
        'op': 'owner.client.create',
        'client': 'acme',
        'name': 'Acme (demo)',
      }, _Server.client)
      ..propose({
        'op': 'owner.client.remove',
        'client': 'acme',
      }, _Server.client);
    await tester.runAsync(console.poll);
    await settle(tester);
    expect(console.waiting, 2);
    expect(
      text(tester, const Key('tsm-owner-proposal-what-p1')),
      'Create the client acme (Acme (demo))',
    );
    expect(
      find.textContaining('Proposed by client · signed by client'),
      findsNWidgets(2),
    );
    // Hidden window? None here: told once per proposal.
    expect(notifier.told, hasLength(1));
    expect(notifier.told.single.$1, '2 proposals wait for your signature');
    expect(notifier.told.single.$2, 'On tsm.example.org');

    await tester.tap(find.byKey(const Key('tsm-owner-proposal-sign-p1')));
    await settle(tester);
    expect(server!.cosigned, ['p1']);
    expect(find.text('Done.'), findsOneWidget);
    expect(find.text('acme · Acme (demo)'), findsOneWidget);

    await tester.tap(find.byKey(const Key('tsm-owner-proposal-decline-p2')));
    await settle(tester);
    expect(
      find.byKey(const Key('tsm-owner-proposal-declined-p2')),
      findsOneWidget,
    );
    expect(console.waiting, 0);
    await tester.runAsync(console.poll);
    expect(notifier.told, hasLength(1), reason: 'nothing new to tell');
  });

  test('a forgotten key and a forgotten server leave nothing behind', () async {
    await console.start();
    await console.makeKey();
    final info = await console.lookUp(Uri.parse('https://tsm.example.org'));
    final owned = await console.pin(info, 'Demo');
    expect(owned.label, 'Demo');
    await console.forget(owned.id);
    expect(console.servers, isEmpty);
    await console.forgetKey();
    expect(console.key, isNull);
    expect(keychain.values, isEmpty);
  });
}

/// A service host the screen never uses.
final class _NoService implements TomSecretsServiceHost {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('not used');
}
