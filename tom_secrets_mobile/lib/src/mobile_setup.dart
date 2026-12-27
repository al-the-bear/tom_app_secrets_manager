// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Setting a phone or tablet up (part-mobile, Receiving keys by pairing):
/// the pairing with a desktop app delivers the vault locators, the key files
/// and repository keys of the vaults the user picked there, and the phone's
/// own GitHub token; they go into the keychain (the keys, the tokens) and
/// the device preferences (the primary's locator, the device name). The
/// master password never travels: the user types it once on the phone. A
/// primary without key file and outer key can also be set up by hand, its
/// locator and a token pasted: the place is checked first, an existing
/// vault there is opened, and a free place gets a new primary made on the
/// phone (a phone without a desktop).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:tom_core_storage/settings.dart' show TomSecretStore;
import 'package:tom_secrets_core/tom_secrets_core.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show tomSecretsRef, TomSecretsPreferences, TomSecretsTextRef;

import 'mobile_engine.dart';

/// A setup by hand refused before GitHub is asked (an [ArgumentError]):
/// [text] says why to the user (a text of the phone package, rendered
/// where it is shown), [message] is the developer message.
final class TomSecretsMobileSetupException extends ArgumentError {
  /// The refusal: the developer [message] and the user's [text].
  TomSecretsMobileSetupException(String super.message, this.text);

  /// Why, for the user.
  final TomSecretsTextRef text;
}

