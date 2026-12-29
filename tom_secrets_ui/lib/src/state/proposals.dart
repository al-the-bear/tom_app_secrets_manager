// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Proposed logins (part-app, Proposals; BP-28, DP-43, DP-52): what the
/// browser extension saw submitted on a page, what git's credential helper
/// saw work, and **[D]** the password an office application saw open a file
/// (`office-credential-tsm store`, named by the file's key), arrive as the
/// service's `proposal` event (protocol.md 5.5). The app keeps them in memory only, until the user saves one as a
/// new login, updates an existing login with it, or drops it; the lock
/// forgets them.
library;

import 'package:flutter/foundation.dart';
import 'package:tom_secrets_client/tom_secrets_client.dart'
    show tomSecretsIsFileKey, tomSecretsOfficeModifyPasswordField;
import 'package:tom_secrets_core/tom_secrets_core.dart';

/// One proposed login.
@immutable
final class TomSecretsProposal {
  /// Proposal [id] of [url] with [userName] and [password], titled [title];
  /// **[D]** a file's password names [fileKey] (and [url] is the key).
  const TomSecretsProposal({
    required this.id,
    required this.url,
    required this.userName,
    required this.password,
    required this.title,
    required this.received,
    this.fileKey,
    this.toModify = false,
  });

  /// The proposal of the `proposal` [event] numbered [id], or null when it
  /// lacks the url, the user name or the password (**[D]** for a file: the
  /// file key, its name or the password).
  static TomSecretsProposal? fromEvent(
    Map<String, Object?> event,
    int id, {
    DateTime? now,
  }) {
    final fileKey = event['fileKey'];
    final password = event['password'];
    final title = event['title'];
    if (fileKey != null) {
      if (fileKey is! String ||
          !tomSecretsIsFileKey(fileKey) ||
          title is! String ||
          title.trim().isEmpty ||
          password is! String) {
        return null;
      }
      final userName = event['userName'];
      return TomSecretsProposal(
        id: id,
        url: fileKey,
        fileKey: fileKey,
        userName: userName is String ? userName : '',
        password: password,
        title: title.trim(),
        toModify: event['toModify'] == true,
        received: now ?? DateTime.now(),
      );
    }
    final url = event['url'];
    final userName = event['userName'];
    if (url is! String || userName is! String || password is! String) {
      return null;
    }
    return TomSecretsProposal(
      id: id,
      url: url,
      userName: userName,
      password: password,
      title: title is String && title.trim().isNotEmpty ? title.trim() : null,
      received: now ?? DateTime.now(),
    );
  }

  /// Its number in this app run.
  final int id;

  /// The page (the browser) or `https://<host>/` (git).
  final String url;

  /// The user name.
  final String userName;

  /// The password; held in memory only.
  final String password;

  /// The title the page or the tool gave, or null; **[D]** a file's name.
  final String? title;

  /// When it arrived.
  final DateTime received;

  /// **[D]** The key of the file the password opens (protocol.md 5.7), or
  /// null for a page's login.
  final String? fileKey;

  /// **[D]** Whether a file's password is the one to modify it (kept as
  /// `OfficeModifyPassword`).
  final bool toModify;

  /// **[D]** Whether it is a file's password.
  bool get isFile => fileKey != null;

  /// The field the password goes into: `Password`, or **[D]**
  /// `OfficeModifyPassword` for a file's password to modify.
  KdbxKey get passwordField => toModify
      ? KdbxKey(tomSecretsOfficeModifyPasswordField)
      : KdbxKeyCommon.PASSWORD;

  /// What a proposal proposed again replaces: the same site and user, or
  /// **[D]** the same file and password kind.
  String get replaces =>
      isFile ? 'file $fileKey $toModify' : 'site $site $userName';

  /// The site: the address's host, or the address as written; **[D]** a
  /// file's name.
  String get site {
    if (isFile) return title!;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host;
  }

  /// The title a new login gets: [title], else the site.
  String get suggestedTitle => title ?? site;

  /// The URL a new login stores: the page's origin (scheme and host, no
  /// path or query, which may carry tokens); **[D]** a file's key.
  String get entryUrl {
    if (isFile) return fileKey!;
    final u = Uri.tryParse(url);
    if (u == null || u.host.isEmpty) return url;
    return Uri(
      scheme: u.scheme,
      host: u.host,
      port: u.hasPort ? u.port : null,
    ).toString();
  }
}

