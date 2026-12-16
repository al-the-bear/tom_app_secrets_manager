// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The user's input idle time as a test service reads it: always active,
/// so a service started by a test never relocks on idle while the person at
/// the machine is away (the real source reads the desktop session's idle
/// time). Demo data only.
library;

import 'package:tom_secrets_service/tom_secrets_service.dart';

/// An idle source whose user is always active.
final class ActiveUserIdle implements TomSecretsIdleSource {
  /// Always active.
  const ActiveUserIdle();

  @override
  Future<Duration?> idleTime() async => Duration.zero;
}
