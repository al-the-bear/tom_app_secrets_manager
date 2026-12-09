// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The signing check (`ci.sh :signing`, `ci.ps1 :signing`): which signing
/// identities this machine holds and whether they are valid, without signing
/// anything.
///
/// - macOS: the team's Developer ID Application and Developer ID Installer
///   identities in the keychain (the ones `:macos-dist` signs with), each
///   with its expiry and team, and the notarisation credentials
///   (`notarytool history` answers).
/// - Windows: the certificate the signing properties file
///   `TSM_WINDOWS_SIGNING` names (the one `:release` signs the MSIX with):
///   it opens with its password, holds its private key, is for code signing,
///   is the package's publisher, its expiry, whether this machine trusts it,
///   and that its timestamp server answers.
///
/// The facts are gathered by [secretsMacSigningFacts] and
/// [secretsWindowsSigningFacts]; [secretsMacSigningFindings] and
/// [secretsWindowsSigningFindings] judge them.
library;

import 'dart:convert';
import 'dart:io';

import 'macos_dist.dart';
import 'msix.dart';

/// How long before its expiry a certificate is reported as a warning.
const Duration secretsCertificateWarnBefore = Duration(days: 60);

/// One line of the signing check.
final class SecretsSigningFinding {
  /// A finding about [subject]: [ok] (red when false), [warning] (green but
  /// to act on), [detail] what was found.
  const SecretsSigningFinding(
    this.subject,
    this.detail, {
    this.ok = true,
    this.warning = false,
  });

  /// What the finding is about.
  final String subject;

  /// What was found.
  final String detail;

  /// Whether it is usable.
  final bool ok;

  /// Usable, but to act on soon.
  final bool warning;

  /// The line the check prints.
  String get line =>
      '${ok ? (warning ? 'WARN' : 'ok  ') : 'RED '} '
      '$subject: $detail';
}

String _date(DateTime t) => t.toUtc().toIso8601String().substring(0, 10);

/// The finding about a certificate valid until [notAfter] (null: unknown),
/// at [now].
SecretsSigningFinding secretsExpiryFinding(
  String subject,
  DateTime? notAfter,
  DateTime now, {
  String extra = '',
}) {
  if (notAfter == null) {
    return SecretsSigningFinding(
      subject,
      'its expiry could not be read$extra',
      ok: false,
    );
  }
  if (!notAfter.isAfter(now)) {
    return SecretsSigningFinding(
      subject,
      'expired on ${_date(notAfter)}$extra',
      ok: false,
    );
  }
  final soon = notAfter.difference(now) < secretsCertificateWarnBefore;
  return SecretsSigningFinding(
    subject,
    'valid until ${_date(notAfter)}$extra'
    '${soon ? ' — renew it, it expires within '
              '${secretsCertificateWarnBefore.inDays} days' : ''}',
    warning: soon,
  );
}

/// What the macOS check found on this machine.
final class SecretsMacSigningFacts {
  /// The facts.
  const SecretsMacSigningFacts({
    required this.team,
    required this.appIdentity,
    required this.appExpiry,
    required this.installerIdentity,
    required this.installerExpiry,
    required this.notaryLabel,
    required this.notaryProblem,
  });

  /// The team the identities must be of.
  final String team;

  /// The Developer ID Application identity chosen, or null.
  final String? appIdentity;

  /// Its expiry.
  final DateTime? appExpiry;

  /// The Developer ID Installer identity chosen, or null.
  final String? installerIdentity;

  /// Its expiry.
  final DateTime? installerExpiry;

  /// How notarisation authenticates (the profile or the API key).
  final String notaryLabel;

  /// Why `notarytool history` did not answer, or null when it did.
  final String? notaryProblem;
}

