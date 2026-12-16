# tom_secrets_relay_api

The tsm server's annotated classes, in a package of their own so the
server's reflection is generated again only when they change:

| Class | What it is |
| --- | --- |
| `TomSecretsRelayService` | the endpoint service interface (`@TomService`, `@TomEndpoint`, `@TomWebSocketEndpoint`): the relay's mailbox, pairing and link endpoints and the store's endpoints under `/v1` |
| `TomSecretsRelayServerConfiguration` | the server configuration (`tom_core_server`'s keys and the server's own sections `relay:`, `store:`, `owner:`, `storage:`, `tunnel:`, `keys:`, `database:` as read) |
| `TomSecretsRealmRow`, `TomSecretsDeviceListRow`, `TomSecretsInvitationRow` | the store's tenant tables `tsm_realm`, `tsm_device_list`, `tsm_invitation` of the data source `tsm_store` (`@TomTenantTable`): a client's realms, device lists and invitations, each row its record's JSON |

The server endpoints take and answer `shelf` requests and responses
directly, so the package holds no data-transfer classes.

[`tom_secrets_relay`](../tom_secrets_relay/README.md) implements the
service (`TomSecretsRelayServer`), parses the sections into its settings
(`relaySettings`, `storeSettings`) and links its program's reflection
against this package's segment and tom_core's.

## The reflection segment

`lib/src/tom_secrets_relay_api.reflection_segment.dart` holds the mirror
data of these classes, with its fingerprint in the manifest beside it;
both are generated and committed. **Regenerate it when an annotated class
changes** (an endpoint added, renamed or annotated differently, a
configuration field or a table column added), then the server's program file:

```sh
cd app_secrets_manager/tom_secrets_relay_api && buildkit :reflectiongenerator
cd ../tom_secrets_relay && buildkit :reflectiongenerator
```

`buildkit :reflectiongenerator --check --segment-only` here tells whether
the committed segment is current. A change to the server's implementation
alone needs neither.

## Tests

`dart test` (or `testkit :test`): the endpoints as the server sees them
through the segment, and the configuration's sections set by reflection.

## License

BSD-3-Clause (`LICENSE`).
