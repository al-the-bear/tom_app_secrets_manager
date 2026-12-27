// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The composition root of the mobile app.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tom_biometric_storage/tom_gated_secret_store.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomTexts;
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart'
    show
        TomSecretsAppResourcesRoot,
        TomSecretsBonsoirPairingDiscovery,
        TomSecretsInviteLinks,
        TomSecretsLanguage,
        tomSecretsInstallTheme,
        tomSecretsLoadTheme;

Future<void> main() => _run();

/// The Android Autofill service's unlock (part-os-integration, DP-175): the
/// service's native activity starts this entry point on an engine of its own
/// when the app's process holds no unlocked vault. The app's own unlock,
/// then the request's logins handed back as datasets; the vaults are dropped
/// when the activity ends.
@pragma('vm:entry-point')
Future<void> autofillMain() =>
    _run(autofillUnlock: const TomSecretsChannelAutofillUnlock());

/// **[C]** The Credential Manager provider's unlock (DP-120): its native
/// activity starts this entry point on an engine of its own when the app's
/// process holds no unlocked vault; the app's own unlock, then the passkey
/// request answered.
@pragma('vm:entry-point')
Future<void> passkeyMain() =>
    _run(passkeyUnlock: const TomSecretsChannelPasskeyUnlock());

Future<void> _run({
  TomSecretsAutofillUnlockPlatform? autofillUnlock,
  TomSecretsPasskeyUnlockPlatform? passkeyUnlock,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  final preferences = await TomSecretsMobilePreferences.open(
    File('${support.path}/app-preferences.json'),
  );
  // The texts and the UI authorization, before the first widget (i18n.md
  // § 8, ui_authorization.md § 7).
  // In the language kept (else the system's, tsm_i18n12).
  await TomSecretsLanguage(
    app: tomSecretsMobileResourcesApp,
    preferences: preferences,
    preferenceKey: TomSecretsLanguage.mobilePreferenceKey,
  ).start();
  // The theme resource (tsm_i18n3); a phone has no overrides file.
  tomSecretsInstallTheme(await tomSecretsLoadTheme());
  final kdfMemoryLimit = await tomSecretsMobileKdfMemoryLimit();
  // The ports, made once: the root builds the app again after a language
  // change, and the app keeps its state and these.
  final keychain = TomSecretsMobileKeychain();
  final gated = TomBiometricGatedSecretStore();
  // [D] Invitation links the OS opened; the unlocks of the Autofill service
  // and of the passkey provider run on engines of their own and take none.
  final inviteLinks = TomSecretsInviteLinks();
  if (autofillUnlock == null && passkeyUnlock == null) {
    unawaited(tomSecretsMobileListenToLinks(inviteLinks.request));
  }
  runApp(
    TomSecretsAppResourcesRoot(
      scope: tomSecretsMobileScope,
      app: () => TomSecretsMobileApp(
        preferences: preferences,
        keychain: keychain,
        platform: Platform.operatingSystem,
        gated: gated,
        // The check's name as the texts word it, read in the app's scope
        // each time the root constructs the app (after a language change).
        biometricLabel: Platform.isIOS
            ? TomTexts().text('app.osUnlock.faceIdOrTouchIdMessage.text')
            : TomTexts().text('app.osUnlock.fingerprintMessage.text'),
        // Constructed in the app's scope: its page reads the phone's texts.
        scanner: TomSecretsMobileCodeScanner(),
        documents: const TomSecretsChannelDocuments(),
        kdfMemoryLimit: kdfMemoryLimit,
        discovery: const TomSecretsBonsoirPairingDiscovery(),
        // The Autofill service is Android's; iOS has none (TD-4).
        autofill:
            Platform.isAndroid &&
                autofillUnlock == null &&
                passkeyUnlock == null
            ? const TomSecretsChannelAutofill()
            : null,
        autofillUnlock: autofillUnlock,
        passkeyUnlock: passkeyUnlock,
        // [D] Invitation links the OS opened (protocol.md 6.19).
        inviteLinks: inviteLinks,
      ),
    ),
  );
}
