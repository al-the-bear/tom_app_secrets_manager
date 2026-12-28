// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// **[D]** The store's SQL data source (protocol.md 6.24): its tenancy on
/// `tom_core_server`'s `TomTenancy` (each client a tenant in the SQL tenant
/// registry, `tom_tenant`, its fields as the tenant's attributes; its realms,
/// device lists and invitations in the tenant tables of
/// `tom_secrets_relay_api`), the change counter instances compare, the
/// nonces used, and the sealed secrets.
///
/// SQLite by default, a file in the store's directory: one instance. MariaDB
/// or PostgreSQL for several instances, which then share the tenancy, the
/// secrets and the nonces through it.
library;

import 'dart:io';

import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;
import 'package:tom_core_datasource_sqlite/tom_core_datasource_sqlite.dart'
    show SqliteDatasource;
import 'package:tom_core_server/tom_core_server.dart';
import 'package:tom_secrets_relay_api/tom_secrets_relay_api.dart';

import 'store_migrations.dart';

/// The store's database could not be opened or used.
final class TomSecretsStoreDatabaseException implements Exception {
  /// A failure: [message].
  const TomSecretsStoreDatabaseException(this.message);

  /// What failed.
  final String message;

  @override
  String toString() => 'TomSecretsStoreDatabaseException: $message';
}

/// The tenant id of the tsm client [client]: `t` and 26 characters of the
/// base32 of its SHA-256. A client id (`[a-z0-9][a-z0-9-]{2,31}`, protocol.md
/// 6.16) is no tenant id (`[a-z][a-z0-9_]{0,31}`), so the tenant is named by
/// a digest and carries the client id among its attributes.
String tomSecretsTenantIdOf(String client) {
  const alphabet = 'abcdefghijklmnopqrstuvwxyz234567';
  final digest = crypto.sha256.convert(utf8.encode(client)).bytes;
  final out = StringBuffer('t');
  var buffer = 0;
  var bits = 0;
  for (final byte in digest) {
    buffer = (buffer << 8) | byte;
    bits += 8;
    while (bits >= 5 && out.length < 27) {
      bits -= 5;
      out.write(alphabet[(buffer >> bits) & 31]);
    }
    buffer &= (1 << bits) - 1;
    if (out.length >= 27) break;
  }
  return out.toString();
}

/// The driver of `type: sqlite`, the store's default database, imported
/// here so the server's reflection registers it.
const Type tomSecretsStoreSqliteDriver = SqliteDatasource;

/// A tenant record of a tsm client as the database keeps it: its id, its
/// status and its attributes (`client`, `name`, `policy`, `admins`,
/// `created`).
typedef TomSecretsClientRow = ({
  String client,
  TomTenantStatus status,
  Map<String, Object?> attributes,
});

/// Everything the tenancy holds, as read: client rows, realm records (the
/// device lists apart), device lists by `<client>/<realm>/<vault>`,
/// invitation records.
typedef TomSecretsTenancyRows = ({
  List<TomSecretsClientRow> clients,
  Map<String, Map<String, Object?>> realms,
  Map<String, Map<String, Object?>> deviceLists,
  Map<String, Map<String, Object?>> invitations,
});

/// The store's database.
final class TomSecretsStoreDatabase {
  TomSecretsStoreDatabase._(this.datasource, this.tenancy, this.engine);

  /// The data source's settings for the `database:` section [settings]
  /// (none: a SQLite file `store.sqlite` in [directory]); a relative SQLite
  /// file is taken in [directory].
  static Map<String, dynamic> settingsOf(
    Map<String, dynamic> settings,
    String directory,
  ) {
    final out = <String, dynamic>{
      for (final e in settings.entries) e.key: e.value,
    };
    out['type'] ??= 'sqlite';
    if (out['type'] == 'sqlite') {
      final file = '${out['databaseName'] ?? out['file'] ?? 'store.sqlite'}';
      out.remove('file');
      out['databaseName'] = file == ':memory:' || p.isAbsolute(file)
          ? file
          : p.join(directory, file);
    }
    return out;
  }

