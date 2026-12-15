// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The emergency sheet (BP-37): one printable page per primary vault with
/// what it takes to open its vaults on a new machine — the vault locators
/// and repositories, a blank line for the master password (never printed),
/// each key file and repository key as a QR code with its key id, and the
/// `.tsmx` format and each file's outer cipher. Offered when a vault is
/// created (First run) and when a key changes (rotation). The model takes no
/// password at all, so none can reach the page.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:tom_core_kernel/tom_core_kernel.dart' show TomScope, TomTexts;
import 'package:tom_secrets_core/tom_secrets_core.dart';

/// What a key on the sheet is.
enum TomSecretsSheetKeyKind {
  /// A KeePass key file (its QR code holds the `.keyx` file's text).
  keyFile,

  /// A repository's outer key (its QR code holds the key in base64).
  repositoryKey,

  /// **[C]** A format-2 vault's recovery key: its secret, which
  /// only the sheet holds (its QR code holds it in base64; a device typing
  /// it where a repository key is asked for opens the vault).
  recoveryKey,
}

/// One key on the sheet, printed as a QR code.
final class TomSecretsSheetKey {
  /// A key of [kind] with its [keyId], for [usedBy], whose QR code holds
  /// [qrText].
  const TomSecretsSheetKey({
    required this.kind,
    required this.keyId,
    required this.usedBy,
    required this.qrText,
  });

  /// What it is.
  final TomSecretsSheetKeyKind kind;

  /// Its key id: a key file's hash (the `.keyx` Hash), a repository key's
  /// id (the first 8 bytes of SHA-256 over it, hex).
  final String keyId;

  /// The vaults it opens.
  final List<String> usedBy;

  /// What the QR code holds: the `.keyx` file's text, or the key in base64.
  final String qrText;

  /// Its title on the sheet, in [texts] (the sheet's,
  /// [TomSecretsEmergencySheet.keyTitle]).
  String titleIn(TomTexts texts) => switch (kind) {
    TomSecretsSheetKeyKind.keyFile => texts.text(
      'emergencySheet.keyFileTitleMessage.text',
      params: {'keyId': keyId},
    ),
    TomSecretsSheetKeyKind.repositoryKey => texts.text(
      'emergencySheet.repositoryKeyTitleMessage.text',
      params: {'keyId': keyId},
    ),
    TomSecretsSheetKeyKind.recoveryKey => texts.text(
      'emergencySheet.recoveryKeyTitleMessage.text',
      params: {'keyId': keyId},
    ),
  };

  /// How to restore it from the code, in [texts] (the sheet's,
  /// [TomSecretsEmergencySheet.keyRestore]).
  String restoreIn(TomTexts texts) => switch (kind) {
    TomSecretsSheetKeyKind.keyFile => texts.text(
      'emergencySheet.keyFileRestoreMessage.text',
    ),
    TomSecretsSheetKeyKind.repositoryKey => texts.text(
      'emergencySheet.repositoryKeyRestoreMessage.text',
    ),
    // Two sentences, one entry each.
    TomSecretsSheetKeyKind.recoveryKey => [
      texts.text('emergencySheet.recoveryKeyRestoreMessage.text'),
      texts.text('emergencySheet.printedOnlyHereMessage.text'),
    ].join(' '),
  };
}

/// One vault on the sheet.
final class TomSecretsSheetVault {
  /// A vault [name] at [locator].
  const TomSecretsSheetVault({
    required this.name,
    required this.locator,
    required this.primary,
    this.cipher,
    this.keyFileId,
    this.repositoryKeyId,
  });

  /// Its store name.
  final String name;

  /// Its locator.
  final String locator;

  /// Whether it is the primary.
  final bool primary;

  /// The outer cipher of a `.tsmx` file, when this machine read it.
  final TomSecretsOuterCipher? cipher;

  /// The id of its key file, or null.
  final String? keyFileId;

  /// The id of its repository key, or null.
  final String? repositoryKeyId;

  /// Whether it is outer encrypted (`.kdbx.tsmx`).
  bool get outer => locator.endsWith(tomSecretsOuterSuffix);

