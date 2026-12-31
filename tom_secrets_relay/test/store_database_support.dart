// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The store's database in the tests: SQLite (a file in the store's
// directory) by default; PostgreSQL when TSM_POSTGRES_HOST names one
// (buildkit -p tom_secrets_build :pipeline ci -- :object starts it in a throwaway container with
// TSM_POSTGRES_PORT, TSM_POSTGRES_USER and TSM_POSTGRES_PASSWORD), each
// harness then in a database of its own. Never a real server; demo data
// only.

import 'dart:io';
import 'dart:math';

import 'package:tom_core_server/tom_core_server.dart';

final Map<String, String> _env = Platform.environment;

/// Whether the tests run the store on PostgreSQL.
bool get testsOnPostgres => (_env['TSM_POSTGRES_HOST'] ?? '').isNotEmpty;

/// The settings of the PostgreSQL database [database].
Map<String, dynamic> postgresSettings(String database) => {
  'type': 'postgresql',
  'host': _env['TSM_POSTGRES_HOST'],
  'port': int.parse(_env['TSM_POSTGRES_PORT'] ?? '5432'),
  'username': _env['TSM_POSTGRES_USER'] ?? 'postgres',
  'password': _env['TSM_POSTGRES_PASSWORD'] ?? '',
  'databaseName': database,
  'sslMode': 'disable',
};

/// A new, empty PostgreSQL database for one test; answers its settings.
/// Reflection must be initialised (the data-source types are reflected).
Future<Map<String, dynamic>> freshPostgresDatabase() async {
  final r = Random.secure();
  final name =
      'tsm_${[for (var i = 0; i < 6; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join()}';
  const admin = 'tsm_test_admin';
  final info = TomDataSourceInfo(admin, postgresSettings('postgres'));
  await info.initialize();
  try {
    await (info.datasource as TomSqlDatasource).executeCommand(
      'CREATE DATABASE $name',
      const {},
    );
  } finally {
    TomDataSourceInfo.datasources.remove(admin);
    await info.datasource.close();
  }
  return postgresSettings(name);
}

/// The `database:` settings of a test's store: a fresh PostgreSQL database
/// when the tests run on PostgreSQL, else none (SQLite).
Future<Map<String, dynamic>> testStoreDatabase() async =>
    testsOnPostgres ? await freshPostgresDatabase() : const {};