  /// Opens the data source of [settings] (the `database:` section) for the
  /// store in [directory], migrates it (the store's tables, the tenant
  /// registry) and installs the tenancy over it. One store per process:
  /// `TomTenancy` and the data source registry are the process's.
  static Future<TomSecretsStoreDatabase> open(
    Map<String, dynamic> settings,
    String directory,
  ) async {
    final resolved = settingsOf(settings, directory);
    final engine = tomSecretsStoreEngineOf('${resolved['type']}');
    if (engine == null) {
      throw TomSecretsStoreDatabaseException(
        'database.type ${resolved['type']} is none of sqlite, mariadb, '
        'postgresql',
      );
    }
    if (TomDataSourceInfo.getDataSourceInfo(tomSecretsStoreDatasource) !=
        null) {
      throw const TomSecretsStoreDatabaseException(
        'a store is open in this process already',
      );
    }
    final info = TomDataSourceInfo(tomSecretsStoreDatasource, resolved);
    await info.initialize();
    try {
      final datasource = info.datasource as TomSqlDatasource;
      final root = tomSecretsWriteStoreMigrationTree(directory, engine);
      final migrated = await TomDbMigrations.migrateAll(root);
      if (!migrated.succeeded) {
        throw TomSecretsStoreDatabaseException(
          'the store\'s migrations failed: '
          '${migrated.failed.map((r) => r.error).join('; ')}',
        );
      }
      final tenancy = TomTenancy(
        tenants: const [],
        datasources: const {tomSecretsStoreDatasource},
        registry: TomSqlTenantRegistry(datasource),
      );
      await TomTenancy.install(tenancy);
      final db = TomSecretsStoreDatabase._(datasource, tenancy, engine);
      await db._ensureCounter();
      return db;
    } on Object {
      await TomTenancy.reset();
      TomDataSourceInfo.datasources.remove(tomSecretsStoreDatasource);
      await info.datasource.close();
      rethrow;
    }
  }

  /// How many clients (active or suspended) and realms the store of
  /// [settings] in [directory] holds, read without migrating anything
  /// (the `health` command); null when it has no database yet.
  static Future<({int clients, int realms})?> counts(
    Map<String, dynamic> settings,
    String directory,
  ) async {
    final resolved = settingsOf(settings, directory);
    if (resolved['type'] == 'sqlite' &&
        resolved['databaseName'] != ':memory:' &&
        !File('${resolved['databaseName']}').existsSync()) {
      return null;
    }
    const name = 'tsm_store_counts';
    final info = TomDataSourceInfo(name, resolved);
    await info.initialize();
    try {
      final ds = info.datasource as TomSqlDatasource;
      Future<int> count(String sql) async {
        try {
          final r = await ds.executeResult(sql, const {});
          return int.parse(r.rows.single.text('n') ?? '0');
        } on Object {
          return 0;
        }
      }

      return (
        clients: await count(
          'SELECT COUNT(*) AS n FROM $defaultTenantTable '
          "WHERE status IN ('active', 'suspended')",
        ),
        realms: await count('SELECT COUNT(*) AS n FROM tsm_realm'),
      );
    } finally {
      TomDataSourceInfo.datasources.remove(name);
      await info.datasource.close();
    }
  }

  /// The data source.
  final TomSqlDatasource datasource;

  /// The tenancy installed over it.
  final TomTenancy tenancy;

  /// `sqlite`, `mariadb` or `postgresql`.
  final String engine;

  TomStandardSqlDialect get _sql => datasource.sqlDialect;

  /// Closes it: the tenancy reset, the data source closed and unregistered.
  Future<void> close() async {
    await TomTenancy.reset();
    TomDataSourceInfo.datasources.remove(tomSecretsStoreDatasource);
    await datasource.close();
  }

  static const _counter = 'tenancy';

  Future<void> _ensureCounter() => datasource.executeCommand(
    _sql.insertInto('tsm_store_state', {
      'name': ':name',
      'version': '0',
    }, ignoreConflict: true),
    {'name': _counter},
  );

  /// The tenancy's change counter.
  Future<int> version() async {
    final r = await datasource.executeResult(
      'SELECT version FROM tsm_store_state WHERE name = :name',
      {'name': _counter},
    );
    return int.parse(r.rows.single.text('version') ?? '0');
  }

