import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_client/admin.dart'
    show TomSecretsSettingType, tomSecretsSettingKeys;
import 'package:tom_secrets_ui/src/screens/host_settings_dialog.dart';

/// The host settings dialog's words for the device settings (tsm_i18n7):
/// every key of `tomSecretsSettingKeys` has its `Field` element (and a
/// choice its `Select` and one `Option` per choice) in the text file and the
/// authorization file, and the dialog names exactly those ids.
void main() {
  Map<String, Object?> load(String file) =>
      (jsonDecode(File(file).readAsStringSync())
              as Map<String, Object?>)['tom_secrets_ui']
          as Map<String, Object?>;

  /// The entry at the dotted [id] of [tree], or null.
  Map<String, Object?>? at(Map<String, Object?> tree, String id) {
    Object? node = tree;
    for (final part in id.split('.')) {
      if (node is! Map<String, Object?>) return null;
      node = node[part];
    }
    return node is Map<String, Object?> ? node : null;
  }

  String camel(String key) {
    final parts = key.split('.');
    return parts.first +
        parts.skip(1).map((p) => p[0].toUpperCase() + p.substring(1)).join();
  }

  late Map<String, Object?> texts;
  late Map<String, Object?> auth;

  setUpAll(() {
    texts = load('lib/resources/tom_secrets_ui_en.json');
    auth = load('lib/resources/tom_secrets_ui_auth.json');
  });

  void expectText(String id, List<String> keys) {
    final entry = at(texts, id);
    expect(entry, isNotNull, reason: '$id is in the text file');
    for (final key in keys) {
      expect(entry![key], isA<String>(), reason: '$id has a $key');
      expect(entry[key] as String, isNotEmpty, reason: '$id has a $key');
    }
  }

  void expectDeclared(String id) {
    final declaration = at(auth, id);
    expect(declaration, isNotNull, reason: '$id is declared');
    expect(declaration!['default'], 'full', reason: '$id defaults to full');
  }

  test('every setting has its Field element, declared', () {
    for (final k in tomSecretsSettingKeys) {
      final id = 'hostSettings.${camel(k.key)}Field';
      expect(tomSecretsHostSettingFieldId(k.key), id);
      expectText(id, ['label', 'helper']);
      expectDeclared(id);
    }
  });

  test('every choice setting has its Select and Options, declared', () {
    for (final k in tomSecretsSettingKeys) {
      if (k.type != TomSecretsSettingType.choice) continue;
      final select = 'hostSettings.${camel(k.key)}Select';
      expect(tomSecretsHostSettingSelectId(k.key), select);
      expectText(select, ['hint']);
      expectDeclared(select);
      for (final c in k.choices) {
        final id = 'hostSettings.${camel(k.key)}.${c}Option';
        expect(tomSecretsHostSettingOptionId(k.key, c), id);
        expectText(id, ['label']);
        expectDeclared(id);
      }
    }
  });

  test('an unknown key or choice is refused', () {
    expect(() => tomSecretsHostSettingFieldId('nope'), throwsArgumentError);
    expect(
      () => tomSecretsHostSettingSelectId('refreshMinutes'),
      throwsArgumentError,
    );
    expect(
      () => tomSecretsHostSettingOptionId('serviceLock.mode', 'nope'),
      throwsArgumentError,
    );
  });
}
