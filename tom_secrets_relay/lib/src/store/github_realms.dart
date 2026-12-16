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

/// **[D]** The commits of a repository's default branch over [clients] and
/// the realm's token: walked from the head through every parent, at most
/// [limit] (protocol.md 6.20: the history a migration leaves behind); null
/// when GitHub cannot be asked.
Future<int?> tomSecretsGitHubCommitCount(
  GitHubApiClient client,
  String repository, {
  int limit = 1000,
}) async {
  final parts = repository.split('/');
  try {
    final branch = await client.getDefaultBranch(
      repoSlug: '${parts[0]}/${parts[1]}',
    );
    final head = (await client.git.getRef(
      owner: parts[0],
      repo: parts[1],
      ref: 'heads/$branch',
    )).sha;
    final seen = <String>{};
    final queue = [head];
    while (queue.isNotEmpty && seen.length < limit) {
      final sha = queue.removeLast();
      if (!seen.add(sha)) continue;
      final commit = await client.git.getCommit(
        owner: parts[0],
        repo: parts[1],
        sha: sha,
      );
      queue.addAll(commit.parentShas.where((p) => !seen.contains(p)));
    }
    return seen.length;
  } on GitHubException {
    return null;
  }
}

/// **[D]** The head of a repository's default branch, asked conditionally
/// (`If-None-Match`): a branch that has not moved answers `304` and costs
/// no rate-limit quota (protocol.md 6.20, the server watching a realm's
/// repository under parallel access).
final class TomSecretsGitHubHeadProbe {
  /// The probe of [repository] (`owner/name[/folder]`) over [client].
  TomSecretsGitHubHeadProbe(this.client, this.repository);

  /// The GitHub API client with the realm's token.
  final GitHubApiClient client;

  /// The repository.
  final String repository;

  String? _etag;
  String? _branch;
  String? _head;

  /// The commit the branch is at now (the last one known when it did not
  /// move), or null when GitHub cannot be asked.
  Future<String?> head() async {
    final parts = repository.split('/');
    try {
      _branch ??= await client.getDefaultBranch(
        repoSlug: '${parts[0]}/${parts[1]}',
      );
      final answer = await client.git.getRefConditional(
        owner: parts[0],
        repo: parts[1],
        ref: 'heads/$_branch',
        ifNoneMatch: _etag,
      );
      _etag = answer.etag ?? _etag;
      if (!answer.notModified) _head = answer.value!.sha;
      return _head;
    } on GitHubException {
      return null;
    }
  }
}
