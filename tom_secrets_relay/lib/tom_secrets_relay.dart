// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The Tom Secrets Manager's relay server (part-relay): pairing rendezvous,
/// approval links and mailboxes of `age` packages, and **[D]** the tsm
/// server's store and its administration, over `tom_core_server`.
library;

// The annotated classes: the service interface and the configuration.
export 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';
export 'src/address_guard.dart';
export 'src/config.dart';
export 'src/relay_api.dart';
export 'src/relay_app.dart';
export 'src/relay_authenticators.dart';
export 'src/relay_proofs.dart';
export 'src/relay_health.dart';
export 'src/relay_state.dart';
export 'src/store/confidential_releases.dart';
export 'src/store/github_realms.dart';
export 'src/store/head_log.dart';
export 'src/store/key_harness.dart';
export 'src/store/key_service.dart';
export 'src/store/key_wrap.dart';
export 'src/store/object_storage.dart';
export 'src/store/owner_cli.dart';
export 'src/store/owner_set.dart';
export 'src/store/realm_storage.dart';
export 'src/store/secret_store.dart';
export 'src/store/server_keys.dart';
export 'src/store/store_audit.dart';
export 'src/store/backup_targets.dart';
export 'src/store/store_backup.dart';
export 'src/store/store_config.dart';
export 'src/store/store_database.dart';
export 'src/store/store_migrations.dart';
export 'src/store/store_push.dart';
export 'src/store/store_service.dart';
export 'src/store/tenancy.dart';
export 'src/store/tunnel_host.dart';