/// The phone's setup: where its primary is, what it is called.
final class TomSecretsMobileSetup {
  /// The setup kept in [preferences] and [keychain]; GitHub at
  /// [githubBaseUrl] through [httpClient] (tests).
  TomSecretsMobileSetup({
    required this.preferences,
    required this.keychain,
    this.platform,
    this.httpClient,
    this.githubBaseUrl = 'https://api.github.com',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// `ios` or `android`, named in a primary made here, or null.
  final String? platform;

  final DateTime Function() _clock;

  /// The HTTP client GitHub is reached through, or null for a new one.
  final http.Client? httpClient;

  /// GitHub's API.
  final String githubBaseUrl;

  /// The device preferences.
  final TomSecretsPreferences preferences;

  /// The keychain.
  final TomSecretStore keychain;

  /// The primary's locator, or null before the setup.
  String? get primaryLocator => preferences.read(TomSecretsMobileKeys.primary);

  /// This device's name, or null before the setup.
  String? get device => preferences.read(TomSecretsMobileKeys.device);

  /// Whether the phone is set up.
  bool get isSetUp => primaryLocator != null && device != null;

  /// Keeps what [bundle] delivered as device [device]: every vault's key
  /// file and repository key, every token, then the primary's locator; and
  /// [ownTokens], the tokens this phone brought itself (by `owner/name`, a
  /// pairing through a GitHub relay, part-relay), for the repositories the
  /// bundle carries no token for. Throws [ArgumentError] for a bundle
  /// without the primary (refused before by
  /// `tomSecretsReceivePairingForSetup`).
  ///
  /// **[C]** [slotSecret], this phone's slot secret (base64, the trust the
  /// pairing made), goes into the keychain: format-2 vaults open with it
  ///.
  Future<void> applyPairing(
    TomSecretsPairingBundle bundle, {
    required String device,
    Map<String, String> ownTokens = const {},
    String? slotSecret,
    TomSecretsServerRealm? serverRealm,
  }) async {
    final primary = bundle.vaults.where((v) => v.primary).firstOrNull;
    if (primary == null) {
      throw ArgumentError('the bundle carries no primary vault');
    }
    for (final v in bundle.vaults) {
      final locator = TomSecretsVaultLocator.parse(v.locator);
      final keyFile = v.keyFile;
      if (keyFile != null) {
        await keychain.write(locator.keyFileHandle, base64.encode(keyFile));
      }
      final repositoryKey = v.repositoryKey;
      if (repositoryKey != null) {
        await keychain.write(locator.repositoryKeyHandle, repositoryKey);
      }
    }
    final settings = TomSecretsMobileSettings(preferences);
    final expiries = {...settings.pairedTokenExpiries};
    for (final t in bundle.tokens) {
      final [owner, repository] = t.repository.split('/');
      await keychain.write(
        tomSecretsGitHubTokenHandle(owner, repository),
        t.token,
      );
      final expires = t.expires;
      if (expires != null) {
        expiries[t.repository] = expires;
      } else {
        expiries.remove(t.repository);
      }
    }
    for (final MapEntry(key: slug, value: token) in ownTokens.entries) {
      if (bundle.tokens.any((t) => t.repository == slug)) continue;
      final [owner, repository] = slug.split('/');
      await keychain.write(
        tomSecretsGitHubTokenHandle(owner, repository),
        token,
      );
      expiries.remove(slug);
    }
    await settings.setPairedTokenExpiries(expiries);
    if (slotSecret != null) {
      await keychain.write(tomSecretsSlotKeyHandle(device), slotSecret);
    }
    // **[D]** This phone's own keys for the giver's server realm
    // (protocol.md 9.8): its primary opens with them, and, when the giver
    // listed the phone as a client admin too, realms are made with them.
    if (serverRealm != null) {
      await tomSecretsMobileKeepOwnServerRealm(keychain, serverRealm);
    }
    await preferences.write(TomSecretsMobileKeys.device, device);
    await preferences.write(TomSecretsMobileKeys.primary, primary.locator);
    // The giver's known versions (protocol.md 6.8): no older file of them
    // is taken from the first fetch on.
    if (bundle.vaultVersions.isNotEmpty) {
      final known = TomSecretsKnownVersions.parse(
        preferences.read(TomSecretsMobileKeys.vaultVersions),
      )..merge(TomSecretsKnownVersions(bundle.vaultVersions));
      await preferences.write(
        TomSecretsMobileKeys.vaultVersions,
        jsonEncode(known.toJson()),
      );
    }
  }

  /// The primary [locator] names for a setup by hand (a `github:` vault
  /// without outer encryption) and [token] checked. Throws
  /// [TomSecretsLocatorException] or [TomSecretsMobileSetupException].
  ({TomSecretsGitHubLocator locator, String token}) _byHand(
    String locator,
    String token,
  ) {
    final text = locator.trim();
    if (text.isEmpty) {
      throw TomSecretsMobileSetupException(
        'Name the primary vault: github:owner/repository/primary.kdbx.',
        tomSecretsRef('setup.problems.noLocatorMessage'),
      );
    }
    final parsed = TomSecretsVaultLocator.parse(text);
    if (parsed is! TomSecretsGitHubLocator) {
      throw TomSecretsMobileSetupException(
        'On a phone the primary is a github: vault '
        '(github:owner/repository/primary.kdbx).',
        tomSecretsRef('setup.problems.notGitHubMessage'),
      );
    }
    if (parsed.fileName.endsWith(tomSecretsOuterSuffix)) {
      throw TomSecretsMobileSetupException(
        'An outer-encrypted primary needs its repository key: pair with a '
        'desktop.',
        tomSecretsRef('setup.problems.outerEncryptedMessage'),
      );
    }
    if (token.trim().isEmpty) {
      throw TomSecretsMobileSetupException(
        'A GitHub token is needed: a fine-grained token for '
        '${parsed.repositorySlug} (contents read and write).',
        tomSecretsRef(
          'setup.problems.tokenNeededMessage',
          params: {'repository': parsed.repositorySlug},
        ),
      );
    }
    return (locator: parsed, token: token.trim());
  }

  TomSecretsGitHubPrimaryLocation _location(
    TomSecretsGitHubLocator locator,
    String token,
    String device,
  ) => TomSecretsGitHubPrimaryLocation(
    locator,
    token: token,
    device: device,
    httpClient: httpClient == null ? null : _Unclosed(httpClient!),
    baseUrl: githubBaseUrl,
  );

  /// What the place [locator] names holds, seen with [token]: a vault (set
  /// up with [setUpByHand]), free (a new primary with [createPrimary]), or
  /// a file that is no vault. Throws [TomSecretsLocatorException],
  /// [TomSecretsMobileSetupException] (the locator, the token) or
  /// [TomSecretsFirstRunException] (the token refused, no such repository,
  /// a repository without a commit, no network).
  Future<TomSecretsGitHubLocationState> inspect({
    required String locator,
    required String token,
  }) async {
    final given = _byHand(locator, token);
    final location = _location(given.locator, given.token, 'phone');
    try {
      return await location.inspect();
    } finally {
      location.close();
    }
  }

  /// Sets the phone up by hand: the primary at [locator] (a `github:` vault
  /// without key file or outer encryption), [token] for its repository.
  /// Throws [TomSecretsLocatorException] or [TomSecretsMobileSetupException].
  Future<void> setUpByHand({
    required String locator,
    required String token,
    required String device,
  }) async {
    final given = _byHand(locator, token);
    await _keep(given.locator, given.token, device);
  }

  /// Makes a new primary at [locator], which must be free, opened with
  /// [masterPassword] alone (no key file, no outer encryption, as on the
  /// desktop's First run without them), one commit by [device] with
  /// [token] holding this phone's device record with its new slot public
  /// key (no desktop pairs it, so nobody else writes that record); then
  /// sets the phone up with it as [setUpByHand] does, the slot secret kept
  /// in the keychain as a pairing keeps it. Throws
  /// [TomSecretsLocatorException], [TomSecretsMobileSetupException] and
  /// [TomSecretsFirstRunException] (`primaryExists` when the place holds a
  /// file); nothing is kept on the phone when the vault was not written.
  Future<void> createPrimary({
    required String locator,
    required String token,
    required String device,
    required String masterPassword,
  }) async {
    final given = _byHand(locator, token);
    if (masterPassword.isEmpty) {
      throw TomSecretsMobileSetupException(
        'Choose a master password.',
        tomSecretsRef('setup.problems.noMasterPasswordMessage'),
      );
    }
    final name = device.trim();
    final slot = await TomSecretsSlotKeyPair.generate();
    final location = _location(given.locator, given.token, name);
    try {
      // The desktop First run's key derivation (tomSecretsDefaultArgon2).
      await location.createPrimary(
        masterPassword,
        deviceRecord: TomSecretsDeviceRecord(
          device: name,
          platform: platform,
          paired: _clock().toUtc(),
          githubAuth: TomSecretsGitHubAuth.token,
          outerKey: slot.publicKey.toBase64(),
        ),
      );
    } finally {
      location.close();
    }
    await keychain.write(
      tomSecretsSlotKeyHandle(name),
      base64.encode(slot.secret),
    );
    await _keep(given.locator, given.token, device);
  }

  Future<void> _keep(
    TomSecretsGitHubLocator locator,
    String token,
    String device,
  ) async {
    await keychain.write(
      tomSecretsGitHubTokenHandle(locator.owner, locator.repository),
      token,
    );
    await preferences.write(TomSecretsMobileKeys.device, device.trim());
    await preferences.write(TomSecretsMobileKeys.primary, locator.toString());
  }

  /// Forgets the setup (the keys and tokens stay in the keychain until the
  /// app is removed, so a new pairing replaces them).
  Future<void> reset() async {
    await preferences.write(TomSecretsMobileKeys.primary, null);
    await preferences.write(TomSecretsMobileKeys.device, null);
  }
}

/// [inner] without its close: the app's client outlives a location.
final class _Unclosed extends http.BaseClient {
  _Unclosed(this.inner);

  final http.Client inner;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      inner.send(request);

  @override
  void close() {}
}
