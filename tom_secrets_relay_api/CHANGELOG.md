# Changelog

## 0.9.0

- **[D]** The endpoints `POST /confidential/challenge` and
  `POST /confidential/release` (`confidentialChallenge`,
  `confidentialRelease`, public): a confidential server's challenge and
  its release request (protocol.md 6.11).

## 0.8.0

- **[D]** The endpoints `POST /enroll` and `POST /enroll/status`
  (`enroll`, `enrollStatus`, public): a workload machine's enrollment
  request and its state (protocol.md 6.27).

## 0.7.0

- `TomSecretsRelayServerConfiguration.configurationSections` declares the
  relay's `config=` argument, so `tom_core_server` 1.36.0's strict
  configuration starts the relay with it.

## 0.6.0

- **[D]** `storeSubscribe`: `GET /v1/store/subscribe`, a device's
  subscription to its realm (protocol.md 6.17); the reflection segment
  regenerated.

## 0.5.0

- `e2e`: the WebSocket `/v1/e2e`, one end-to-end stream to the server
  link key behind a third-party tunnel (protocol.md 6.22, R4); public, the
  device authenticates inside the stream.

## 0.4.0

- The relay's endpoints (pairing, links, mailbox, tunnels) leave the
  interface: `tom_core_relay`'s `TomRelayService` serves them beside it.
  `TomSecretsRelayRoles.instance` and `.recipient` are removed
  (`TomRelayRoles`). On `tom_core_server` 1.29.0.

## 0.3.0

- The endpoints declare the roles they need (`TomSecretsRelayRoles`,
  `@TomRoleAccess`); on `tom_core_server` 1.28.0.

## 0.2.1

- On `tom_core_server` 1.26.0.

## 0.2.0

- The store's tables as annotated entities: `TomSecretsRealmRow`
  (`tsm_realm`), `TomSecretsDeviceListRow` (`tsm_device_list`),
  `TomSecretsInvitationRow` (`tsm_invitation`), tenant tables of the
  data source `tsm_store`; the configuration's `database` section.

## 0.1.0

- The tsm server's annotated classes moved out of `tom_secrets_relay`: the
  endpoint service interface `TomSecretsRelayService` and the server
  configuration `TomSecretsRelayServerConfiguration`, with their own
  reflection segment.