/// The latest expiry of the keychain's certificates named [identity]
/// (`security find-certificate -a -p`, read by `openssl x509`); null when
/// none could be read.
Future<DateTime?> secretsMacCertificateExpiry(String identity) async {
  final found = await Process.run('security', [
    'find-certificate',
    '-a',
    '-c',
    identity,
    '-p',
  ]);
  if (found.exitCode != 0) return null;
  final pems = RegExp(
    '-----BEGIN CERTIFICATE-----[^-]+-----END CERTIFICATE-----',
  ).allMatches('${found.stdout}').map((m) => m.group(0)!);
  DateTime? latest;
  for (final pem in pems) {
    final process = await Process.start('openssl', [
      'x509',
      '-noout',
      '-enddate',
    ]);
    process.stdin.write('$pem\n');
    await process.stdin.close();
    final out = await process.stdout.transform(utf8.decoder).join();
    await process.stderr.drain<void>();
    if (await process.exitCode != 0) continue;
    final end = secretsParseOpensslDate(out.replaceFirst('notAfter=', ''));
    if (end != null && (latest == null || end.isAfter(latest))) latest = end;
  }
  return latest;
}

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// A date as `openssl x509 -enddate` prints it (`Dec  8 12:34:56 2031
/// GMT`), or null.
DateTime? secretsParseOpensslDate(String text) {
  final m = RegExp(
    r'^(\w{3})\s+(\d{1,2})\s+(\d{2}):(\d{2}):(\d{2})\s+(\d{4})\s+GMT$',
  ).firstMatch(text.trim());
  if (m == null) return null;
  final month = _months.indexOf(m.group(1)!) + 1;
  if (month == 0) return null;
  return DateTime.utc(
    int.parse(m.group(6)!),
    month,
    int.parse(m.group(2)!),
    int.parse(m.group(3)!),
    int.parse(m.group(4)!),
    int.parse(m.group(5)!),
  );
}

/// Gathers the macOS facts from [environment] and the keychain.
Future<SecretsMacSigningFacts> secretsMacSigningFacts(
  Map<String, String> environment,
) async {
  final ids = await secretsMacIdentitiesOf(environment);
  final notary = secretsNotaryAuth(environment);
  final history = await Process.run('xcrun', [
    'notarytool',
    'history',
    ...notary.arguments,
  ]);
  return SecretsMacSigningFacts(
    team: ids.team,
    appIdentity: ids.app,
    appExpiry: ids.app == null
        ? null
        : await secretsMacCertificateExpiry(ids.app!),
    installerIdentity: ids.installer,
    installerExpiry: ids.installer == null
        ? null
        : await secretsMacCertificateExpiry(ids.installer!),
    notaryLabel: notary.label,
    notaryProblem: history.exitCode == 0
        ? null
        : '${'${history.stdout}${history.stderr}'.trim().split('\n').first} '
              '(exit ${history.exitCode})',
  );
}

/// Judges the macOS [facts] at [now].
List<SecretsSigningFinding> secretsMacSigningFindings(
  SecretsMacSigningFacts facts,
  DateTime now,
) {
  SecretsSigningFinding identity(
    String kind,
    String variable,
    String? name,
    DateTime? expiry,
  ) {
    if (name == null) {
      return SecretsSigningFinding(
        kind,
        'none of team ${facts.team} in the keychain (set '
        '$secretsTeamIdVariable, or name it with $variable); a build '
        'without it signs ad hoc',
        ok: false,
      );
    }
    if (!name.endsWith('(${facts.team})')) {
      return SecretsSigningFinding(
        kind,
        '$name is not of team ${facts.team}',
        ok: false,
      );
    }
    return secretsExpiryFinding(kind, expiry, now, extra: ' ($name)');
  }

  return [
    identity(
      'Developer ID Application',
      secretsMacSigningIdentityVariable,
      facts.appIdentity,
      facts.appExpiry,
    ),
    identity(
      'Developer ID Installer',
      secretsMacInstallerIdentityVariable,
      facts.installerIdentity,
      facts.installerExpiry,
    ),
    if (facts.notaryProblem == null)
      SecretsSigningFinding(
        'notarisation',
        '${facts.notaryLabel} answers (notarytool history)',
      )
    else
      SecretsSigningFinding(
        'notarisation',
        '${facts.notaryLabel} does not answer: ${facts.notaryProblem} '
            '(xcrun notarytool store-credentials $secretsDefaultNotaryProfile, '
            'or set $secretsNotaryProfileVariable)',
        ok: false,
      ),
  ];
}

/// What the Windows check found on this machine.
final class SecretsWindowsSigningFacts {
  /// The facts.
  const SecretsWindowsSigningFacts({
    required this.propertiesProblem,
    this.certificateProblem,
    this.publisher,
    this.subject,
    this.issuer,
    this.thumbprint,
    this.notAfter,
    this.hasPrivateKey = false,
    this.codeSigning = false,
    this.trustedIn = const [],
    this.keyUsableHere = true,
    this.timestampServer,
    this.timestampProblem,
  });

