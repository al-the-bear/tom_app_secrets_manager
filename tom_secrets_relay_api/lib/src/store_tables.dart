// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The tsm server's store tables (protocol.md 6.16-6.19): each
/// client is a tenant of `tom_core_server`'s tenancy (its record in the
/// tenant registry, `tom_tenant`, with its name, policy and admin list as
/// attributes); its realms, device lists and invitations are tenant tables
/// in the shared schema, every row carrying its tenant in `tenant_id`. The
/// rows hold each record as the server writes it (JSON in `record` / `list`),
/// so the tables keep their shape while a record gains a field.
///
/// The server's own tables beside them (no tenant's): `tsm_store_state`
/// (the change counter instances compare), `tsm_nonce` (the challenge and
/// request nonces used, so each is used once across instances) and
/// `tsm_secret` (the sealed secrets: realms' GitHub tokens, invitations'
/// password values). Their DDL is the server's migration tree
/// (`tom_secrets_relay/migrations`).
library;

import 'package:tom_core_server/tom_core_server.dart';

/// The name of the store's data source.
const String tomSecretsStoreDatasource = 'tsm_store';

/// A realm of a client (`tsm_realm`).
@tomReflector
@TomTenantTable()
@TomDbTable(
  datasource: tomSecretsStoreDatasource,
  table: 'tsm_realm',
  primaryKeyFields: ['tenantId', 'realm'],
)
class TomSecretsRealmRow {
  /// The client's tenant.
  @TomDbColumn(columnName: 'tenant_id')
  String? tenantId;

  /// The realm's id.
  @TomDbColumn(columnName: 'realm')
  String? realm;

  /// The realm's record, JSON.
  @TomDbColumn(columnName: 'record')
  String? record;
}

/// The device list of one vault of a realm (`tsm_device_list`).
@tomReflector
@TomTenantTable()
@TomDbTable(
  datasource: tomSecretsStoreDatasource,
  table: 'tsm_device_list',
  primaryKeyFields: ['tenantId', 'realm', 'vault'],
)
class TomSecretsDeviceListRow {
  /// The client's tenant.
  @TomDbColumn(columnName: 'tenant_id')
  String? tenantId;

  /// The realm's id.
  @TomDbColumn(columnName: 'realm')
  String? realm;

  /// The vault's path.
  @TomDbColumn(columnName: 'vault')
  String? vault;

  /// The signed device list (`tsm-store-devices-v1`), JSON.
  @TomDbColumn(columnName: 'list')
  String? list;
}

/// An invitation of a client (`tsm_invitation`).
@tomReflector
@TomTenantTable()
@TomDbTable(
  datasource: tomSecretsStoreDatasource,
  table: 'tsm_invitation',
  primaryKeyFields: ['invitation'],
)
class TomSecretsInvitationRow {
  /// The client's tenant.
  @TomDbColumn(columnName: 'tenant_id')
  String? tenantId;

  /// The invitation's id.
  @TomDbColumn(columnName: 'invitation')
  String? invitation;

  /// The invitation's record, JSON.
  @TomDbColumn(columnName: 'record')
  String? record;
}
