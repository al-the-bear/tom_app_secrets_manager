// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A server machine's own GitHub token (protocol.md 6.14): what it must
/// reach, the check and keeping by the service (`host.token.set`), and the
/// problems it may report, worded for the user.
library;

import 'dart:convert';

import 'package:tom_secrets_client/admin.dart' show TomSecretsAdminException;

import 'service_connection.dart';
import 'text_ref.dart';

/// The repositories (`owner/name`) a server's token must reach: those of
/// its vault [locators] and of its [control] location that are on GitHub,
/// sorted, each once.
List<String> tomSecretsServerTokenRepositories(
  Iterable<String> locators, {
  String? control,
}) {
  final slug = RegExp(r'^github:([A-Za-z0-9-]+/[A-Za-z0-9._-]+)');
  return {
    for (final l in [...locators, ?control])
      if (slug.firstMatch(l) case final m?) m[1]!,
  }.toList()..sort();
}

/// What the server [host]'s token must reach and whether the server is
/// read-only, from its key file (`host.keys.get`).
Future<({List<String> repositories, bool readOnly})>
tomSecretsServerTokenTarget(
  TomSecretsServiceConnection connection,
  String host,
) async {
  final answer = await connection.request('host.keys.get', {'host': host});
  final server = (answer['server'] as Map?) ?? const {};
  return (
    repositories: tomSecretsServerTokenRepositories([
      for (final v in (answer['vaults'] as List? ?? const []).cast<Map>())
        '${v['locator']}',
    ], control: server['control'] as String?),
    readOnly: server['readOnly'] != false,
  );
}

/// What the service answered about a token it checked (and kept).
final class TomSecretsServerTokenKept {
  /// The answer of `host.token.set`.
  const TomSecretsServerTokenKept({
    required this.repositories,
    required this.readOnly,
    this.expires,
    this.beyond = const [],
    this.version,
  });

  /// The answer as `host.token.set` gives it.
  factory TomSecretsServerTokenKept.fromJson(Map<String, Object?> json) =>
      TomSecretsServerTokenKept(
        repositories: [
          for (final r in (json['repositories'] as List? ?? const [])) '$r',
        ],
        readOnly: json['readOnly'] != false,
        expires: DateTime.tryParse('${json['expires']}'),
        beyond: [for (final r in (json['beyond'] as List? ?? const [])) '$r'],
        version: json['version'] as int?,
      );

  /// The repositories it reaches.
  final List<String> repositories;

  /// Whether it cannot write.
  final bool readOnly;

  /// When it expires, or null.
  final DateTime? expires;

  /// The repositories GitHub lists for it beyond those it needs.
  final List<String> beyond;

  /// The key file's version it was written at (null: only checked).
  final int? version;
}

/// Checks [token] for the server [host] and, unless [check], writes it into
/// its key file (`host.token.set`, sealed under the bundle key). With
/// [check], [repositories] and [readOnly] say what it must reach (a server
/// being paired, not a server yet). Throws [TomSecretsAdminException]
/// (`malformed` reason `token` with `problem`; see
/// [tomSecretsServerTokenProblem]).
Future<TomSecretsServerTokenKept> tomSecretsKeepServerToken(
  TomSecretsServiceConnection connection,
  String host,
  String token, {
  bool allowWrite = false,
  bool check = false,
  List<String>? repositories,
  bool? readOnly,
}) async => TomSecretsServerTokenKept.fromJson(
  await connection.requestSealed(
    'host.token.set',
    fields: {
      'host': host,
      if (allowWrite) 'allowWrite': true,
      if (check) 'check': true,
      'repositories': ?repositories,
      'readOnly': ?readOnly,
    },
    sealed: {'token': utf8.encode(token)},
  ),
);

/// Why the service refused a server's token, for the user: the problem
/// `host.token.set` named (protocol.md 6.14), or null for another error.
TomSecretsTextRef? tomSecretsServerTokenProblem(TomSecretsAdminException e) {
  if (e.kind != 'malformed' || e.details['reason'] != 'token') return null;
  final repositories = [
    for (final r in (e.details['repositories'] as List? ?? const [])) '$r',
  ];
  return switch (e.details['problem']) {
    'token_missing_repository' => tomSecretsRef(
      'serverToken.problems.missingRepositoryMessage',
      params: {'repositories': repositories},
    ),
    'token_reaches_primary' => tomSecretsRef(
      'serverToken.problems.reachesPrimaryMessage',
      params: {'repositories': repositories},
    ),
    'token_writes' => tomSecretsRef('serverToken.problems.writesMessage'),
    'token_cannot_write' => tomSecretsRef(
      'serverToken.problems.cannotWriteMessage',
    ),
    _ => tomSecretsLiteral(e.message),
  };
}
