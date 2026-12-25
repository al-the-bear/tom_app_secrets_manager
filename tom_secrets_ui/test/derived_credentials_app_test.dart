// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The entry editor's "Derive short-lived credentials" (protocol.md 5.2)
/// against the fake service: an API token made an AWS source (its fields
/// written on Save, the others removed), a GitHub App source with its
/// private key taken from a file (a file without an RSA key refused), the
/// Test button saying the kind and expiry or why it failed, a login naming
/// its source, and the section off again. Demo data and the published
/// RFC 7515 demo key only.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:tom_basics/utilities.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart';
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

final class _Files implements TomSecretsFiles {
  ({String name, Uint8List bytes})? next;

  @override
  Future<({String name, Uint8List bytes})?> pick() async => next;

  @override
  Future<bool> save(String name, Uint8List bytes) async => false;

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async => null;

  @override
  Future<Uint8List> read(String path) async => Uint8List(0);

  @override
  Future<bool> delete(String path) async => false;
}

/// The RSA key of RFC 7515 Appendix A.2 (published), PKCS#1.
const _appPem = '''
-----BEGIN RSA PRIVATE KEY-----
MIIEowIBAAKCAQEAofgWCuLjybRlzo0tZWJjNiuSfb4p4fAkd/wWJcyQoTbji9k0
l8W26mPddxHmfHQp+Vaw+4qPCJrcS2mJPMEzP1Pt0Bm4d4QlL+yRT+SFd2lZS+pC
gNMsD1W/YpRPEwOWvG6b32690r2jZ47soMZo9wGzjb/7OMg0LOL+bSf63kpaSHSX
ndS5z5rexMdbBYUsLA9e+KXBdQOS+UTo7WTBEMa2R2CapHg665xsmtdVMTBQY4uD
Zlxvb3qCo5ZwKh9kG4LT6/I5IhlJH7aGhyxXFvUK+DWNmoudF8NAco9/h9iaGNj8
q2ethFkMLs91kzk2PAcDTW9gb54h4FRWyuXpoQIDAQABAoIBABKucaRpzQorw35S
bEUAVx8dYXUdZOlJcHtiWQ+dC6V8ljxAHj/PLyzTveyI5QO/xkObCyjIL303l2cf
UhPu2MFaJdjVzqACXuOrLot/eSFvxjvqVidTtAZExqFRJ9mylUVAoLvhowVWmC1O
n95fZCXxTUtxNEG1Xcc7m0rtzJKs45J+N/V9DP1edYH6USyPSWGp6wuA+KgHRnKK
Vf9GRx80JQY7nVNkL17eHoTWEwga+lwi0FEoW9Y7lDtWXYmKBWhUE+U8PGxlJf8f
40493HDw1WRQ/aSLoS4QTp3rn7gYgeHEvfJdkkf0UMhlknlo53M09EFPdadQ4TlU
bjqKc50CgYEA4BzEEOtIpmVdVEZNCqS7baC4crd0pqnRH/5IB3jw3bcxGn6QLvnE
tfdUdiYrqBdss1l58BQ3KhooKeQTa9AB0Hw/Py5PJdTJNPY8cQn7ouZ2KKDcmnPG
BY5t7yLc1QlQ5xHdwW1VhvKn+nXqhJTBgIPgtldC+KDV5z+y2XDwGUcCgYEAuQPE
fgmVtjL0Uyyx88GZFF1fOunH3+7cepKmtH4pxhtCoHqpWmT8YAmZxaewHgHAjLYs
p1ZSe7zFYHj7C6ul7TjeLQeZD/YwD66t62wDmpe/HlB+TnBA+njbglfIsRLtXlnD
zQkv5dTltRJ11BKBBypeeF6689rjcJIDEz9RWdcCgYAHAp9XcCSrn8wVkMVkKdb7
DOX4IKjzdahm+ctDAJN4O/y7OW5FKebvUjdAIt2GuoTZ71iTG+7F0F+lP88jtjP4
U4qe7VHoewl4MKOfXZKTe+YCS1XbNvfgwJ3Ltyl1OH9hWvu2yza7q+d5PCsDzqtm
27kxuvULVeya+TEdAB1ijQKBgQCH/3r6YrVH/uCWGy6bzV1nGNOdjKc9tmkfOJmN
54dxdixdpozCQ6U4OxZrsj3FcOhHBsqAHvX2uuYjagqvo3cOj1TRqNocX40omfCC
Mx3bD1yPPf/6TI2XECva/ggqEY2mYzmIiA5LVVmc5nrybr+lssFKneeyxN2Wq93S
0iJMdQKBgCGHewxzoa1r8ZMD0LETNrToK423K377UCYqXfg5XMclbrjPbEC3YI1Z
NqMtuhdBJqUnBi6tjKMF+34Xf0CUN8ncuXGO2CAYvO8PdyCixHX52ybaDjy1FtCE
6yUXjoKNXKvUm7MWGsAYH6f4IegOetN5NvmUMFStCSkh7ixZLkN1
-----END RSA PRIVATE KEY-----
''';

