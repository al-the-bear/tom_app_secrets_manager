// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The tsm server's configuration class: `tom_core_server`'s keys (`port`,
/// `host`, `logLevel`, ...) from the configuration file, the environment and
/// the arguments, and the server's own sections as read (`relay:`, `store:`,
/// `owner:`, `storage:`, `tunnel:`, `keys:`, `database:`). The sections are
/// parsed into settings by `tom_secrets_relay` (`relaySettings`,
/// `storeSettings`), which holds their types.
library;

import 'package:tom_core_server/tom_core_server.dart';

/// The port a relay listens on when nothing else is configured.
const int tomSecretsRelayDefaultPort = 47910;

/// The relay's server configuration.
@tomReflector
class TomSecretsRelayServerConfiguration extends TomBaseServerConfiguration {
  /// The configuration from [args] (and the configuration file the
  /// resource provider holds). Plain HTTP: the reverse proxy terminates TLS.
  TomSecretsRelayServerConfiguration(super.args) {
    if (appId.isEmpty) appId = 'tom_secrets_relay';
    if (port == 0) port = tomSecretsRelayDefaultPort;
    noSsl = true;
    isolateLogging = false;
    isolateCount = 1;
  }

  /// The `relay:` section of the configuration file, as read.
  Map<String, dynamic> relay = {};

  /// **[D]** The `store:` section of the configuration file, as read.
  Map<String, dynamic> store = {};

  /// **[D]** The `owner:` section of the configuration file, as read.
  Map<String, dynamic> owner = {};

  /// **[D]** The `storage:` section of the configuration file, as read.
  Map<String, dynamic> storage = {};

  /// **[D]** The `tunnel:` section of the configuration file, as read: the
  /// relay this server keeps an outbound tunnel to (protocol.md 6.22).
  Map<String, dynamic> tunnel = {};

  /// **[D]** The `keys:` section of the configuration file, as read: the
  /// KMS the server's key files are wrapped by (`keys.kms`, protocol.md
  /// 6.26, K4).
  Map<String, dynamic> keys = {};

  /// **[D]** The `database:` section of the configuration file, as read:
  /// the SQL data source of the store's tenancy (SQLite by default; MariaDB
  /// or PostgreSQL for several instances, protocol.md 6.24).
  Map<String, dynamic> database = {};

  /// The relay's own sections of the configuration file.
  static const Set<String> relaySections = {
    'relay',
    'store',
    'owner',
    'storage',
    'tunnel',
    'keys',
    'database',
  };

  /// The relay's command-line option beside its sections (fields): `config=`
  /// names its configuration file (`tomSecretsRelayConfigFile`), so a start
  /// with it is not refused as an unknown setting.
  @override
  Iterable<String> get configurationSections => const ['config'];

  @override
  void setValues(Map<String, dynamic> values) {
    // A section whose entries are all commented out (`storage:` above
    // `# directory: ...`) reads as null: it means its defaults.
    tomReflectionInfo.setValues<TomSecretsRelayServerConfiguration>(this, {
      for (final e in values.entries)
        if (!(e.value == null && relaySections.contains(e.key))) e.key: e.value,
    });
  }
}