  /// Its repository: `owner/name` on GitHub, else the folder on the disk.
  String get repository {
    final parsed = TomSecretsVaultLocator.parse(locator);
    return switch (parsed) {
      TomSecretsGitHubLocator() => 'github.com/${parsed.repositorySlug}',
      TomSecretsFileLocator() => _folderOf(parsed.path),
      _ => locator,
    };
  }

  /// Its format as the sheet prints it in [texts]: KDBX 4, or KDBX 4 inside
  /// the `.tsmx` outer layer.
  String formatIn(TomTexts texts) =>
      texts.text('emergencySheet.formatMessage.text', params: {'outer': outer});

  /// Its outer cipher in words, as the sheet prints it in [texts] (a cipher
  /// this machine did not read: a text).
  String cipherNameIn(TomTexts texts) => !outer
      ? '-'
      : switch (cipher) {
          TomSecretsOuterCipher.xchacha20Poly1305 => 'XChaCha20-Poly1305',
          TomSecretsOuterCipher.aes256Gcm => 'AES-256-GCM',
          null => texts.text('emergencySheet.cipherNotReadMessage.text'),
        };
}

String _folderOf(String path) {
  final i = path.replaceAll(r'\', '/').lastIndexOf('/');
  return i <= 0 ? path : path.substring(0, i);
}

/// The emergency sheet of a primary vault.
final class TomSecretsEmergencySheet {
  /// A sheet of [vaults] (the primary first) and [keys], made at [created],
  /// whose texts are read under [scope] (default: the scope current now).
  TomSecretsEmergencySheet({
    required this.vaults,
    required this.keys,
    required this.created,
    TomScope? scope,
  }) : scope = scope ?? TomScope.current;

  /// The sheet of the primary [primaryName] at [primaryLocator] with its
  /// [primaryKeyFile] (the `.keyx` bytes), [primaryOuterKey] (base64) and
  /// [primaryCipher], and the further vaults it lists ([listed]: only their
  /// locators, key files and outer keys are read, never a password), with
  /// the outer cipher of each file this machine read ([ciphers], by store).
  /// A repository key several vaults share is printed once. Its texts are
  /// read under [scope] (default: the scope current now).
  factory TomSecretsEmergencySheet.of({
    required String primaryName,
    required String primaryLocator,
    Uint8List? primaryKeyFile,
    String? primaryOuterKey,
    TomSecretsOuterCipher? primaryCipher,
    List<TomSecretsVaultKeys> listed = const [],
    Map<String, TomSecretsOuterCipher?> ciphers = const {},
    Map<String, TomSecretsSlotKeyPair> recoveryKeys = const {},
    DateTime? created,
    TomScope? scope,
  }) {
    final keys = <String, TomSecretsSheetKey>{};
    String? keyFile(String vault, List<int>? bytes) {
      if (bytes == null) return null;
      final file = TomSecretsKeyFile.parse(Uint8List.fromList(bytes));
      final id = file.hash;
      final text = utf8.decode(file.toBytes());
      file.dispose();
      _add(
        keys,
        'keyFile:$id',
        TomSecretsSheetKeyKind.keyFile,
        id,
        vault,
        text,
      );
      return id;
    }

    String? repositoryKey(String vault, String? text) {
      // A key text may also name a format-2 vault's recovery key: only the
      // repository key goes on the sheet.
      final key = tomSecretsOuterKeyList(text).firstOrNull;
      if (key == null) return null;
      final id = TomSecretsRepositoryKey.fromBase64(key).keyIdHex;
      _add(
        keys,
        'repositoryKey:$id',
        TomSecretsSheetKeyKind.repositoryKey,
        id,
        vault,
        key,
      );
      return id;
    }

    final vaults = [
      TomSecretsSheetVault(
        name: primaryName,
        locator: primaryLocator,
        primary: true,
        cipher: primaryCipher,
        keyFileId: keyFile(primaryName, primaryKeyFile),
        repositoryKeyId: repositoryKey(primaryName, primaryOuterKey),
      ),
      for (final v in listed)
        TomSecretsSheetVault(
          name: v.name,
          locator: v.locator,
          primary: false,
          cipher: ciphers[v.name],
          keyFileId: keyFile(v.name, v.keyFile),
          repositoryKeyId: repositoryKey(v.name, v.outerKey),
        ),
    ];
    // [C] The recovery keys of the vaults just moved to format 2, the only
    // place they are kept.
    for (final MapEntry(key: vault, value: pair) in recoveryKeys.entries) {
      _add(
        keys,
        'recoveryKey:${pair.keyIdHex}',
        TomSecretsSheetKeyKind.recoveryKey,
        pair.keyIdHex,
        vault,
        pair.secretBase64(),
      );
    }
    return TomSecretsEmergencySheet(
      vaults: vaults,
      keys: keys.values.toList(),
      created: (created ?? DateTime.now()).toUtc(),
      scope: scope ?? TomScope.current,
    );
  }

  static void _add(
    Map<String, TomSecretsSheetKey> keys,
    String id,
    TomSecretsSheetKeyKind kind,
    String keyId,
    String vault,
    String qrText,
  ) {
    final old = keys[id];
    keys[id] = TomSecretsSheetKey(
      kind: kind,
      keyId: keyId,
      usedBy: [...?old?.usedBy, vault],
      qrText: qrText,
    );
  }

  /// The vaults, the primary first.
  final List<TomSecretsSheetVault> vaults;

  /// The key files and repository keys, each once.
  final List<TomSecretsSheetKey> keys;

  /// When it was made (UTC).
  final DateTime created;

  /// The scope its texts are read under: the one it was made in.
  final TomScope scope;

  /// The primary's store name.
  String get primaryName => vaults.first.name;

  /// The file name it is saved under.
  String get fileName => '$primaryName-emergency-sheet.pdf';

  /// The date it was made, as the sheet prints it.
  String get _date => created.toIso8601String().substring(0, 10);

  /// [vault]'s outer cipher in words, as the sheet prints it.
  String vaultCipher(TomSecretsSheetVault vault) =>
      scope.runInScope(() => vault.cipherNameIn(TomTexts()));

  /// [key]'s title on the sheet.
  String keyTitle(TomSecretsSheetKey key) =>
      scope.runInScope(() => key.titleIn(TomTexts()));

  /// How to restore [key] from its code, as the sheet says it.
  String keyRestore(TomSecretsSheetKey key) =>
      scope.runInScope(() => key.restoreIn(TomTexts()));

  /// The sheet's text, line by line, as the page prints it (without the
  /// QR codes' contents).
  List<String> get lines => scope.runInScope(() {
    final t = TomTexts();
    return [
      t.text('emergencySheet.titleMessage.text', params: {'name': primaryName}),
      t.text('emergencySheet.madeMessage.text', params: {'date': _date}),
      t.text('emergencySheet.masterPasswordLineMessage.text'),
      for (final v in vaults) ...[
        t.text(
          'emergencySheet.vaultLineMessage.text',
          params: {'primary': v.primary, 'name': v.name, 'locator': v.locator},
        ),
        t.text(
          'emergencySheet.repositoryLineMessage.text',
          params: {'repository': v.repository},
        ),
        t.text(
          'emergencySheet.formatLineMessage.text',
          params: {'format': v.formatIn(t)},
        ),
        t.text(
          'emergencySheet.cipherLineMessage.text',
          params: {'cipher': v.cipherNameIn(t)},
        ),
        t.text(
          'emergencySheet.keyFileLineMessage.text',
          params: {'keyId': v.keyFileId},
        ),
        t.text(
          'emergencySheet.repositoryKeyLineMessage.text',
          params: {'keyId': v.repositoryKeyId},
        ),
      ],
      for (final k in keys) ...[
        k.titleIn(t),
        t.text(
          'emergencySheet.opensMessage.text',
          params: {'vaults': k.usedBy},
        ),
        k.restoreIn(t),
      ],
    ];
  });

  /// The sheet as a PDF (A4); [compress] off writes its text readable in
  /// the file, for tests.
  Future<Uint8List> toPdf({bool compress = true}) =>
      scope.runInScope(() => _pdf(TomTexts(), compress: compress));

  Future<Uint8List> _pdf(TomTexts t, {required bool compress}) async {
    final title = t.text(
      'emergencySheet.titleMessage.text',
      params: {'name': primaryName},
    );
    final none = t.text('emergencySheet.noneMessage.text');
    final doc = pw.Document(
      compress: compress,
      title: title,
      author: 'Tom Secrets Manager',
    );
    final small = const pw.TextStyle(fontSize: 8);
    final bold = pw.TextStyle(fontWeight: pw.FontWeight.bold);
    // Resolved here, in the sheet's scope: the page's build runs later.
    final made = [
      t.text('emergencySheet.madeByMessage.text', params: {'date': _date}),
      t.text('emergencySheet.keepOfflineMessage.text'),
      t.text('emergencySheet.opensEveryVaultMessage.text'),
    ].join(' ');
    final masterPassword = t.text('emergencySheet.masterPasswordMessage.text');
    final byHand = t.text('emergencySheet.writeByHandMessage.text');
    final vaultsHeading = t.text('emergencySheet.vaultsMessage.text');
    final headers = [
      t.text('emergencySheet.vaultColumnMessage.text'),
      t.text('emergencySheet.locatorColumnMessage.text'),
      t.text('emergencySheet.repositoryColumnMessage.text'),
      t.text('emergencySheet.formatColumnMessage.text'),
      t.text('emergencySheet.cipherColumnMessage.text'),
      t.text('emergencySheet.keyFileColumnMessage.text'),
      t.text('emergencySheet.repositoryKeyColumnMessage.text'),
    ];
    final rows = [
      for (final v in vaults)
        [
          v.primary
              ? t.text(
                  'emergencySheet.primaryVaultMessage.text',
                  params: {'name': v.name},
                )
              : v.name,
          v.locator,
          v.repository,
          v.outer ? '.kdbx.tsmx' : '.kdbx',
          v.cipherNameIn(t),
          v.keyFileId ?? none,
          v.repositoryKeyId ?? none,
        ],
    ];
    final formats = t.text('emergencySheet.formatsMessage.text');
    final keysHeading = t.text('emergencySheet.keysMessage.text');
    final keyTexts = [
      for (final k in keys)
        (
          key: k,
          title: k.titleIn(t),
          opens: t.text(
            'emergencySheet.opensMessage.text',
            params: {'vaults': k.usedBy},
          ),
          restore: k.restoreIn(t),
        ),
    ];
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(36),
        build: (context) => [
          pw.Text(
            title,
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.Text(made, style: small),
          pw.SizedBox(height: 14),
          pw.Text(masterPassword, style: bold),
          pw.SizedBox(height: 18),
          pw.Container(
            decoration: const pw.BoxDecoration(
              border: pw.Border(bottom: pw.BorderSide(width: 0.8)),
            ),
            height: 1,
          ),
          pw.Text(byHand, style: small),
          pw.SizedBox(height: 14),
          pw.Text(vaultsHeading, style: bold),
          pw.SizedBox(height: 4),
          pw.TableHelper.fromTextArray(
            cellStyle: small,
            headerStyle: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
            ),
            headers: headers,
            data: rows,
          ),
          pw.SizedBox(height: 6),
          pw.Text(formats, style: small),
          if (keys.isNotEmpty) ...[
            pw.SizedBox(height: 14),
            pw.Text(keysHeading, style: bold),
            pw.SizedBox(height: 6),
            pw.Wrap(
              spacing: 18,
              runSpacing: 18,
              children: [
                for (final k in keyTexts)
                  pw.SizedBox(
                    width: 240,
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.Text(k.title, style: bold),
                        pw.Text(k.opens, style: small),
                        pw.SizedBox(height: 4),
                        pw.BarcodeWidget(
                          barcode: pw.Barcode.qrCode(),
                          data: k.key.qrText,
                          width: 150,
                          height: 150,
                        ),
                        pw.SizedBox(height: 4),
                        pw.Text(k.restore, style: small),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
    return doc.save();
  }
}