  /// Runs [body] holding the tenancy's lock across every instance (a
  /// database session lock; on SQLite a lock file of the database).
  Future<T> locked<T>(Future<T> Function() body) =>
      datasource.withSessionLock('tsm-tenancy', body);

  /// **[D]** Runs [body] holding the owner proposals' lock across every
  /// instance (protocol.md 6.26): a cosignature reads, extends and writes a
  /// proposal (or deletes the one it completes) alone. A lock of its own,
  /// not the tenancy's: the request a cosignature completes is applied after
  /// it, by a tenancy change that takes the tenancy's lock in its turn.
  Future<T> lockedOwnerProposals<T>(Future<T> Function() body) =>
      datasource.withSessionLock('tsm-owner-proposals', body);

  // --- reading -------------------------------------------------------------

  /// Everything the tenancy holds.
  Future<TomSecretsTenancyRows> read() async {
    // Tenants another instance added, suspended or removed: this
    // instance's TomTenancy takes them up before it changes one.
    await tenancy.refreshFromRegistry();
    final clients = <TomSecretsClientRow>[];
    for (final record in await tenancy.registry.all()) {
      final client = record.attributes['client'];
      if (client is! String) continue;
      clients.add((
        client: client,
        status: record.status,
        attributes: record.attributes,
      ));
    }
    final names = {for (final c in clients) tomSecretsTenantIdOf(c.client): c};
    String? clientOf(String? tenant) => names[tenant]?.client;
    final realms = <String, Map<String, Object?>>{};
    for (final row in (await datasource.executeResult(
      'SELECT tenant_id, realm, record FROM tsm_realm',
    )).rows) {
      final client = clientOf(row.text('tenant_id'));
      if (client == null) continue;
      realms['$client/${row.text('realm')}'] = _json(row.text('record'));
    }
    final lists = <String, Map<String, Object?>>{};
    for (final row in (await datasource.executeResult(
      'SELECT tenant_id, realm, vault, list FROM tsm_device_list',
    )).rows) {
      final client = clientOf(row.text('tenant_id'));
      if (client == null) continue;
      lists['$client/${row.text('realm')}/${row.text('vault')}'] = _json(
        row.text('list'),
      );
    }
    final invitations = <String, Map<String, Object?>>{};
    for (final row in (await datasource.executeResult(
      'SELECT invitation, record FROM tsm_invitation',
    )).rows) {
      invitations['${row.text('invitation')}'] = _json(row.text('record'));
    }
    return (
      clients: clients,
      realms: realms,
      deviceLists: lists,
      invitations: invitations,
    );
  }

  static Map<String, Object?> _json(String? text) =>
      (jsonDecode(text ?? '{}') as Map).cast<String, Object?>();

  // --- clients: the tenants ------------------------------------------------

  /// Records the client [client] with [attributes]: a new tenant, one added
  /// back, or one whose attributes changed.
  Future<void> putClient(
    String client,
    Map<String, Object?> attributes, {
    required bool exists,
  }) async {
    final id = tomSecretsTenantIdOf(client);
    if (!exists) {
      await tenancy.addTenant(
        TomTenant(id, name: client),
        attributes: attributes,
      );
    } else {
      await tenancy.setAttributes(id, attributes);
    }
  }

  /// Suspends the client [client], or resumes it.
  Future<void> setSuspended(String client, bool suspended) {
    final id = tomSecretsTenantIdOf(client);
    return suspended ? tenancy.suspendTenant(id) : tenancy.resumeTenant(id);
  }

  /// Removes the client [client]: its tenant `removed`; with [purge] its
  /// rows deleted from every tenant table and its record kept `purged`.
  Future<void> removeClient(String client, {required bool purge}) async {
    final id = tomSecretsTenantIdOf(client);
    await tenancy.removeTenant(id);
    if (purge) await tenancy.purgeTenant(id, force: true, keepRecord: true);
  }

  // --- tenant rows ---------------------------------------------------------