  /// Why the properties file cannot sign, or null.
  final String? propertiesProblem;

  /// Why the certificate could not be opened, or null.
  final String? certificateProblem;

  /// The publisher the properties name.
  final String? publisher;

  /// The certificate's subject.
  final String? subject;

  /// Its issuer.
  final String? issuer;

  /// Its thumbprint.
  final String? thumbprint;

  /// Its expiry.
  final DateTime? notAfter;

  /// Whether the `.pfx` holds the private key.
  final bool hasPrivateKey;

  /// Whether it is for code signing (EKU 1.3.6.1.5.5.7.3.3).
  final bool codeSigning;

  /// The Trusted People stores holding it (`CurrentUser`, `LocalMachine`).
  final List<String> trustedIn;

  /// Whether this session can use the private key as `signtool` does (a
  /// key-authenticated SSH session cannot).
  final bool keyUsableHere;

  /// The timestamp server, or null when the properties turn it off.
  final String? timestampServer;

  /// Why the timestamp server did not answer, or null.
  final String? timestampProblem;
}

/// Windows PowerShell that opens the `.pfx` of `TSM_CHECK_PFX` with the
/// password of `TSM_CHECK_PFX_PASSWORD` (both in the environment, never on a
/// command line) and prints what it holds as JSON. The private key is held
/// in memory only (`EphemeralKeySet`): nothing is written to a key store,
/// which a session without a loaded profile (SSH) may not do. No double
/// quotes: the command line Windows hands PowerShell would mangle them.
const String secretsCertificateFactsScript = r'''
$ErrorActionPreference = 'Stop'
$c = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(
  $env:TSM_CHECK_PFX, $env:TSM_CHECK_PFX_PASSWORD, 'EphemeralKeySet')
$eku = @($c.Extensions | Where-Object { $_.Oid.Value -eq '2.5.29.37' } |
  ForEach-Object { $_.EnhancedKeyUsages } | ForEach-Object { $_.Value })
$trusted = @(foreach ($location in 'CurrentUser', 'LocalMachine') {
  $store = New-Object System.Security.Cryptography.X509Certificates.X509Store(
    'TrustedPeople', $location)
  $store.Open('ReadOnly')
  if ($store.Certificates.Find('FindByThumbprint', $c.Thumbprint, $false).Count) {
    $location
  }
  $store.Close()
})
# Whether this session can use the key as signtool does (imported into the
# user's key store): a key-authenticated SSH session has no DPAPI
# credentials and is refused.
$usable = $true
try {
  $k = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(
    $env:TSM_CHECK_PFX, $env:TSM_CHECK_PFX_PASSWORD, 'UserKeySet')
  $k.Dispose()
} catch {
  $usable = $false
}
[pscustomobject]@{
  subject = $c.Subject
  issuer = $c.Issuer
  thumbprint = $c.Thumbprint
  notAfter = $c.NotAfter.ToUniversalTime().ToString('o')
  hasPrivateKey = $c.HasPrivateKey
  codeSigning = ($eku -contains '1.3.6.1.5.5.7.3.3')
  trustedIn = $trusted
  keyUsableHere = $usable
} | ConvertTo-Json -Compress
$c.Dispose()
''';

