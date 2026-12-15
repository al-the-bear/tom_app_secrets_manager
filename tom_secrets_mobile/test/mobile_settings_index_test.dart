// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The index of the phone's Settings as resources (tsm_i18n10): every
/// setting's title and keywords and every section's name are texts of the
/// package's file, resolved under the phone's scope; in English they read
/// as they did before they moved there, and a search finds a section's
/// settings by its shown name.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_mobile/tom_secrets_mobile.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

import 'support/scope.dart';
import 'support/texts.dart';

/// The ids of the index in the screen's order, as they were before the
/// texts moved to resources.
const _ids = [
  'biometric',
  'refresh-open',
  'mobile.refreshMinutes',
  'mobile.lockSeconds',
  'mobile.clipboardSeconds',
  'health',
  'breach-check',
  'shares',
  'autofill',
  'passkey-rule',
  'vaults',
  'add-file-vault',
  'show-product',
  'device',
  'device-key',
  'kept',
  'forget',
  'unlock-pin',
];

/// The sections' keys and their English names.
const _englishSections = {
  'unlock': 'Unlock',
  'refresh': 'Refresh and lock',
  'passwords': 'Passwords',
  'vaults': 'Vaults',
  'device': 'This device',
};

/// Settings of the index as they read in English, in full: the anchor's
/// id, the title, the section's key and the keywords.
const _englishSample = [
  (
    'biometric',
    'Unlock with Face ID, Touch ID or the fingerprint',
    'unlock',
    ['biometric', 'face id', 'touch id', 'fingerprint', 'master password'],
  ),
  (
    'mobile.lockSeconds',
    'Lock in the background after',
    'refresh',
    ['lock', 'background', 'timeout', 'auto-lock'],
  ),
  (
    'breach-check',
    'Check passwords against known breaches',
    'passwords',
    ['breach', 'pwned', 'hibp', 'have i been pwned'],
  ),
  (
    'passkey-rule',
    'New passkeys (Android 14 and later)',
    'passwords',
    ['passkey', 'vault', 'credential manager', 'webauthn'],
  ),
  (
    'show-product',
    'Show the app\'s own groups',
    'vaults',
    ['groups', '.tom-secrets', 'tsm.grants', 'tsm.sharing', 'hidden'],
  ),
  (
    'device-key',
    'Device key',
    'device',
    ['device key', 'slot', 'copy', 'key id'],
  ),
  (
    'forget',
    'Set this device up again',
    'device',
    ['pair', 'pairing', 'reset', 'setup', 'forget'],
  ),
  (
    'unlock-pin',
    'PIN for the quick unlock',
    'unlock',
    ['pin', 'quick unlock', 'lock', 'set', 'change', 'remove', 'rearm'],
  ),
];

/// The entry [id] of the package's own file (a text or a map), or null.
Object? _textEntry(String id) {
  Object? node = packageTexts()[packageName];
  for (final part in id.split('.')) {
    if (node is! Map<String, dynamic>) return null;
    node = node[part];
  }
  return node;
}

void main() {
  test('every setting of the index has its title and keywords, and every '
      'section its name, in the package\'s file', () {
    for (final ref in tomSecretsMobileSettingsIndex) {
      final entry = _textEntry(ref.element);
      expect(entry, isA<Map<String, dynamic>>(), reason: ref.element);
      final map = entry! as Map<String, dynamic>;
      expect(map['title'], isA<String>(), reason: '${ref.element}.title');
      expect(map['keywords'], isA<String>(), reason: '${ref.element}.keywords');
    }
    for (final section in _englishSections.keys) {
      final id = tomSecretsMobileSettingsSectionTitleId(section);
      expect(_textEntry('$id.title'), isA<String>(), reason: id);
    }
    expect(
      tomSecretsMobileSettingsIndex.map((r) => r.section).toSet(),
      _englishSections.keys.toSet(),
    );
  });

  test('the index resolved in English reads as it did before its texts '
      'moved to resources', () {
    final entries = inPackage(tomSecretsMobileSettingsEntries);
    expect(entries, hasLength(18));
    expect(entries.map((e) => e.id), _ids);
    expect(
      entries.map((e) => e.id),
      tomSecretsMobileSettingsIndex.map((r) => r.id),
    );
    for (final (id, title, section, keywords) in _englishSample) {
      final e = entries.singleWhere((e) => e.id == id);
      expect(e.title, title, reason: id);
      expect(e.section, section, reason: id);
      expect(e.sectionTitle, _englishSections[section], reason: id);
      expect(e.keywords, keywords, reason: id);
    }
    for (final e in entries) {
      expect(e.sectionTitle, _englishSections[e.section], reason: e.id);
      expect(e.keywords, isNotEmpty, reason: e.id);
    }
  });

  test('a search finds the settings of a section by its shown name', () {
    final search = TomSecretsSettingsSearch(
      inPackage(tomSecretsMobileSettingsEntries),
    )..query = 'refresh and lock';
    expect(search.matching.map((e) => e.id), [
      'refresh-open',
      'mobile.refreshMinutes',
      'mobile.lockSeconds',
      'mobile.clipboardSeconds',
    ]);
    expect(
      search.showsSection(TomSecretsMobileSettingsSections.refresh),
      isTrue,
    );
    expect(
      search.showsSection(TomSecretsMobileSettingsSections.device),
      isFalse,
    );
    // By the shown name, not the section's key (`device`).
    search.query = 'this device';
    expect(search.matching.map((e) => e.id), [
      'device',
      'device-key',
      'kept',
      'forget',
    ]);
    search.query = 'zebra';
    expect(search.matching, isEmpty);
  });
}