  /// Writes [realms], [deviceLists] and [invitations] (null: delete the row)
  /// and raises the change counter, in one transaction.
  Future<void> writeRows({
    required Map<String, Map<String, Object?>?> realms,
    required Map<String, Map<String, Object?>?> deviceLists,
    required Map<String, ({String client, Map<String, Object?>? record})>
    invitations,
  }) => TomTransactionManager.runInTransaction((_) async {
    for (final MapEntry(:key, :value) in realms.entries) {
      final [client, realm] = key.split('/');
      final params = {'tenant': tomSecretsTenantIdOf(client), 'realm': realm};
      if (value == null) {
        await datasource.executeCommand(
          'DELETE FROM tsm_realm WHERE tenant_id = :tenant AND realm = :realm',
          params,
        );
      } else {
        await datasource.executeCommand(
          _sql.upsert(
            'tsm_realm',
            {'tenant_id': ':tenant', 'realm': ':realm', 'record': ':record'},
            conflictKey: const ['tenant_id', 'realm'],
            updateColumns: const ['record'],
          ),
          {...params, 'record': jsonEncode(value)},
        );
      }
    }
    for (final MapEntry(:key, :value) in deviceLists.entries) {
      final slash = key.indexOf('/');
      final second = key.indexOf('/', slash + 1);
      final params = {
        'tenant': tomSecretsTenantIdOf(key.substring(0, slash)),
        'realm': key.substring(slash + 1, second),
        'vault': key.substring(second + 1),
      };
      if (value == null) {
        await datasource.executeCommand(
          'DELETE FROM tsm_device_list WHERE tenant_id = :tenant '
          'AND realm = :realm AND vault = :vault',
          params,
        );
      } else {
        await datasource.executeCommand(
          _sql.upsert(
            'tsm_device_list',
            {
              'tenant_id': ':tenant',
              'realm': ':realm',
              'vault': ':vault',
              'list': ':list',
            },
            conflictKey: const ['tenant_id', 'realm', 'vault'],
            updateColumns: const ['list'],
          ),
          {...params, 'list': jsonEncode(value)},
        );
      }
    }
    for (final MapEntry(:key, :value) in invitations.entries) {
      if (value.record == null) {
        await datasource.executeCommand(
          'DELETE FROM tsm_invitation WHERE invitation = :invitation',
          {'invitation': key},
        );
      } else {
        await datasource.executeCommand(
          _sql.upsert(
            'tsm_invitation',
            {
              'tenant_id': ':tenant',
              'invitation': ':invitation',
              'record': ':record',
            },
            conflictKey: const ['invitation'],
            updateColumns: const ['tenant_id', 'record'],
          ),
          {
            'tenant': tomSecretsTenantIdOf(value.client),
            'invitation': key,
            'record': jsonEncode(value.record),
          },
        );
      }
    }
    await datasource.executeCommand(
      'UPDATE tsm_store_state SET version = version + 1 WHERE name = :name',
      {'name': _counter},
    );
  });

  // --- nonces ----------------------------------------------------------------

  /// Records [nonce] as used until [expires]; false when it was used
  /// already (on this instance or another).
  Future<bool> useNonce(String nonce, DateTime expires) async {
    final added = await datasource.executeCommand(
      _sql.insertInto('tsm_nonce', {
        'nonce': ':nonce',
        'expires': ':expires',
      }, ignoreConflict: true),
      {'nonce': nonce, 'expires': expires.toUtc()},
    );
    return added > BigInt.zero;
  }

  /// Records [nonce] as offered until [expires] (a store challenge), for
  /// [takeNonce] to take at any instance.
  Future<void> offerNonce(String nonce, DateTime expires) =>
      datasource.executeCommand(
        _sql.insertInto('tsm_nonce', {
          'nonce': ':nonce',
          'expires': ':expires',
        }),
        {'nonce': nonce, 'expires': expires.toUtc()},
      );

  /// Takes the offered [nonce]: true when it was offered and had not
  /// expired at [now]; it is gone then, so only the first taker gets it.
  Future<bool> takeNonce(String nonce, DateTime now) async {
    final taken = await datasource.executeCommand(
      'DELETE FROM tsm_nonce WHERE nonce = :nonce AND expires >= :now',
      {'nonce': nonce, 'now': now.toUtc()},
    );
    return taken > BigInt.zero;
  }

