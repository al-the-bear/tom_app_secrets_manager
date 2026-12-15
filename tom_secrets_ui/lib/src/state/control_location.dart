// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// A server's control location as the app chooses it (protocol.md 6.14):
/// the layout, the repository (one of the vault repositories, another, or
/// one created on GitHub, private and with Actions off) and a folder in
/// it.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_secrets_core/tom_secrets_core.dart';

/// What the control-location dialog answers.
final class TomSecretsControlChoice {
  /// [layout] with its [control] location; [token] the GitHub token the
  /// approvers keep for a control repository that holds no vault (null:
  /// they have one already).
  const TomSecretsControlChoice({
    required this.layout,
    required this.control,
    this.token,
  });

  /// The layout chosen.
  final TomSecretsServerLayout layout;

  /// The control location (`github:<owner>/<repository>[/<folder>]`).
  final String control;

  /// The token for its repository, to be kept in the primary.
  final String? token;

  /// The repository (`owner/repository`) of [control].
  String? get repository => tomSecretsControlRepository(control);
}

/// The layout recommended (security.md): one repository per server type
/// (L2) when [severalInstances] of one application share their vaults,
/// else one repository per server (L1).
TomSecretsServerLayout tomSecretsRecommendedLayout({
  required bool severalInstances,
}) => severalInstances
    ? TomSecretsServerLayout.perType
    : TomSecretsServerLayout.perServer;

/// The control location in [repository] (`owner/name`), in [folder] when
/// one is given (slashes trimmed). Throws [TomSecretsLocatorException] for
/// a repository or folder no control location has.
String tomSecretsControlLocationIn(String repository, {String folder = ''}) {
  final slug = repository.trim();
  if (!RegExp(r'^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$').hasMatch(slug)) {
    throw TomSecretsLocatorException(
      'name the repository as owner/name, not "$repository"',
    );
  }
  final path = folder.trim().replaceAll(RegExp(r'^/+|/+$'), '');
  return tomSecretsCheckControlLocation(
    path.isEmpty ? 'github:$slug' : 'github:$slug/$path',
  );
}

/// The `github:` repositories (`owner/name`) of the vault locators
/// [locators], sorted, each once: what a control location may be put in.
List<String> tomSecretsVaultRepositories(Iterable<String> locators) => {
  for (final l in locators)
    if (_parse(l) case TomSecretsGitHubLocator(:final repositorySlug))
      repositorySlug,
}.toList()..sort();

TomSecretsVaultLocator? _parse(String locator) {
  try {
    return TomSecretsVaultLocator.parse(locator);
  } on TomSecretsLocatorException {
    return null;
  }
}

/// Why a repository could not be created.
final class TomSecretsRepositoryCreateException implements Exception {
  /// A refusal with GitHub's [status] and [message].
  const TomSecretsRepositoryCreateException(this.status, this.message);

  /// The HTTP status GitHub answered.
  final int status;

  /// What GitHub said.
  final String message;

  @override
  String toString() => 'TomSecretsRepositoryCreateException($status): $message';
}

/// Creates a control repository on GitHub with a pasted token: private,
/// with a first commit (a repository without one takes no file), and with
/// GitHub Actions switched off (no CI on GitHub).
final class TomSecretsRepositoryCreator {
  /// A creator over [client] against [baseUrl] (GitHub's API).
  TomSecretsRepositoryCreator({
    http.Client? client,
    this.baseUrl = 'https://api.github.com',
  }) : _client = client ?? http.Client();

  final http.Client _client;

  /// GitHub's API.
  final String baseUrl;

  /// Creates `name` for the token's own account ([owner] null or the
  /// token's user) or in the organisation [owner]; answers its
  /// `owner/name`. Throws [TomSecretsRepositoryCreateException].
  Future<String> create({
    required String name,
    required String token,
    String? owner,
  }) async {
    final headers = {
      'Authorization': 'Bearer $token',
      'Accept': 'application/vnd.github+json',
      'X-GitHub-Api-Version': '2022-11-28',
    };
    final user = await _client.get(
      Uri.parse('$baseUrl/user'),
      headers: headers,
    );
    _check(user, 200);
    final login = '${(jsonDecode(user.body) as Map)['login']}';
    final organisation = owner != null && owner != login;
    final created = await _client.post(
      Uri.parse(
        organisation ? '$baseUrl/orgs/$owner/repos' : '$baseUrl/user/repos',
      ),
      headers: headers,
      body: jsonEncode({
        'name': name,
        'private': true,
        'auto_init': true,
        'description': 'Tom Secrets Manager: control files of servers',
      }),
    );
    _check(created, 201);
    final slug = '${(jsonDecode(created.body) as Map)['full_name']}';
    final actions = await _client.put(
      Uri.parse('$baseUrl/repos/$slug/actions/permissions'),
      headers: headers,
      body: jsonEncode({'enabled': false}),
    );
    _check(actions, 204);
    return slug;
  }

  static void _check(http.Response r, int expected) {
    if (r.statusCode == expected) return;
    String message;
    try {
      message = '${(jsonDecode(r.body) as Map)['message']}';
    } on Object {
      message = r.reasonPhrase ?? 'GitHub refused it';
    }
    throw TomSecretsRepositoryCreateException(r.statusCode, message);
  }
}