/// A login the proposal may update: an entry of a writable vault whose URLs
/// match the proposal's page and whose user name is the proposal's.
typedef TomSecretsProposalMatch = ({
  String store,
  KdbxUuid uuid,
  String title,
  String matchedUrl,
  bool samePassword,
});

/// The logins of [entries] that [proposal] would update (same user name,
/// URL matching by 5.7), the exact host first. **[D]** For a file's
/// password: the logins naming the file, then those titled with the file's
/// name (whose update adds the file's key).
List<TomSecretsProposalMatch> tomSecretsProposalMatches(
  TomSecretsProposal proposal,
  Iterable<TomSecretsIndexedEntry> entries,
) => proposal.isFile
    ? _fileMatches(proposal, entries)
    : [
        for (final m in tomSecretsMatchLogins(entries, proposal.url))
          if (m.userName == proposal.userName)
            (
              store: m.entry.store,
              uuid: m.entry.entry.uuid,
              title: m.title,
              matchedUrl: m.matchedUrl,
              samePassword:
                  m.entry.entry.getString(KdbxKeyCommon.PASSWORD)?.getText() ==
                  proposal.password,
            ),
      ];

List<TomSecretsProposalMatch> _fileMatches(
  TomSecretsProposal proposal,
  Iterable<TomSecretsIndexedEntry> entries,
) {
  final out = <TomSecretsProposalMatch>[];
  final seen = <String>{};
  TomSecretsProposalMatch match(TomSecretsIndexedEntry e, String matched) => (
    store: e.store,
    uuid: e.entry.uuid,
    title: e.entry.label ?? '',
    matchedUrl: matched,
    samePassword:
        e.entry.getString(proposal.passwordField)?.getText() ==
        proposal.password,
  );
  for (final m in tomSecretsMatchFileLogins(entries, proposal.fileKey!)) {
    if (seen.add('${m.entry.store}/${m.entry.uuid}')) {
      out.add(match(m.entry, m.matchedUrl));
    }
  }
  final name = proposal.title!.toLowerCase();
  for (final e in entries) {
    if (e.isOverlay || (e.entry.label ?? '').trim().toLowerCase() != name) {
      continue;
    }
    final type = TomSecretsEntryType.of(
      e.entry.getString(TomSecretsEntryFields.type)?.getText(),
    );
    if (type != TomSecretsEntryType.login) continue;
    if (seen.add('${e.store}/${e.uuid}')) out.add(match(e, ''));
  }
  return out;
}

/// Writes [proposal] into [entry] as a new login: title, user name,
/// password (protected) and the page's origin as its URL.
void tomSecretsFillFromProposal(
  KdbxEntry entry,
  TomSecretsProposal proposal, {
  String? title,
}) {
  entry
    ..label = (title == null || title.trim().isEmpty)
        ? proposal.suggestedTitle
        : title.trim()
    ..setString(KdbxKeyCommon.USER_NAME, PlainValue(proposal.userName))
    ..setString(
      proposal.passwordField,
      ProtectedValue.fromString(proposal.password),
    )
    ..setString(KdbxKeyCommon.URL, PlainValue(proposal.entryUrl));
}

/// Updates [entry] with [proposal]'s password; the entry as it was goes to
/// its history (the store's first change of an entry since the file was
/// read pushes it), so Restore in the editor brings it back. **[D]** A
/// file's password goes into its field (`OfficeModifyPassword` for the
/// password to modify), and the file's key is added to the entry's URLs
/// when it does not name the file yet: into `URL` when that is empty, else
/// the next free `KP2A_URL_<n>`.
void tomSecretsApplyProposal(KdbxEntry entry, TomSecretsProposal proposal) {
  entry.setString(
    proposal.passwordField,
    ProtectedValue.fromString(proposal.password),
  );
  final key = proposal.fileKey;
  if (key == null || tomSecretsEntryUrls(entry).contains(key)) return;
  final url = entry.getString(KdbxKeyCommon.URL)?.getText()?.trim() ?? '';
  if (url.isEmpty) {
    entry.setString(KdbxKeyCommon.URL, PlainValue(key));
    return;
  }
  var n = 1;
  while (entry.getString(
        KdbxKey('${TomSecretsEntryFields.extraUrlPrefix}_$n'),
      ) !=
      null) {
    n++;
  }
  entry.setString(
    KdbxKey('${TomSecretsEntryFields.extraUrlPrefix}_$n'),
    PlainValue(key),
  );
}
