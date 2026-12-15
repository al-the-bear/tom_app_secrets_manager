// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Remote admin on the desktop (protocol.md 6.9): the services on other
/// machines this app device is paired with, and the host that administers
/// one over the admin link.
///
/// - This app device's admin link key is kept in the OS keychain
///   ([tomSecretsRemoteAdminKeyHandle]); pairing needs one.
/// - The services paired (name, address, identity key, link key) are kept
///   in the app's preferences ([TomSecretsDesktopRemoteServices.key]): only
///   public keys.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_core_storage/settings.dart'
    show TomSecretStore, TomSecretStoreException;
import 'package:tom_secrets_client/admin.dart';
import 'package:tom_secrets_core/tom_secrets_core.dart'
    show
        TomSecretsAdminLink,
        TomSecretsFirstRun,
        TomSecretsLinkException,
        TomSecretsLinkKey,
        TomSecretsLinkPublicKey,
        TomSecretsPairingCode,
        TomSecretsPairingException,
        TomSecretsPairingFailure,
        TomSecretsPqcIdentityCrypto,
        tomSecretsReceiveRemoteAdminPairingAt;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'service_host.dart'
    show TomSecretsAdminClientChannel, tomSecretsAppClient;

/// The keychain handle of this app device's admin link key.
const String tomSecretsRemoteAdminKeyHandle = 'tsm.remote-admin.link-key';

/// A remote service as the app keeps it: [TomSecretsRemoteService] with
/// its keys.
final class TomSecretsRemoteServiceRecord {
  /// The record.
  const TomSecretsRemoteServiceRecord({
    required this.info,
    required this.device,
    required this.identityKey,
    required this.linkKey,
  });

  /// From [toJson], or null when it cannot be read.
  static TomSecretsRemoteServiceRecord? fromJson(Object? json) {
    if (json is! Map) return null;
    try {
      final identityKey = base64.decode(json['identityKey'] as String);
      return TomSecretsRemoteServiceRecord(
        info: TomSecretsRemoteService(
          id: json['id'] as String,
          service: json['service'] as String,
          address: json['address'] as String,
          words: tomSecretsIdentityWords(identityKey),
          pairedAt: DateTime.parse(json['pairedAt'] as String),
        ),
        device: json['device'] as String,
        identityKey: identityKey,
        linkKey: TomSecretsLinkPublicKey.fromJson(
          (json['linkKey'] as Map).cast(),
        ),
      );
    } on Object {
      return null;
    }
  }

  /// What the choice shows.
  final TomSecretsRemoteService info;

  /// The name this app device paired under.
  final String device;

  /// The service's public identity key (pinned at the pairing).
  final Uint8List identityKey;

  /// The service's public admin link key.
  final TomSecretsLinkPublicKey linkKey;

  /// Its preferences entry.
  Map<String, Object?> toJson() => {
    'id': info.id,
    'service': info.service,
    'address': info.address,
    'pairedAt': info.pairedAt.toUtc().toIso8601String(),
    'device': device,
    'identityKey': base64.encode(identityKey),
    'linkKey': linkKey.toJson(),
  };
}

