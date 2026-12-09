// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tom_secrets_build/tom_secrets_build.dart';

void main() {
  final now = DateTime.utc(2026, 12, 9);
  const app = 'Developer ID Application: Peter Kyaw (76GL2352WM)';
  const installer = 'Developer ID Installer: Peter Kyaw (76GL2352WM)';

  SecretsMacSigningFacts mac({
    String? appIdentity = app,
    DateTime? appExpiry,
    String? notaryProblem,
  }) => SecretsMacSigningFacts(
    team: '76GL2352WM',
    appIdentity: appIdentity,
    appExpiry: appExpiry ?? DateTime.utc(2031, 12, 8),
    installerIdentity: installer,
    installerExpiry: DateTime.utc(2031, 12, 8),
    notaryLabel: 'the profile tsm-notary',
    notaryProblem: notaryProblem,
  );

  group('openssl dates', () {
    test('a date as openssl prints it', () {
      expect(
        secretsParseOpensslDate('Dec  8 12:34:56 2031 GMT\n'),
        DateTime.utc(2031, 12, 8, 12, 34, 56),
      );
      expect(secretsParseOpensslDate('soon'), isNull);
    });
  });

  group('macOS', () {
    test('both identities of the team and a profile that answers: green', () {
      final f = secretsMacSigningFindings(mac(), now);
      expect(f.every((x) => x.ok && !x.warning), isTrue);
      expect(f.first.line, contains('valid until 2031-12-08'));
      expect(f.last.line, contains('tsm-notary answers'));
    });

    test('no identity is red and says a build signs ad hoc', () {
      final f = secretsMacSigningFindings(mac(appIdentity: null), now);
      expect(f.first.ok, isFalse);
      expect(f.first.detail, contains('ad hoc'));
    });

    test('an identity of another team is red', () {
      final f = secretsMacSigningFindings(
        mac(appIdentity: 'Developer ID Application: Other (ZZZZZZZZZZ)'),
        now,
      );
      expect(f.first.ok, isFalse);
      expect(f.first.detail, contains('not of team 76GL2352WM'));
    });

    test('expiring within 60 days warns, expired is red', () {
      expect(
        secretsMacSigningFindings(
          mac(appExpiry: now.add(const Duration(days: 30))),
          now,
        ).first.warning,
        isTrue,
      );
      expect(
        secretsMacSigningFindings(
          mac(appExpiry: now.subtract(const Duration(days: 1))),
          now,
        ).first.ok,
        isFalse,
      );
    });

    test('a profile that does not answer is red', () {
      final f = secretsMacSigningFindings(
        mac(notaryProblem: 'No Keychain'),
        now,
      );
      expect(f.last.ok, isFalse);
      expect(f.last.detail, contains('store-credentials'));
    });
  });

  group('Windows', () {
    SecretsWindowsSigningFacts win({
      String subject = 'CN=Tom Secrets Manager',
      bool codeSigning = true,
      bool hasPrivateKey = true,
      List<String> trustedIn = const ['CurrentUser'],
      String? timestampServer = secretsDefaultTimestampServer,
      String? timestampProblem,
    }) => SecretsWindowsSigningFacts(
      propertiesProblem: null,
      publisher: 'CN=Tom Secrets Manager',
      subject: subject,
      issuer: subject,
      thumbprint: 'AB12',
      notAfter: DateTime.utc(2028, 1, 1),
      hasPrivateKey: hasPrivateKey,
      codeSigning: codeSigning,
      trustedIn: trustedIn,
      timestampServer: timestampServer,
      timestampProblem: timestampProblem,
    );

    test('a valid self-signed certificate, trusted, timestamped: green', () {
      final f = secretsWindowsSigningFindings(win(), now);
      expect(f.every((x) => x.ok && !x.warning), isTrue, reason: '$f');
      expect(f.first.detail, contains('self-signed'));
    });

    test('no properties file is red', () {
      final f = secretsWindowsSigningFindings(
        SecretsWindowsSigningFacts(
          propertiesProblem: secretsWindowsSigningProblem(null),
        ),
        now,
      );
      expect(f.single.ok, isFalse);
    });

    test('wrong subject, no key, no code signing: red', () {
      final f = secretsWindowsSigningFindings(
        win(subject: 'CN=Other', codeSigning: false, hasPrivateKey: false),
        now,
      );
      expect(f.where((x) => !x.ok), hasLength(3));
    });

    test('a session that cannot use the key warns', () {
      final f = secretsWindowsSigningFindings(
        SecretsWindowsSigningFacts(
          propertiesProblem: null,
          publisher: 'CN=T',
          subject: 'CN=T',
          issuer: 'CN=T',
          thumbprint: 'AB',
          notAfter: DateTime.utc(2028),
          hasPrivateKey: true,
          codeSigning: true,
          trustedIn: const ['CurrentUser'],
          keyUsableHere: false,
          timestampServer: secretsDefaultTimestampServer,
        ),
        now,
      );
      final session = f.singleWhere((x) => x.subject == 'this session');
      expect(session.ok && session.warning, isTrue);
      expect(session.detail, contains('desktop session'));
    });

    test('untrusted warns; a timestamp server that does not answer is red', () {
      final f = secretsWindowsSigningFindings(
        win(trustedIn: const [], timestampProblem: 'refused'),
        now,
      );
      expect(f.singleWhere((x) => x.subject == 'trust').warning, isTrue);
      expect(f.singleWhere((x) => x.subject == 'timestamp').ok, isFalse);
    });
  });

  group('Windows timestamp in the signing properties', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tsm_signing'));
    tearDown(() => dir.deleteSync(recursive: true));

    SecretsWindowsSigning read(String extra) {
      final pfx = File(p.join(dir.path, 's.pfx'))..writeAsStringSync('x');
      final props = File(p.join(dir.path, 's.properties'))
        ..writeAsStringSync(
          'certificateFile=${pfx.path}\ncertificatePassword=pw\n'
          'publisher=CN=T\n$extra',
        );
      expect(secretsWindowsSigningProblem(props.path), isNull);
      return secretsWindowsSigningOf(props.path);
    }

    test('the default server timestamps with SHA-256', () {
      final s = read('');
      expect(s.timestampServer, secretsDefaultTimestampServer);
      expect(
        s.signtoolArguments('a.msix'),
        containsAllInOrder([
          '/tr',
          secretsDefaultTimestampServer,
          '/td',
          'SHA256',
          'a.msix',
        ]),
      );
    });

    test('another server, or none', () {
      expect(
        read('timestampServer=http://ts.example').timestampServer,
        'http://ts.example',
      );
      final none = read('timestampServer=none');
      expect(none.timestampServer, isNull);
      expect(none.signtoolArguments('a.msix'), isNot(contains('/tr')));
    });
  });
}