  /// Drops the nonces expired at [now].
  Future<void> dropNonces(DateTime now) => datasource.executeCommand(
    'DELETE FROM tsm_nonce WHERE expires < :now',
    {'now': now.toUtc()},
  );

  // --- owner proposals (K3) ------------------------------------------------

  /// The owner proposals not expired at [now] (protocol.md 6.26), as their
  /// JSON (`TomSecretsOwnerProposal.toJson`); the expired ones are deleted.
  Future<List<Map<String, Object?>>> ownerProposals(DateTime now) async {
    await datasource.executeCommand(
      'DELETE FROM tsm_owner_proposal WHERE expires <= :now',
      {'now': now.toUtc()},
    );
    final r = await datasource.executeResult(
      'SELECT id, body, signed_nonce, signed_time, signatures, proposed_by, '
      'created, expires FROM tsm_owner_proposal',
    );
    return [for (final row in r.rows) _proposalOf(row)];
  }

  /// The owner proposal [id] when it is there and not expired at [now], as
  /// its JSON, or null.
  Future<Map<String, Object?>?> ownerProposal(String id, DateTime now) async {
    final r = await datasource.executeResult(
      'SELECT id, body, signed_nonce, signed_time, signatures, proposed_by, '
      'created, expires FROM tsm_owner_proposal '
      'WHERE id = :id AND expires > :now',
      {'id': id, 'now': now.toUtc()},
    );
    return r.rows.isEmpty ? null : _proposalOf(r.rows.single);
  }

  /// Keeps the owner proposal [json] (`TomSecretsOwnerProposal.toJson`),
  /// replacing the one of its id; with [onlyNew] a proposal of its id
  /// already there is kept as it is. Answers whether a row was written.
  Future<bool> putOwnerProposal(
    Map<String, Object?> json, {
    bool onlyNew = false,
  }) async {
    final values = {
      'id': ':id',
      'body': ':body',
      'signed_nonce': ':nonce',
      'signed_time': ':time',
      'signatures': ':signatures',
      'proposed_by': ':proposedBy',
      'created': ':created',
      'expires': ':expires',
    };
    final written = await datasource.executeCommand(
      onlyNew
          ? _sql.insertInto('tsm_owner_proposal', values, ignoreConflict: true)
          : _sql.upsert(
              'tsm_owner_proposal',
              values,
              conflictKey: const ['id'],
              updateColumns: const ['signatures'],
            ),
      {
        'id': json['id'],
        'body': json['body'],
        'nonce': json['nonce'],
        'time': json['time'],
        'signatures': jsonEncode(json['signatures']),
        'proposedBy': json['proposedBy'],
        'created': json['created'],
        'expires': DateTime.parse(json['expires']! as String).toUtc(),
      },
    );
    return written > BigInt.zero;
  }

  /// Deletes the owner proposal [id]; whether it was there (of two
  /// instances deleting it, only one is told so).
  Future<bool> deleteOwnerProposal(String id) async {
    final deleted = await datasource.executeCommand(
      'DELETE FROM tsm_owner_proposal WHERE id = :id',
      {'id': id},
    );
    return deleted > BigInt.zero;
  }

  /// Deletes every owner proposal; how many there were.
  Future<int> clearOwnerProposals() async {
    final deleted = await datasource.executeCommand(
      'DELETE FROM tsm_owner_proposal',
      const {},
    );
    return deleted.toInt();
  }

  static Map<String, Object?> _proposalOf(TomSqlRow row) => {
    'id': row.text('id'),
    'body': row.text('body'),
    'nonce': row.text('signed_nonce'),
    'time': row.text('signed_time'),
    'signatures': _json(row.text('signatures')),
    'proposedBy': row.text('proposed_by'),
    'created': row.text('created'),
    'expires': _timestampText(row.text('expires')),
  };

