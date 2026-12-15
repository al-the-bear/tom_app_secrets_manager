// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The device's own preferences (a JSON file in the data directory, never
/// synced), the key-file picker of the unlock screen and the attachments'
/// files (`file_selector`).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:tom_core_kernel/tom_core_kernel.dart'
    show TomAuthState, TomAuthorization, TomTexts;
import 'package:tom_credentials_ui/tom_credentials_ui.dart'
    show TomKeyFile, TomKeyFilePicker;
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

/// [TomSecretsPreferences] in `app-preferences.json` of the data directory.
final class TomSecretsFilePreferences implements TomSecretsPreferences {
  TomSecretsFilePreferences._(this.file, this._values);

  /// Reads [file]; a missing or unreadable file starts empty.
  static Future<TomSecretsFilePreferences> open(File file) async {
    var values = <String, String>{};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        values = {
          for (final MapEntry(:key, :value) in decoded.entries)
            if (key is String && value is String) key: value,
        };
      }
    } on Object {
      // A new or damaged file: the defaults.
    }
    return TomSecretsFilePreferences._(file, values);
  }

  /// The file.
  final File file;
  final Map<String, String> _values;

  @override
  String? read(String key) => _values[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null) {
      _values.remove(key);
    } else {
      _values[key] = value;
    }
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(_values),
    );
    await temp.rename(file.path);
  }
}

/// The platform file dialogs for key files and attachments.
final class TomSecretsDesktopFiles
    implements TomSecretsFiles, TomKeyFilePicker {
  /// The dialogs; their texts are read under the scope current now (the app
  /// constructs them in `tomSecretsDesktopScope`), or by [texts].
  TomSecretsDesktopFiles({TomTexts? texts}) : _texts = texts ?? TomTexts();

  final TomTexts _texts;

  @override
  Future<({String name, Uint8List bytes})?> pick() async {
    final file = await openFile();
    if (file == null) return null;
    return (name: file.name, bytes: await file.readAsBytes());
  }

  @override
  Future<bool> save(String name, Uint8List bytes) async {
    final location = await getSaveLocation(suggestedName: name);
    if (location == null) return false;
    await File(location.path).writeAsBytes(bytes, flush: true);
    return true;
  }

  @override
  Future<String?> choosePath({
    required bool save,
    String? suggestedName,
  }) async {
    if (save) {
      return (await getSaveLocation(suggestedName: suggestedName))?.path;
    }
    return (await openFile())?.path;
  }

  @override
  Future<Uint8List> read(String path) => File(path).readAsBytes();

  @override
  Future<bool> delete(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
    return !await file.exists();
  }

  @override
  Future<TomKeyFile?> pickKeyFile(BuildContext context) async {
    // The picker's confirm button is the element: below `full` the picker
    // does not open (ui_authorization.md § 4).
    final grade = TomAuthorization.resolveAuth(
      _texts.path(tomSecretsId('files.useKeyFileButton')),
    );
    if (grade != TomAuthState.full) return null;
    final file = await openFile(
      confirmButtonText: _texts.text('files.useKeyFileButton.label'),
    );
    if (file == null) return null;
    return TomKeyFile(locator: file.path, bytes: await file.readAsBytes());
  }
}
