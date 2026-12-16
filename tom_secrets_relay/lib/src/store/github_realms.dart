// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A `github` realm's backend and the check of its token
/// (protocol.md 6.20): the token must see the repository and write there,
/// shown by a short-lived branch made and deleted, as the service's
/// `token.set` checks a token.
library;

import 'dart:math';

import 'package:tom_core_storage/github.dart' show TomGitHubStorage;
import 'package:tom_github_api/tom_github_api.dart';

import 'store_service.dart';

/// Builds a GitHub API client for [token].
typedef TomSecretsGitHubClientFactory = GitHubApiClient Function(String token);

/// The real GitHub API.
GitHubApiClient tomSecretsGitHubClient(String token) =>
    GitHubApiClient(token: token);

/// The storage factory over [clients].
TomSecretsGitHubStorageFactory tomSecretsGitHubStorage(
  TomSecretsGitHubClientFactory clients,
) =>
    (token) => TomGitHubStorage.withClient(clients(token));

/// The token check over [clients]: `token_refused` (GitHub refuses the
/// token), `token_no_access` (it does not see the repository),
/// `token_read_only` (no branch could be made with it), or null.
TomSecretsGitHubTokenCheck tomSecretsGitHubTokenCheck(
  TomSecretsGitHubClientFactory clients,
) => (token, repository) async {
  final parts = repository.split('/');
  final client = clients(token);
  final String sha;
  try {
    final branch = await client.getDefaultBranch(repoSlug: repository);
    sha = (await client.git.getRef(
      owner: parts[0],
      repo: parts[1],
      ref: 'heads/$branch',
    )).sha;
  } on GitHubException catch (e) {
    return e.statusCode == 401 ? 'token_refused' : 'token_no_access';
  }
  final rnd = Random.secure();
  final name =
      'heads/tsm-token-check-${List.generate(8, (_) => rnd.nextInt(16).toRadixString(16)).join()}';
  try {
    await client.git.createRef(
      owner: parts[0],
      repo: parts[1],
      ref: name,
      sha: sha,
    );
  } on GitHubException {
    return 'token_read_only';
  }
  try {
    await client.git.deleteRef(owner: parts[0], repo: parts[1], ref: name);
  } on GitHubException {
    // The branch stays; the token could write, which is what was asked.
  }
  return null;
};