  /// A timestamp column as ISO 8601 text in UTC: the drivers answer an
  /// instant as `YYYY-MM-DD HH:MM:SS.ffffff` in UTC (`TomSqlRow`).
  static String _timestampText(String? text) {
    final s = (text ?? '').trim().replaceFirst(' ', 'T');
    final hasZone = RegExp(r'(Z|[+-]\d\d(:?\d\d)?)$').hasMatch(s);
    return DateTime.parse(hasZone ? s : '${s}Z').toUtc().toIso8601String();
  }

  // --- head logs and realm audits (protocol.md 6.17, 6.21) ----------------

  /// How often an append is tried again when another instance took the
  /// index it chose.
  static const int _appendAttempts = 200;

  Future<int> _count(String sql, Map<String, Object?> params) async {
    final r = await datasource.executeResult(sql, params);
    return int.parse(r.rows.single.text('n') ?? '0');
  }

  /// The leaves (hex) of the head log [key] (`<client>/<realm>`) from the
  /// index [from] on, in order.
  Future<List<String>> headLeaves(String key, {int from = 0}) async {
    final r = await datasource.executeResult(
      'SELECT leaf FROM tsm_head_leaf WHERE log_key = :key AND seq >= :from '
      'ORDER BY seq',
      {'key': key, 'from': from},
    );
    return [for (final row in r.rows) row.text('leaf')!];
  }

  /// The number of leaves of the head log [key].
  Future<int> headLogSize(String key) => _count(
    'SELECT COUNT(*) AS n FROM tsm_head_leaf WHERE log_key = :key',
    {'key': key},
  );

  /// Appends [leaf] (hex) to the head log [key] unless it holds it; whether
  /// it was added. Every instance appends to the same log: the index taken
  /// is the log's size, and an index another instance took first is
  /// refused by the table's key and chosen again.
  Future<bool> appendHeadLeaf(String key, String leaf) async {
    for (var attempt = 0; attempt < _appendAttempts; attempt++) {
      final held = await _count(
        'SELECT COUNT(*) AS n FROM tsm_head_leaf '
        'WHERE log_key = :key AND leaf = :leaf',
        {'key': key, 'leaf': leaf},
      );
      if (held > 0) return false;
      final seq = await headLogSize(key);
      final added = await datasource.executeCommand(
        _sql.insertInto('tsm_head_leaf', {
          'log_key': ':key',
          'seq': ':seq',
          'leaf': ':leaf',
        }, ignoreConflict: true),
        {'key': key, 'seq': seq, 'leaf': leaf},
      );
      if (added > BigInt.zero) return true;
    }
    throw TomSecretsStoreDatabaseException(
      'the head log $key was not appended to: other appends kept taking '
      'its next index',
    );
  }

  /// The state of the realm audit [key] (`<client>/<realm>`): `acks`
  /// (device to the `seq` it acknowledged) and `base` (`seq`, `hash` the
  /// dropped records leave behind); `{}` before any.
  Future<Map<String, Object?>> realmAuditState(String key) async {
    final r = await datasource.executeResult(
      'SELECT state FROM tsm_realm_audit_state WHERE log_key = :key',
      {'key': key},
    );
    return r.rows.isEmpty ? {} : _json(r.rows.single.text('state'));
  }

  /// Keeps [state] as the realm audit [key]'s.
  Future<void> putRealmAuditState(String key, Map<String, Object?> state) =>
      datasource.executeCommand(
        _sql.upsert(
          'tsm_realm_audit_state',
          {'log_key': ':key', 'state': ':state'},
          conflictKey: const ['log_key'],
          updateColumns: const ['state'],
        ),
        {'key': key, 'state': jsonEncode(state)},
      );

  /// The last record of the realm audit [key], or null.
  Future<Map<String, Object?>?> realmAuditLast(String key) async {
    final r = await datasource.executeResult(
      'SELECT record FROM tsm_realm_audit WHERE log_key = :key '
      'ORDER BY seq DESC LIMIT 1',
      {'key': key},
    );
    return r.rows.isEmpty ? null : _json(r.rows.single.text('record'));
  }