void main() {
  late FakeService service;
  late _Files files;
  late TomSecretsHost host;

  setUp(() async {
    final primary = await demoVault('primary', demoPassword, (f) {
      addEntry(f, 'Cloud/Aws', password: 'demo-aws-secret');
      addEntry(f, 'Cloud/App');
      addEntry(f, 'Cloud/GitHub');
    });
    service = FakeService([FakeStore('primary', demoPassword, primary)]);
    files = _Files();
    host = TomSecretsHost(
      service: FakeHost(service),
      preferences: TomSecretsMemoryPreferences(),
      clipboard: _Clipboard(),
      files: files,
    );
  });

  Future<void> wait(WidgetTester tester, [int rounds = 5]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
  }

  Future<TomSecretsSession> unlocked(WidgetTester tester) async {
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
    return tester
        .element(find.byKey(const Key('tsm-rail')))
        .read<TomSecretsSession>();
  }

  TomSecretsEntryView view(TomSecretsSession session, String title) =>
      session.index.firstWhere((v) => v.title == title);

  Future<void> open(
    WidgetTester tester,
    TomSecretsSession session,
    String title,
    String type,
  ) async {
    await tester.tap(find.byTooltip('List'));
    await tester.pump();
    await tester.tap(find.byKey(Key('tsm-entry-${view(session, title).ref}')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tsm-entry-type')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(type).last);
    await tester.pumpAndSettle();
  }

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 100 && !done(); i++) {
      await wait(tester, 1);
    }
    expect(done(), isTrue);
  }

  /// Scrolls the editor until [target] is built and shown: down first, then
  /// back up (the list builds what is near the viewport only).
  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    final scrollable = find
        .descendant(
          of: find.byKey(const Key('tsm-entry-editor')),
          matching: find.byType(Scrollable),
        )
        .first;
    for (final delta in [200.0, -200.0]) {
      for (var i = 0; i < 40 && target.evaluate().isEmpty; i++) {
        await tester.drag(scrollable, Offset(0, -delta));
        await tester.pump();
      }
    }
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
  }

  String? field(TomSecretsEntryView v, KdbxKey key) =>
      v.entry.getString(key)?.getText();

  Future<void> save(WidgetTester tester) async {
    final before = service.saves.length;
    await scrollTo(tester, find.byKey(const Key('tsm-save-entry')));
    await tester.tap(find.byKey(const Key('tsm-save-entry')));
    await tester.pump();
    await until(tester, () => service.saves.length > before);
    await wait(tester, 2);
  }

  Future<void> kind(WidgetTester tester, String label) async {
    await scrollTo(tester, find.byKey(const Key('tsm-derive-kind')));
    await tester.tap(find.byKey(const Key('tsm-derive-kind')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('an AWS source: its fields written on Save, Test says how long '
      'it holds or why it failed, Off removes them', (tester) async {
    final session = await unlocked(tester);
    await open(tester, session, 'Aws', 'API token');
    await tester.scrollUntilVisible(
      find.text('Derive short-lived credentials'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(TomSecretsEntryEditor),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Derive short-lived credentials'), findsOneWidget);
    expect(find.byKey(const Key('tsm-derive-test')), findsNothing);
    await kind(tester, 'AWS: temporary keys from STS');
    await tester.enterText(
      find.byKey(const Key('tsm-derive-tsm.derive.aws.roleArn')),
      'arn:aws:iam::123456789012:role/demo',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-derive-tsm.derive.aws.durationSeconds')),
      '900',
    );
    await scrollTo(tester, find.byKey(const Key('tsm-field-user')));
    await tester.enterText(find.byKey(const Key('tsm-field-user')), 'AKIADEMO');
    await save(tester);
    var v = view(session, 'Aws');
    expect(field(v, TomSecretsDeriveFields.kind), 'aws');
    expect(
      field(v, TomSecretsDeriveFields.awsRoleArn),
      'arn:aws:iam::123456789012:role/demo',
    );
    expect(field(v, TomSecretsDeriveFields.awsDurationSeconds), '900');
    expect(field(v, TomSecretsDeriveFields.serveSource), isNull);
    final source =
        TomSecretsDerivationSource.of(v.entry)! as TomSecretsAwsSource;
    expect(source.accessKeyId, 'AKIADEMO');
    expect(source.durationSeconds, 900);

    // Test: the kind and expiry, never the credential; a refusal says why.
    service.deriveTest = {'kind': 'aws', 'expires': '2026-12-05T13:00:00Z'};
    await scrollTo(tester, find.byKey(const Key('tsm-derive-test')));
    await tester.tap(find.byKey(const Key('tsm-derive-test')));
    await until(
      tester,
      () => find.byKey(const Key('tsm-derive-status')).evaluate().isNotEmpty,
    );
    expect(
      tester
          .widget<Text>(inner<Text>(find.byKey(const Key('tsm-derive-status'))))
          .data,
      startsWith('Works: a temporary AWS key valid until 2026-12-05'),
    );
    expect(service.requests.last['op'], 'derive.test');
    expect(service.requests.last['store'], 'primary');
    service.deriveTest = null;
    await scrollTo(tester, find.byKey(const Key('tsm-derive-test')));
    await tester.tap(find.byKey(const Key('tsm-derive-test')));
    await wait(tester);
    expect(
      tester
          .widget<Text>(inner<Text>(find.byKey(const Key('tsm-derive-status'))))
          .data,
      'Failed: STS refused: AccessDenied',
    );

    // Development only, then off: every derivation field removed.
    await scrollTo(tester, find.byKey(const Key('tsm-derive-serve-source')));
    await tester.tap(find.byKey(const Key('tsm-derive-serve-source')));
    await tester.pump();
    await save(tester);
    expect(
      field(view(session, 'Aws'), TomSecretsDeriveFields.serveSource),
      'allowed',
    );
    await kind(tester, 'Off: served as stored');
    await save(tester);
    v = view(session, 'Aws');
    expect(TomSecretsDerivationSource.isSource(v.entry), isFalse);
    expect(field(v, TomSecretsDeriveFields.serveSource), isNull);
  });

  testWidgets('a GitHub App source: its key from a file (an RSA key only), '
      'its fields; a login names it as its source', (tester) async {
    final session = await unlocked(tester);
    await open(tester, session, 'App', 'API token');
    await kind(tester, 'GitHub App: installation tokens');
    expect(find.text('The App\'s private key is missing.'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('tsm-derive-tsm.derive.github.appId')),
      '123456',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-derive-tsm.derive.github.installationId')),
      '7890',
    );
    await tester.enterText(
      find.byKey(const Key('tsm-derive-tsm.derive.github.permissions')),
      'contents:read',
    );
    await save(tester);

    // A file without a key is refused; the App's PEM is kept.
    final saved = service.saves.length;
    files.next = (name: 'notes.txt', bytes: Uint8List.fromList([65, 66]));
    await scrollTo(tester, find.byKey(const Key('tsm-derive-pem')));
    await tester.tap(find.byKey(const Key('tsm-derive-pem')));
    await wait(tester);
    expect(find.text('the file holds no private key'), findsOneWidget);
    expect(service.saves, hasLength(saved));
    files.next = (
      name: 'app.private-key.pem',
      bytes: Uint8List.fromList(utf8.encode(_appPem)),
    );
    await scrollTo(tester, find.byKey(const Key('tsm-derive-pem')));
    await tester.tap(find.byKey(const Key('tsm-derive-pem')));
    await until(tester, () => service.saves.length > saved);
    await wait(tester, 2);
    final source =
        TomSecretsDerivationSource.of(view(session, 'App').entry)!
            as TomSecretsGitHubAppSource;
    expect(source.appId, '123456');
    expect(source.installationId, '7890');
    expect(source.permissions, {'contents': 'read'});
    expect(utf8.decode(source.privateKey), _appPem);
    expect(
      find.text('The App\'s private key is kept (github-app.pem).'),
      findsOneWidget,
    );

    // A login for github.com names it.
    await open(tester, session, 'GitHub', 'Login');
    await scrollTo(
      tester,
      find.byKey(const Key('tsm-derive-tsm.derive.source')),
    );
    await tester.enterText(
      find.byKey(const Key('tsm-derive-tsm.derive.source')),
      'primary/Cloud/App',
    );
    await save(tester);
    final login = view(session, 'GitHub');
    expect(field(login, TomSecretsDeriveFields.source), 'primary/Cloud/App');
    expect(TomSecretsDerivationSource.isSource(login.entry), isFalse);
  });
}