/// The desktop's [TomSecretsRemoteServices].
final class TomSecretsDesktopRemoteServices
    implements TomSecretsRemoteServices {
  /// The remote services kept in [preferences], this device's link key in
  /// [keychain] (null: none answers, nothing can be paired), its name
  /// [device] (default the host name). Its texts and those of its hosts
  /// ([TomSecretsRemoteServiceHost]) are read under the scope current now
  /// (the app constructs it in `tomSecretsDesktopScope`), or by [texts].
  TomSecretsDesktopRemoteServices({
    required this.preferences,
    required this.keychain,
    String? device,
    DateTime Function()? clock,
    TomTexts? texts,
  }) : device = device ?? Platform.localHostname.split('.').first,
       texts = texts ?? TomTexts(),
       _clock = clock ?? DateTime.now;

  /// Reads the texts of pairing and of the remote services' hosts
  /// (`remoteService.*`).
  final TomTexts texts;

  /// The preferences key of the services paired (a JSON list).
  static const String key = 'service.remotes';

  /// Where the records are kept.
  final TomSecretsPreferences preferences;

  /// Where this device's link key is kept.
  final Future<TomSecretStore?> Function() keychain;

  /// This app device's name, as the services record it.
  final String device;

  final DateTime Function() _clock;
  TomSecretsLinkKey? _linkKey;

  /// The records.
  List<TomSecretsRemoteServiceRecord> get records {
    final raw = preferences.read(key);
    if (raw == null) return const [];
    try {
      final json = jsonDecode(raw);
      if (json is! List) return const [];
      return [for (final e in json) ?TomSecretsRemoteServiceRecord.fromJson(e)];
    } on FormatException {
      return const [];
    }
  }

  /// The record of [id], or null.
  TomSecretsRemoteServiceRecord? record(String id) =>
      records.where((r) => r.info.id == id).firstOrNull;

  @override
  List<TomSecretsRemoteService> get services => [
    for (final r in records) r.info,
  ];

  Future<void> _write(List<TomSecretsRemoteServiceRecord> records) =>
      preferences.write(key, jsonEncode([for (final r in records) r.toJson()]));

  /// This app device's admin link key, made and kept at the first pairing;
  /// null when the keychain does not answer.
  Future<TomSecretsLinkKey?> linkKey({bool create = false}) async {
    final known = _linkKey;
    if (known != null) return known;
    final store = await keychain();
    if (store == null) return null;
    String? text;
    try {
      text = await store.read(tomSecretsRemoteAdminKeyHandle);
    } on TomSecretStoreException {
      return null;
    }
    Uint8List x25519;
    Uint8List mlKem;
    if (text != null) {
      final json = jsonDecode(text) as Map;
      x25519 = base64.decode(json['x25519Seed'] as String);
      mlKem = base64.decode(json['mlKemSeed'] as String);
    } else {
      if (!create) return null;
      x25519 = tomSecretsRandomBytes(32);
      mlKem = tomSecretsRandomBytes(64);
      await store.write(
        tomSecretsRemoteAdminKeyHandle,
        jsonEncode({
          'x25519Seed': base64.encode(x25519),
          'mlKemSeed': base64.encode(mlKem),
        }),
      );
    }
    return _linkKey = await TomSecretsLinkKey.fromSeeds(x25519, mlKem);
  }

  @override
  Future<TomSecretsRemoteService> pair(String address, String code) async {
    final at = tomSecretsSplitAddress(address);
    if (at == null || at.port < 1) {
      throw TomSecretsRemotePairingException(
        texts.text(
          'remoteService.addressMessage.text',
          params: {'address': address},
        ),
      );
    }
    final TomSecretsPairingCode parsed;
    try {
      parsed = TomSecretsPairingCode.parse(code);
    } on FormatException {
      throw TomSecretsRemotePairingException(
        texts.text('remoteService.codeMessage.text', params: {'code': code}),
      );
    }
    final me = await linkKey(create: true);
    if (me == null) {
      throw TomSecretsRemotePairingException(
        texts.text('remoteService.keychainMessage.text'),
      );
    }
    final paired = await () async {
      try {
        return await tomSecretsReceiveRemoteAdminPairingAt(
          at.host,
          at.port,
          code: parsed,
          device: device,
          linkKey: me.publicKey,
        );
      } on TomSecretsPairingException catch (e) {
        throw TomSecretsRemotePairingException(switch (e.failure) {
          TomSecretsPairingFailure.wrongCode => texts.text(
            'remoteService.wrongCodeMessage.text',
          ),
          TomSecretsPairingFailure.closed => texts.text(
            'remoteService.closedMessage.text',
            params: {'address': address, 'error': e.message},
          ),
          _ => texts.text(
            'remoteService.pairingFailedMessage.text',
            params: {'error': e.message},
          ),
        });
      }
    }();
    final address0 =
        '${at.host.contains(':') ? '[${at.host}]' : at.host}:'
        '${at.port}';
    final kept = records;
    // Paired again with the same service at the same address: its entry
    // is replaced.
    final same = kept
        .where(
          (r) =>
              r.info.address == address0 &&
              _equal(r.identityKey, paired.identityKey),
        )
        .firstOrNull;
    final now = _clock().toUtc();
    final record = TomSecretsRemoteServiceRecord(
      info: TomSecretsRemoteService(
        id: same?.info.id ?? 'r${now.microsecondsSinceEpoch.toRadixString(36)}',
        service: paired.service,
        address: address0,
        words: tomSecretsIdentityWords(paired.identityKey),
        pairedAt: now,
      ),
      device: device,
      identityKey: paired.identityKey,
      linkKey: paired.linkKey,
    );
    await _write([
      for (final r in kept)
        if (r.info.id != record.info.id) r,
      record,
    ]);
    return record.info;
  }

  @override
  Future<void> forget(String id) async {
    final record = this.record(id);
    if (record == null) return;
    // Revoked there when it can be reached now; forgotten here either way.
    try {
      final admin = await TomSecretsRemoteServiceHost(
        this,
        id,
      ).connect().timeout(const Duration(seconds: 10));
      try {
        await admin.request('remote.revoke', {'device': record.device});
      } finally {
        await admin.close();
      }
    } on Object {
      // Unreachable, or revoked already: the user revokes it there with
      // tsm remote revoke if it comes back.
    }
    await _write([
      for (final r in records)
        if (r.info.id != id) r,
    ]);
  }

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// The [TomSecretsServiceHost] of a remote service: attaching opens the
/// admin link to it and runs the admin protocol inside, checking the
/// identity key pinned at the pairing. A remote service is not started or
/// claimed from here, and has no First run: it is unlocked.
final class TomSecretsRemoteServiceHost implements TomSecretsServiceHost {
  /// The host of the remote service [id] of [remotes].
  TomSecretsRemoteServiceHost(this.remotes, this.id);

  /// The remote services.
  final TomSecretsDesktopRemoteServices remotes;

  /// Which.
  final String id;

  /// Opens the admin link and authenticates: the admin client. Throws
  /// [TomSecretsLinkException] or [TomSecretsAdminException].
  Future<TomSecretsAdminClient> connect() async {
    final record = remotes.record(id);
    if (record == null) {
      throw TomSecretsLinkException(
        remotes.texts.text('remoteService.notPairedMessage.text'),
      );
    }
    final me = await remotes.linkKey();
    if (me == null) {
      throw TomSecretsLinkException(
        remotes.texts.text('remoteService.noLinkKeyMessage.text'),
      );
    }
    final at = tomSecretsSplitAddress(record.info.address)!;
    final link = await TomSecretsAdminLink.connectTo(
      at.host,
      at.port,
      me: me,
      serviceKey: record.linkKey,
      device: record.device,
    );
    return TomSecretsAdminClient.overChannel(
      link,
      link.adminKey,
      identity: record.identityKey,
      crypto: const TomSecretsPqcIdentityCrypto(),
      client: tomSecretsAppClient,
    );
  }

  @override
  Future<TomSecretsAttach> attach() async {
    // Without a record the texts say "its address".
    final address = remotes.record(id)?.info.address;
    final texts = remotes.texts;
    try {
      return TomSecretsAttached(TomSecretsAdminClientChannel(await connect()));
    } on TomSecretsLinkException catch (e) {
      return TomSecretsServiceStartFailed(
        texts.text(
          'remoteService.linkRefusedMessage.text',
          params: {'address': address, 'error': e.message},
        ),
      );
    } on TomSecretsAdminException catch (e) {
      if (e.kind == tomSecretsServiceKeyChanged ||
          e.kind == 'service_impostor') {
        return TomSecretsServiceKeyChanged(
          texts.text(
            'remoteService.identityChangedMessage.text',
            params: {'address': address, 'error': e.message},
          ),
        );
      }
      return TomSecretsServiceStartFailed(
        texts.text(
          'remoteService.refusedMessage.text',
          params: {'address': address, 'error': e.message},
        ),
      );
    }
  }

  @override
  Future<TomSecretsAttach> start() => attach();

  @override
  Future<TomSecretsAttach> claim(String password, {Uint8List? keyFile}) async =>
      TomSecretsCannotStart(
        remotes.texts.text('remoteService.claimMessage.text'),
      );

  @override
  Future<TomSecretsFirstRun> firstRun() => throw UnsupportedError(
    'a remote service is set up on its own machine (tsm pair)',
  );

  @override
  Future<void> serviceStopped() async {}
}
