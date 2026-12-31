# Tom Secrets Relay

The Tom Secrets Manager's optional relay server: a `tom_core_server`
application that carries a pairing, an approval link or a share between
devices that do not reach each other on the network or over the VPN. It
sees only ciphertext: the pairing's and the link's own handshakes run inside
its channels, and a mailbox item is an `age` package. It imports no vault
format. The relay itself — the nameplates and channels, the mailbox and
its recipient proofs, the tunnels — is the framework's `tom_core_relay`,
given tsm's recipient proof (the proof text encrypted with `age` to the
member key) and its check of a server's signed tunnel registration.

**[D]** It is also the **tsm server**, a store that keeps vaults for
clients (protocol.md 6.16 to 6.18): clients with policies, realms with
their own storage (`local`, `github`, `path`, or `object`: an
S3-compatible bucket or Google Cloud Storage with the server's workload
identity, several server instances on one bucket, protocol.md 6.24),
devices authenticated by a
signed challenge against the device lists the clients' admins sign, and
an owner key that alone administers clients, or several owner keys
with a threshold, the server's keys optionally wrapped by a cloud KMS
(protocol.md 6.26). It keeps ciphertext only.

The apps reach it as the relay `tsm:<url>` (`tom_secrets_core`'s
`TomSecretsServerRelay`), listed in the desktop app's Sharing › Relays.

