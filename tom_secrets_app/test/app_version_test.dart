// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tom_secrets_app/src/app_version.dart';

void main() {
  test('the version the one-instance channel names is the pubspec\'s', () {
    final pubspec = File('pubspec.yaml').readAsLinesSync();
    final line = pubspec.firstWhere((l) => l.startsWith('version: '));
    final version = line.substring('version: '.length).split('+').first;
    expect(tomSecretsAppVersion, version);
  });
}
