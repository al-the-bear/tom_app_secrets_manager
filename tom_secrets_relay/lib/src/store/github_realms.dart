// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** A `github` realm's backend and the check of its token
/// (protocol.md 6.20): the token must see the repository and write there,
/// shown by a short-lived branch made and deleted, as the service's
/// `token.set` checks a token.
library;

import 'package:http/http.dart' as http;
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

/// The prefix of the short-lived branch a token check makes and deletes,
/// the one the service's `token.set` check uses.
const String tomSecretsGitHubTokenCheckBranchPrefix = 'tsm-token-check-';

/// The token check against the GitHub API at [baseUrl] (GitHub Enterprise
/// Server has its own) over [httpClient] (a test's fake; default a client
/// of each check's own), by [GitHubTokenCheck.requireWrite]:
/// `token_refused` (GitHub refuses the token while the repository is read),
/// `token_no_access` (it does not see the repository, or GitHub answers its
/// read otherwise), `token_read_only` (no branch could be made with it), or
/// null — also when only the branch's deletion failed: the token could
/// write, which is what was asked. A failure to reach GitHub is thrown as
/// it was raised. [retryPolicy] retries what GitHub answers as passing (a
/// server error, a rate limit); default tom_github_api's.
TomSecretsGitHubTokenCheck tomSecretsGitHubTokenCheck({
  String baseUrl = 'https://api.github.com',
  http.Client? httpClient,
  GitHubRetryPolicy retryPolicy = const GitHubRetryPolicy(),
}) => (token, repository) async {
  final parts = repository.split('/');
  final transport = httpClient ?? http.Client();
  final recorder = _Recorder(transport);
  final check = GitHubTokenCheck(
    token: token,
    baseUrl: baseUrl,
    branchPrefix: tomSecretsGitHubTokenCheckBranchPrefix,
    httpClient: recorder,
    retryPolicy: retryPolicy,
  );
  try {
    await check.requireWrite(parts[0], parts[1]);
    return null;
  } on GitHubTokenCheckException catch (e) {
    if (recorder.failed case (final error, final stack)) {
      Error.throwWithStackTrace(error, stack);
    }
    // Which step GitHub answered decides, as each step's own refusal did.
    return switch (recorder.last?.method) {
      'DELETE' => null,
      'POST' => 'token_read_only',
      _ =>
        e.problem == GitHubTokenProblem.refused
            ? 'token_refused'
            : 'token_no_access',
    };
  } finally {
    if (httpClient == null) transport.close();
  }
};

/// The client a [GitHubTokenCheck] sends through, remembering the last
/// request and the error that kept it from GitHub.
final class _Recorder extends http.BaseClient {
  _Recorder(this._inner);

  final http.Client _inner;

  /// The last request sent.
  http.BaseRequest? last;

  /// The error sending [last] threw, with its stack.
  (Object, StackTrace)? failed;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    last = request;
    failed = null;
    try {
      return await _inner.send(request);
    } on Object catch (e, stack) {
      failed = (e, stack);
      rethrow;
    }
  }
}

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
