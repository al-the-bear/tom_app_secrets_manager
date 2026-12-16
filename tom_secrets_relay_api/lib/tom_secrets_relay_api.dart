// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The tsm server's annotated classes: the endpoint service interface
/// ([TomSecretsRelayService]) and the server configuration class
/// ([TomSecretsRelayServerConfiguration]) and the store's tenant tables
/// ([TomSecretsRealmRow], [TomSecretsDeviceListRow],
/// [TomSecretsInvitationRow]), reflected in this package's own
/// segment (`lib/src/tom_secrets_relay_api.reflection_segment.dart`).
/// `tom_secrets_relay` implements the service and links its program's
/// reflection against this segment and tom_core's.
library;

export 'src/relay_configuration.dart';
export 'src/relay_service.dart';
export 'src/store_tables.dart';
