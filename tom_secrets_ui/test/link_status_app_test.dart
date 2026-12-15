// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The approval links on the Status screen (part-relay): each paired
/// device's link with its state and way, a link the relay refused (no
/// instance token) read like an unreachable link with the relay's reason.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/fake_service.dart';
import 'support/scope.dart';

final class _Clipboard implements TomClipboardPort {
  @override
  Future<TomClipboardReceipt?> placeConcealed(String text) async =>
      TomClipboardReceipt(text);

  @override
  Future<bool> clearIfHolding(TomClipboardReceipt receipt) async => true;
}

void main() {
  test('a link\'s state in words', () {
    expect(
      tomSecretsLinkStateText({'state': 'connected', 'via': 'relay'}),
      'connected through the relay server',
    );
    expect(
      tomSecretsLinkStateText({'state': 'waiting', 'via': 'relay'}),
      'waiting through the relay server for the other device',
    );
    expect(
      tomSecretsLinkStateText({
        'state': 'unreachable',
        'via': 'relay',
        'reason':
            'the relay tsm:https://relay.example: it opens approval '
            'links only for holders of an instance token',
      }),
      startsWith('unreachable through the relay server: the relay'),
    );
    expect(
      tomSecretsLinkStateText({'state': 'connected', 'via': 'address'}),
      'connected over the network or the VPN',
    );
  });

  Future<String?> statusWithDeviceKey(
    WidgetTester tester, {
    String? key,
    String? id,
  }) async {
    final service = FakeService(await demoStores())
      ..slotKey = key
      ..slotKeyId = id;
    final host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    Future<void> wait([int rounds = 3]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

    await wait(1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(10);
    await tester.tap(find.text('Status'));
    await tester.pumpAndSettle();
    if (key == null) return null;
    await tester.tap(find.byKey(const Key('tsm-device-key-copy')));
    await wait(2);
    return copied;
  }

  testWidgets('Status shows this device\'s key by its id and copies it '
      'whole', (tester) async {
    final copied = await statusWithDeviceKey(
      tester,
      key: 'ZGVtby1kZXZpY2Uta2V5',
      id: '0a1b2c3d4e5f6a7b',
    );
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-device-key')),
        matching: find.textContaining('0a1b2c3d4e5f6a7b'),
      ),
      findsOneWidget,
    );
    expect(copied, 'ZGVtby1kZXZpY2Uta2V5');
  });

  testWidgets('no device key on Status before the service has one', (
    tester,
  ) async {
    await statusWithDeviceKey(tester);
    expect(find.text('Version and protocol'), findsOneWidget);
    expect(find.byKey(const Key('tsm-device-key')), findsNothing);
  });

  testWidgets('the Status screen lists the approval links', (tester) async {
    final service = FakeService(await demoStores())
      ..links = [
        {
          'device': 'bigbeast',
          'role': 'host',
          'state': 'unreachable',
          'via': 'relay',
          'reason':
              'the relay tsm:https://relay.example: it opens approval '
              'links only for holders of an instance token',
        },
        {
          'device': 'server1',
          'role': 'approver',
          'state': 'connected',
          'via': 'relay',
        },
      ];
    final host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
    );
    tester.view.physicalSize = const Size(1700, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    Future<void> wait([int rounds = 3]) async {
      for (var i = 0; i < rounds; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
    }

    await wait(1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(10);
    await tester.tap(find.text('Status'));
    await tester.pumpAndSettle();
    // The service's identity, as words, and a new key for it.
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-status-identity')),
        matching: find.textContaining(
          'harbor-violet-cedar-lantern-maple-orbit-pebble-quill',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-identity-rotate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tsm-identity-rotate-go')));
    await wait(3);
    expect(service.pairRotations.single, {
      'approver': false,
      'link': false,
      'identity': true,
    });
    expect(
      find.descendant(
        of: find.byKey(const Key('tsm-status-identity')),
        matching: find.textContaining('walrus-dahlia-cherry'),
      ),
      findsOneWidget,
    );
    expect(find.text('Approval links'), findsOneWidget);
    expect(
      find.byKey(const Key('tsm-status-link-host-bigbeast')),
      findsOneWidget,
    );
    expect(find.text('Approving for bigbeast'), findsOneWidget);
    expect(
      find.textContaining('unreachable through the relay server'),
      findsOneWidget,
    );
    expect(find.textContaining('instance token'), findsOneWidget);
    expect(find.text('server1 approves for this machine'), findsOneWidget);
    expect(find.text('connected through the relay server'), findsOneWidget);
  });
}
