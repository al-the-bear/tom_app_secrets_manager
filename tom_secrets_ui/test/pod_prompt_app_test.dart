// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The approval of a program in a pod (a node service, protocol.md
/// 6.29, 7.3) against the fake service: the pod, its service account and
/// image shown; "Only for this image" preselected (sent as nothing, the
/// default), unticked sent as `image: false`; "Only for this program in the
/// pod" sent as `program`; no file pin offered. **[D]** A program in a
/// Docker container (protocol.md 6.34): its Compose service, container and
/// image shown, the same image and program choices. Demo data only.
library;

import 'package:material_ui/material_ui.dart';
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

final class _Window implements TomSecretsWindowHost {
  @override
  Future<void> show() async {}
  @override
  Future<void> hide() async {}
  @override
  Future<bool> isVisible() async => true;
  @override
  Future<void> quit() async {}
}

Map<String, Object?> _prompt(String id) => {
  'approvalId': id,
  'host': 'node-1',
  'identity': {
    'kind': 'exe',
    'exe': '/app/api',
    'args': <String>[],
    'cwd': '/',
    'pod': {
      'cluster': 'demo',
      'namespace': 'web',
      'serviceAccount': 'web-api',
      'pod': 'web-api-7f3k',
      'podUid': '6f2a1c1e-4b0a-4f3e-9f0e-0e7d1d2b3c4d',
      'container': 'api',
      'image': 'registry.example/web-api:1.4',
      'imageDigest': 'sha256:a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1',
    },
  },
  'refs': ['team/Api/Token'],
};

void main() {
  late FakeService service;
  late TomSecretsHost host;

  setUp(() async {
    service = FakeService(await demoStores());
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      window: _Window(),
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 3]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<void> unlocked(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1700, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(inPackage(() => TomSecretsApp(host: host)));
    await wait(tester, 1);
    await tester.enterText(
      find.byKey(const Key('tsm-unlock-passphrase')),
      demoPassword,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-unlock')));
    await wait(tester, 10);
  }

  final imageBox = find.byKey(const Key('tsm-approval-pod-image'));
  final programBox = find.byKey(const Key('tsm-approval-pod-program'));

  testWidgets('the pod, its account and image shown; the image pin '
      'preselected, no file pin', (tester) async {
    await unlocked(tester);
    service.ask(_prompt('p-1'));
    await wait(tester);
    expect(find.text('web/web-api-7f3k (api)'), findsOneWidget);
    expect(find.text('web-api'), findsOneWidget);
    expect(
      find.text(
        'registry.example/web-api:1.4 @ sha256:a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(
      find.text('Only for this image (sha256:a1a1a1a1a1a1)'),
      findsOneWidget,
    );
    expect(
      tester.widget<CheckboxListTile>(inner<CheckboxListTile>(imageBox)).value,
      isTrue,
    );
    expect(find.byKey(const Key('tsm-approval-pin')), findsNothing);
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single.containsKey('image'), isFalse);
    expect(service.approvals.single.containsKey('program'), isFalse);
  });

  testWidgets('unticked image and ticked program are sent', (tester) async {
    await unlocked(tester);
    service.ask(_prompt('p-2'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    await tester.tap(imageBox);
    await tester.tap(programBox);
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, containsPair('image', false));
    expect(service.approvals.single, containsPair('program', true));
  });

  testWidgets('[D] a signed image: "Any image signed by …" sends imageSigner; '
      'an unsigned one offers nothing', (tester) async {
    await unlocked(tester);
    service.ask({
      ..._prompt('p-3'),
      'podSigner':
          'https://github.com/acme/web-api/.github/workflows/release.yml'
          '@refs/heads/main|https://token.actions.githubusercontent.com',
    });
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(
      find.text(
        'Any image signed by https://github.com/acme/web-api/.github/'
        'workflows/release.yml@refs/heads/main',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('tsm-approval-pod-signer')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, containsPair('imageSigner', true));
    service.ask(_prompt('p-4'));
    await wait(tester);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(find.byKey(const Key('tsm-approval-pod-signer')), findsNothing);
  });

  testWidgets('[D] a Docker container: its Compose service, name and image '
      'shown; the image pin preselected, no file pin', (tester) async {
    await unlocked(tester);
    final prompt = _prompt('p-5');
    final identity = {...(prompt['identity']! as Map)}..remove('pod');
    identity['container'] = {
      'host': 'bigbeast',
      'project': 'shop',
      'service': 'api',
      'containerId': '4c' * 32,
      'name': 'shop-api-1',
      'image': 'shop-api:1.4',
      'imageDigest': 'sha256:${'b2' * 32}',
    };
    service.ask({...prompt, 'identity': identity});
    await wait(tester);
    expect(find.text('bigbeast/shop/api'), findsOneWidget);
    expect(find.text('shop-api-1'), findsOneWidget);
    expect(find.text('shop-api:1.4 @ sha256:${'b2' * 32}'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tsm-approval-decision-always')));
    await tester.pump();
    expect(
      find.text('Only for this image (sha256:b2b2b2b2b2b2)'),
      findsOneWidget,
    );
    expect(find.text('Only for this program in the container'), findsOneWidget);
    expect(find.byKey(const Key('tsm-approval-pin')), findsNothing);
    await tester.tap(imageBox);
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-approval-answer')));
    await wait(tester);
    expect(service.approvals.single, containsPair('image', false));
  });
}