  /// Appends the record [make] answers for the chain's tail (the last
  /// record's `seq` and `hash`, else the base's, else 0 and [genesis]) to
  /// the realm audit [key]; answers it. Every instance appends to the same
  /// chain: a `seq` another instance took first is refused by the table's
  /// key, and the record is made again on the new tail.
  Future<Map<String, Object?>> appendRealmAudit(
    String key,
    String genesis,
    Map<String, Object?> Function(int seq, String prev) make,
  ) async {
    for (var attempt = 0; attempt < _appendAttempts; attempt++) {
      final last = await realmAuditLast(key);
      int seq;
      String prev;
      if (last != null) {
        seq = last['seq']! as int;
        prev = '${last['hash']}';
      } else {
        final base = (await realmAuditState(key))['base'];
        seq = base is Map ? (base['seq'] as int? ?? 0) : 0;
        prev = base is Map ? '${base['hash'] ?? genesis}' : genesis;
      }
      final record = make(seq + 1, prev);
      final added = await datasource.executeCommand(
        _sql.insertInto('tsm_realm_audit', {
          'log_key': ':key',
          'seq': ':seq',
          'record': ':record',
          'at': ':at',
        }, ignoreConflict: true),
        {
          'key': key,
          'seq': seq + 1,
          'record': jsonEncode(record),
          'at': '${record['at']}',
        },
      );
      if (added > BigInt.zero) return record;
    }
    throw TomSecretsStoreDatabaseException(
      'the realm audit $key was not appended to: other appends kept taking '
      'its next record',
    );
  }

  /// The records of the realm audit [key] after [from], at most [limit], in
  /// order.
  Future<List<Map<String, Object?>>> realmAuditSince(
    String key,
    int from, {
    required int limit,
  }) async {
    final r = await datasource.executeResult(
      'SELECT record FROM tsm_realm_audit WHERE log_key = :key AND seq > :from '
      'ORDER BY seq LIMIT ${limit.clamp(1, 100000)}',
      {'key': key, 'from': from},
    );
    return [for (final row in r.rows) _json(row.text('record'))];
  }

  /// The `seq` and `at` of the records of the realm audit [key] up to
  /// [upTo], in order.
  Future<List<({int seq, String at})>> realmAuditTimes(
    String key,
    int upTo,
  ) async {
    final r = await datasource.executeResult(
      'SELECT seq, at FROM tsm_realm_audit WHERE log_key = :key '
      'AND seq <= :upTo ORDER BY seq',
      {'key': key, 'upTo': upTo},
    );
    return [
      for (final row in r.rows)
        (seq: int.parse(row.text('seq')!), at: row.text('at') ?? ''),
    ];
  }

  /// Deletes the records of the realm audit [key] up to [upTo].
  Future<void> dropRealmAudit(String key, int upTo) =>
      datasource.executeCommand(
        'DELETE FROM tsm_realm_audit WHERE log_key = :key AND seq <= :upTo',
        {'key': key, 'upTo': upTo},
      );

  /// Runs [body] holding the realm audits' lock across every instance: an
  /// acknowledgement (and the drop it may allow) changes a realm audit's
  /// state alone.
  Future<T> lockedRealmAudit<T>(Future<T> Function() body) =>
      datasource.withSessionLock('tsm-realm-audit', body);

  // --- sealed secrets ------------------------------------------------------

  /// The sealed entry of [handle], or null.
  Future<String?> secret(String handle) async {
    final r = await datasource.executeResult(
      'SELECT sealed FROM tsm_secret WHERE handle = :handle',
      {'handle': handle},
    );
    return r.rows.isEmpty ? null : r.rows.single.text('sealed');
  }

  /// Keeps the sealed entry [sealed] under [handle].
  Future<void> putSecret(String handle, String sealed) =>
      datasource.executeCommand(
        _sql.upsert(
          'tsm_secret',
          {'handle': ':handle', 'sealed': ':sealed'},
          conflictKey: const ['handle'],
          updateColumns: const ['sealed'],
        ),
        {'handle': handle, 'sealed': sealed},
      );

  /// Forgets the entry of [handle].
  Future<void> deleteSecret(String handle) => datasource.executeCommand(
    'DELETE FROM tsm_secret WHERE handle = :handle',
    {'handle': handle},
  );
}