/// Gathers the Windows facts from [environment] (`TSM_WINDOWS_SIGNING`).
Future<SecretsWindowsSigningFacts> secretsWindowsSigningFacts(
  Map<String, String> environment,
) async {
  final path = environment[secretsWindowsSigningVariable];
  final problem = secretsWindowsSigningProblem(path);
  if (problem != null) {
    return SecretsWindowsSigningFacts(propertiesProblem: problem);
  }
  final signing = secretsWindowsSigningOf(path!);
  final result = await Process.run(
    'powershell',
    const [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      secretsCertificateFactsScript,
    ],
    environment: secretsWindowsPowerShellEnvironment({
      'TSM_CHECK_PFX': signing.certificateFile,
      'TSM_CHECK_PFX_PASSWORD': signing.certificatePassword,
    }),
  );
  final timestampProblem = signing.timestampServer == null
      ? null
      : await secretsTimestampServerProblem(signing.timestampServer!);
  if (result.exitCode != 0) {
    return SecretsWindowsSigningFacts(
      propertiesProblem: null,
      certificateProblem:
          '${signing.certificateFile} does not open with its password: '
          '${'${result.stderr}'.trim().split('\n').first}',
      publisher: signing.publisher,
      timestampServer: signing.timestampServer,
      timestampProblem: timestampProblem,
    );
  }
  final json = jsonDecode('${result.stdout}'.trim()) as Map<String, Object?>;
  final trusted = json['trustedIn'];
  return SecretsWindowsSigningFacts(
    propertiesProblem: null,
    publisher: signing.publisher,
    subject: json['subject'] as String?,
    issuer: json['issuer'] as String?,
    thumbprint: json['thumbprint'] as String?,
    notAfter: DateTime.tryParse('${json['notAfter']}'),
    hasPrivateKey: json['hasPrivateKey'] == true,
    codeSigning: json['codeSigning'] == true,
    trustedIn: trusted is List
        ? trusted.cast<String>()
        : trusted is String
        ? [trusted]
        : const [],
    keyUsableHere: json['keyUsableHere'] != false,
    timestampServer: signing.timestampServer,
    timestampProblem: timestampProblem,
  );
}

/// Why the RFC 3161 server [url] does not answer, or null: any HTTP answer
/// counts (a server answers a plain GET with an error status).
Future<String?> secretsTimestampServerProblem(String url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close().timeout(const Duration(seconds: 15));
    await response.drain<void>();
    return null;
  } on Object catch (e) {
    return '$e';
  } finally {
    client.close(force: true);
  }
}

/// Judges the Windows [facts] at [now].
List<SecretsSigningFinding> secretsWindowsSigningFindings(
  SecretsWindowsSigningFacts facts,
  DateTime now,
) {
  const subject = 'Windows signing certificate';
  if (facts.propertiesProblem != null) {
    return [
      SecretsSigningFinding(subject, facts.propertiesProblem!, ok: false),
    ];
  }
  final findings = <SecretsSigningFinding>[];
  if (facts.certificateProblem != null) {
    findings.add(
      SecretsSigningFinding(subject, facts.certificateProblem!, ok: false),
    );
  } else {
    final self = facts.issuer == facts.subject ? ', self-signed' : '';
    findings
      ..add(
        secretsExpiryFinding(
          subject,
          facts.notAfter,
          now,
          extra: ' (${facts.subject}, ${facts.thumbprint}$self)',
        ),
      )
      ..addAll([
        if (!facts.hasPrivateKey)
          const SecretsSigningFinding(
            subject,
            'the .pfx holds no private key',
            ok: false,
          ),
        if (!facts.codeSigning)
          const SecretsSigningFinding(
            subject,
            'it is not for code signing (EKU 1.3.6.1.5.5.7.3.3)',
            ok: false,
          ),
        if (facts.subject != facts.publisher)
          SecretsSigningFinding(
            subject,
            'its subject ${facts.subject} is not the publisher '
            '${facts.publisher} the properties name',
            ok: false,
          ),
        if (!facts.keyUsableHere)
          const SecretsSigningFinding(
            'this session',
            'cannot use the private key as signtool does (a '
                'key-authenticated SSH session has no DPAPI credentials): run '
                ':release in a desktop session',
            warning: true,
          ),
        if (facts.trustedIn.isEmpty)
          const SecretsSigningFinding(
            'trust',
            'this machine does not trust it (no Trusted People store holds '
                'it): a package it signs installs only after '
                'windows/install_signing_certificate.ps1',
            warning: true,
          )
        else
          SecretsSigningFinding(
            'trust',
            'in Trusted People of ${facts.trustedIn.join(' and ')}',
          ),
      ]);
  }
  if (facts.timestampServer == null) {
    findings.add(
      const SecretsSigningFinding(
        'timestamp',
        'none (timestampServer=none): a signature ends with the certificate',
        warning: true,
      ),
    );
  } else if (facts.timestampProblem != null) {
    findings.add(
      SecretsSigningFinding(
        'timestamp',
        '${facts.timestampServer} does not answer: ${facts.timestampProblem}',
        ok: false,
      ),
    );
  } else {
    findings.add(
      SecretsSigningFinding('timestamp', '${facts.timestampServer} answers'),
    );
  }
  return findings;
}