Hosting one — building and configuring it, the instance tokens, the limits
and blocks, a reverse proxy, health checks, storage, logs and upgrading —
is the [operator's guide](doc/user_guide.md). The deployment kits in
`deploy/` (Docker Compose with MinIO and a relay for R3, a Helm chart and
plain Kubernetes manifests, examples for AWS, Google Cloud and Azure) and
the backups to a folder, a bucket or a git repository, plain or sealed to
the owner's backup keys, are in
[Deploying the tsm server](doc/deployment.md).

## What it serves

| Endpoint | Purpose |
| --- | --- |
| `POST /v1/pair` | allocates a nameplate (1–999, the pairing code's number) and its join ticket (four letters) for 10 minutes: `{nameplate, ticket, expires}` |
| `GET /v1/pair/<nameplate><ticket>` (WebSocket) | the first two connections are joined, every binary frame of one sent to the other; a third, a wrong or missing ticket, an unknown or expired nameplate all get the same 404; the nameplate is released when a side leaves, or at its expiry |
| `GET /v1/link/<link-id>` (WebSocket) | the approval link: two connections joined, no expiry while both stay; a side alone waits up to 24 hours; a third is refused; the instance token in token mode |
| `PUT /v1/mailbox/<recipient>/<item-id>` | stores one `age` package; header `Tsm-Expires` (ISO 8601, at most 30 days ahead); the instance token in token mode; 409 when the id exists |
| `POST /v1/mailbox/<recipient>/challenge` | the recipient's proof: the body is the full recipient string (`age1pq1…`), which must hash to `<recipient>`; the answer, encrypted with `age` to it, is `tsm-relay-proof-v1 <relay> <recipient> <token>`, the relay named as the client reached it |
| `GET /v1/mailbox/<recipient>` | the items waiting: `{items: [{id, size, received, expires}]}`; needs the proof |
| `GET` / `DELETE /v1/mailbox/<recipient>/<item-id>` | one item, or deletes it; needs the proof |
| `GET /health`, `GET /ready` | the container's probes |
| **[D]** `GET /v1/identity` | the server's identity key, fingerprint and words, and the owner key's |
| **[D]** `GET /v1/store/challenge?clientNonce=` | a single-use nonce for 60 s, signed with the identity key (`store.challenged`) |
| **[D]** `POST /v1/store/session` | a signed `store.auth` answered with a session (`store.session`, 15 minutes); a device listed with a slot key only (a server-mode host) names its `slotKeyId` and gets the token as `sealedToken`, an `age` file to its slot key, for a session that only reads |
| **[D]** `POST /v1/store/ops` | one store operation in a session (`Authorization: Tsm <token>`): `store.head`, `store.write`, `store.delete`, `store.history`, `store.devices`, `store.devices.set`, `store.admins.set`, `store.log.proof`, `store.heads.put` (the head log, protocol.md 6.21); or a client-admin request signed by itself (`store.signed`: `store.realms`, `store.realm.create`, `store.realm.remove`) |
| **[D]** `PUT` / `GET /v1/store/blobs/<client>/<realm>/<blob>` | uploads a vault file before its write, or fetches one (`If-None-Match: "<blob>"` answered 304); the session's realm only |
| **[D]** `POST /v1/owner` | an owner request signed with the owner key (`owner.request`), invitations among them (`owner.invite.create`, `owner.invites`, `owner.invite.revoke`) |
| **[D]** `GET /v1/server-key` | the identity key and the server link key's statement (`store.serverKey`) |
| **[D]** `GET /v1/tunnel/<server>/serve` | WebSocket: a server's outbound tunnel, registered with an instance token and the signed `tunnel.register` |
| **[D]** `GET /v1/tunnel/<server>` | WebSocket: a device's stream to a registered server, end to end encrypted to its link key; the relay carries bytes only |
| **[D]** `GET /v1/invite/<invitation>` | WebSocket: an invitation's redemption (protocol.md 6.19), approval-link frames, at most `store.invitationOpensPerHour` per address |
| **[D]** `GET /v1/e2e` | WebSocket: one end-to-end stream to the server link key behind a third-party tunnel (Cloudflare Tunnel, Tailscale Funnel; protocol.md 6.22, R4), carried to the server's own listener; needs `relay.publicUrl`, at most `relay.tunnels.streamsPerServer` at once |

- `<recipient>` is the member's fingerprint: the base32 SHA-256 of the
  hybrid recipient string, 52 lower-case characters.
- The instance token and the proof travel as `Authorization: Bearer`. A
  proof's token opens the mailbox for one request within 5 minutes; the
  client sends it only when the challenge names the relay it asked
  (`relay.publicUrl`, else the trusted proxy's `X-Forwarded-Host`, else
  `Host`), so a relay that passes another relay's challenge on gets nothing
  it could use there. The relay claims the header under `/v1/`,
  so `tom_core_server` never reads it as one of its own JWTs.
- A refusal of the relay answers `{"error": "…"}` with its status, a store
  or owner refusal the protocol's `error` message (`kind`, `message`,
  `details.reason`); a 429 carries
  `Retry-After`. A WebSocket the relay ends gets a close code from 4000: 4000
  the other side left, 4400 a frame that is not binary, 4401 no token, 4404 no
  pairing waits under that nameplate (unknown, expired, taken, or without its
  ticket), 4408 its time ran out, 4409 two sides are on the link, 4413 a frame
  or channel too large, 4429 too many links, 4503 the relay stops.
- Every `link.pingSeconds` (30 by default; 0 switches it off) the relay
  sends the text frame `ping` on every pairing channel and approval link,
  so a reverse proxy's idle timeout does not close a link that carries
  nothing between prompts; clients ignore it.
- Every other path, the framework's own services among them, answers 404.

## Protection

- **Who may send:** token mode (the default) takes mailbox puts and links only
  with an instance token, one per team or user; open mode takes them from
  anyone. Pairing needs no token in either mode, but the join ticket of the
  pairing code; reading a mailbox always needs the proof. A relay in token
  mode without tokens says so at start-up.
- **Address filters:** a deny and an allow list of CIDR ranges, IPv4 and
  IPv6, checked first (403).
- **Denial of service:** an address making more than 10 requests in a
  second, 120 in a minute or 2,000 in a day is blocked: its connections are
  closed without an answer, 24 hours the first time, 48 the second, a week
  the third, each further block twice the one before. The block list is
  kept in the storage directory, so a restart lifts no block. `/health`
  and `/ready` are not counted. The client (`tom_secrets_core`'s
  `TomSecretsServerRelay`) paces itself at about half of that (5 a second,
  60 a minute, 1,000 a day per relay and process), so a device's normal
  use never comes near a block.
- **Limits** (429 with `Retry-After`): 10 nameplates and 20 pairing
  connections per address per hour, 64 KB per frame and 1 MB per pairing
  channel; 10 open links per token and 120 link connections per address
  per hour, 64 KB per frame; 30 puts per token (open mode: per address) per
  hour, 1 MB per item, 200 items or 50 MB per recipient, 50 items or 10 MB
  per sender and recipient; 120 proof challenges per caller address per
  hour.
- **Expiry:** a job every 10 minutes deletes expired items and closes
  expired nameplates.
- **Logging:** method, route, status, size and duration; never a body; a
  recipient only as its first 8 characters.

## Running it

```text
dart run bin/tom_secrets_relay.dart config=relay.yaml
```

`relay.example.yaml` lists every setting with its default, and the
[configuration reference](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/configuration.md#the-relay-servers-relayyaml)
explains each:
`tom_core_server`'s keys at the top (`port`, `host`, `logLevel`; use
`production` for info, warnings and errors), the relay's under `relay:`.
The environment and `key=value` arguments override the file. The relay
listens on plain HTTP (port 47910 by default) behind a reverse proxy that
terminates TLS and forwards the WebSockets; it trusts `X-Forwarded-For`
only from the addresses in `relay.trustedProxies` (the loopback by
default; in a container, the address the proxy's requests arrive from).
Nameplates and channels live in memory; the mailbox in the storage
directory, one file per item with a JSON index per recipient. The store's
tenancy is in a SQL database (`database:`): a SQLite file in the storage
directory by default, a MariaDB or PostgreSQL database shared by several
instances; an older server's `tenancy.json` and `secrets.json` are taken
in at the first start. The
framework's resource-key protection is on: only the relay's routes, all
public, are served. The relay runs on `tom_core_server`'s components: its
address filters, denial-of-service limits and escalating blocks on the
framework's rate limiting (the block list in a datasource:
`tom_secrets_relay blocks list|lift`), `/ready` on its health checks (the
datasources, the storage, the bucket), the metrics (`metricsEndpoint`,
`otlpEndpoint`, off by default), the store's audit on its audit trail with
anchors signed by the identity key (`tom_secrets_relay audit list`), and
the store's secret store as a `TomSecretStore` sealed with `tom_crypto`'s
AES-256-GCM.

`tom_secrets_relay health [config=<file>]` is a health check instead: it
asks the running relay's `/health` on the configured host and port (the
loopback when it listens on every address) and exits 0 when it answers 200,
else 1.

