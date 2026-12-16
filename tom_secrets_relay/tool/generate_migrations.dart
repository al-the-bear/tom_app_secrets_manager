// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// Writes the store's migrations in PostgreSQL's and SQLite's words: each
/// canonical script under `migrations/` (MariaDB's spelling) through
/// `PostgresSqlDialect` and `SqliteSqlDialect` into `migrations_postgresql/`
/// and `migrations_sqlite/`, at the same paths, with a header naming the file
/// it came from. The generated files are never edited: change the canonical
/// file and run this again. `test/migrations_test.dart` fails when they are
/// not current.
///
///   dart run tool/generate_migrations.dart
library;

import 'dart:io';

import 'package:tom_secrets_relay/tom_secrets_relay.dart';

void main() {
  final written = tomSecretsWriteGeneratedMigrations(Directory.current.path);
  stdout.writeln('wrote $written generated migrations');
}