### In a container

The `Dockerfile` builds the image: the AOT bundle (`dart build cli`, the
executable and `tom_pqc`'s native library) on `scratch` with the Dart
image's `/runtime`, running as uid 65532, its health check the `health`
mode above.

```text
# from the repository's root: the package and tom_secrets_relay_api
docker build -f tom_secrets_relay/Dockerfile -t tom_secrets_relay .
docker run -d --network host --read-only --cap-drop ALL \
  -v "$PWD/relay.yaml:/config/relay.yaml:ro" -v "$PWD/data:/data" \
  tom_secrets_relay
```

The published image is `ghcr.io/al-the-bear/tom-secrets-server:<version>`
(amd64 and arm64, signed with cosign, its SBOM attested). Mount the
configuration at `/config/relay.yaml` and give the storage a volume at
`/data` (`relay.storage: /data`) and the backups one at `/backups`; the
image's own folders belong to uid 65532, so an empty named volume does
too. With host
networking, bind it to the loopback (`host: 127.0.0.1`) behind the proxy and
keep the default `trustedProxies`; with a published port, trust the address
the proxy's requests arrive from inside the container instead.
`buildkit -p tom_secrets_build :pipeline ci -- :relay` builds the image too.

## Development

- The annotated classes (the endpoint service interface and the
  configuration class) are in
  [`tom_secrets_relay_api`](../tom_secrets_relay_api/README.md), with their
  own reflection segment. After one of them changes, run
  `buildkit :reflectiongenerator` there first, then here: this package's
  `bin/tom_secrets_relay.reflection.dart` is linked against that segment and
  tom_core's and holds only the implementation `TomSecretsRelayServer` and
  the classes of packages without a segment. A change to the implementation
  alone needs no regeneration. `buildkit :reflectiongenerator --check`
  verifies it and writes nothing.
- The store's tables are `tom_secrets_relay_api`'s annotated entities and
  the migration tree `migrations/` (canonical, MariaDB's spelling).
  `migrations_postgresql/`, `migrations_sqlite/` and
  `lib/src/store/store_migrations.g.dart` (all three embedded in the
  server) are generated from it: after changing `migrations/`, run
  `dart run tool/generate_migrations.dart`; `test/store_database_test.dart`
  fails while they are behind.
- The tests (`testkit :test`) start the relay in the test's process:
  pairing, links, the mailbox with the proof, both modes, the filters and
  the blocks; with two real secrets services, the approval link through
  the relay, and a share put by a service's `relay.put` into members'
  mailboxes and read there with their keys. The store runs on SQLite;
  `buildkit -p tom_secrets_build :pipeline ci -- :object` runs the store tests on PostgreSQL and
  the object storage against MinIO, two server instances as processes of
  their own on one database and one bucket; `buildkit :pipeline ci -- :gcs` the object
  storage with `credentials: gcp` against a GCS emulator.

## Licence

BSD 3-Clause ([LICENSE](LICENSE)). The relay links no copyleft package
(`tom_secrets_build`'s licence boundary checks it).
