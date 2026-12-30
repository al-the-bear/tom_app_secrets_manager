# Changelog

## Unreleased

- **[D]** The key harness's control `POST /control/grant-import`
  (`{"key": "keys/uam/<name>"}` or `?key=`): the principal granted the key
  operations and `import` at another path of the harness vault, so a test
  outside the relay imports a key there; `TomSecretsKeyHarness.grantImport`.

- **[D]** The key service's path `/v1/keys` is claimed
  (`TomEndpointCredentials`): a principal's OIDC token in
  `Authorization: Bearer` is verified by the key service alone; the server
  no longer reads it as its own token or logs a warning per request.

- On `tom_core_server` 1.48.1 (http2 3) and `tom_secrets_client` 0.4.17;
  the end-to-end tests run against `tom_secrets_service` 0.137.0 and
  `tom_secrets_core` 0.6.33.

- **[D]** Key Vault (K4, `keys.kms: azure:...`) is reached with the pod's
  own identity under AKS workload identity (`AZURE_FEDERATED_TOKEN_FILE`,
  `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`; `tom_core_cloud_credentials`'
  `TomAzureCredential.fromEnvironment`), else the managed identity, the
  user-assigned one `AZURE_CLIENT_ID` names first. `values-aks.yaml` uses
  workload identity (the service account's client-id annotation, the pod
  label); `doc/deployment.md` says how to set it up.

- **[D]** The Helm chart 0.34.0: its defaults name the released versions,
  the server image (`appVersion`) 0.29.0 and the node image of the node
  service, the sidecar, the gateway and the sync controller 0.137.0; the
  plain manifests, the Compose example and the ECS task definition with
  them. `tom_secrets_build`'s `chart_versions_test.dart` holds them level.

- **[D]** The Helm chart 0.33.0: `metrics.enabled` (port 9464) gives the
  node service and the gateway the operations listener
  (`TSM_METRICS_LISTEN`: `/health`, `/ready`, `/v1/version`, `/metrics`),
  its container port and NetworkPolicy ingress (`metrics.allowFrom`);
  `gateway.readiness: https` probes `GET /ready` on the gateway's HTTPS
  listener (protocol.md 6.32; service images 0.102.0 and later).

- **[D]** The Helm chart 0.32.0: the gateway's Deployment updates one member
  at a time (`maxSurge: 1`, `maxUnavailable: 0`) and its `preStop` waits 5
  seconds until the member left the Service's endpoints before its SIGTERM
  drains it (protocol.md 6.31); the node service's and the gateway's pods
  have 30 seconds to end (`terminationGracePeriodSeconds`).
- `tomSecretsGitHubTokenCheck` takes a `retryPolicy` (default
  tom_github_api's, which retries server errors and rate limits).

- **[D]** The Helm chart 0.31.0: grants by image signature for the node
  service: `nodeService.sigstore.trustRoot` (Sigstore's
  `trusted_root.json` or `{fulcio, rekor}`, written into a ConfigMap,
  mounted and named in `TSM_SIGSTORE_TRUST_ROOT`) or `.existingConfigMap`,
  `.insecureRegistries` (`TSM_SIGSTORE_INSECURE_REGISTRIES`) and
  `.registryPorts` (the NetworkPolicy's egress to the registries).
- **[D]** The Helm chart 0.30.0 (protocol.md 6.31): the node service, the
  sidecar, the gateway and the sync controller name `TSM_STATE_DIR` (and
  still `TSM_DATA_DIR`, which images before 0.96.0 read alone); the
  sidecar, gateway and sync controller, whose state lives in memory
  (members as cattle), say `TSM_STATE_EPHEMERAL=1` for the node image's
  `tsm doctor --state`.

## 0.29.0

- **[D]** A realm's head log and audit chain are kept in the store's
  database, so several instances serving one realm keep one log and one
  chain (protocol.md 6.17, 6.21, 6.24): `tsm_head_leaf` (each leaf once, at
  the index the log's size gave; an index another instance took first is
  chosen again), `tsm_realm_audit` and `tsm_realm_audit_state` (records
  appended in order across instances, the acknowledgements and the base
  under the lock `tsm-realm-audit`), migration
  `[3]-create_shared_logs.sql` with its PostgreSQL and SQLite forms. Every
  instance signs the same tree head size and root and the same audit head.
  An instance's audit records reach the client admins subscribed to the
  others by a note on the bus (`q` the first record's `seq`, `n` how many),
  read back from the database. An older server's `logs/<client>/<realm>.json`
  and `realm-audit/<client>/<realm>.*` are taken in at the realm's first
  use and kept as `.migrated`; the backup export reads the database (its
  format unchanged), a restore's files are taken in the same way.
- `TomSecretsRealmHeadLog` and `TomSecretsRealmAudit` are exported; their
  reads and appends are asynchronous.

## 0.28.0

- **[D]** The owner proposals waiting for more owner-key signatures (K3,
  protocol.md 6.26) are kept in the store's database (`tsm_owner_proposal`,
  migration `[2]-create_owner_proposal_table.sql` with its PostgreSQL and
  SQLite forms), so every instance of a server lists and cosigns them. A
  cosignature reads, extends and writes a proposal (or deletes the one it
  completes) under a session lock every instance takes
  (`TomSecretsStoreDatabase.lockedOwnerProposals`), and only the instance
  that deleted it applies the request, once. An older server's
  `owner-proposals.json` is taken in at the first start and kept as
  `owner-proposals.json.migrated`.
- At most 64 owner proposals wait at once (protocol.md 11); one more is
  refused `rate_limited`, reason `proposals`.

## 0.27.0

- **[D]** A confidential VM's slot key released by the tsm server
  (protocol.md 6.11; security.md, The tsm server as the releasing party):
  a client admin keeps a server's expectation with its escrowed slot key
  in one of the client's realms (`confidential.set`, `.get`, `.remove`,
  `.list`, signed client-admin requests), sealed in the store's secret
  store (`confidential/<client>`) and never answered back. A confidential
  server whose approvers do not answer asks a single-use challenge
  (`POST /v1/confidential/challenge`) and sends its evidence bound to it
  and to this server's identity (`POST /v1/confidential/release`); the
  server runs the approvers' check (`tom_secrets_attestation`) and answers
  the slot key sealed to the guest's one-time key. Every escrow, release
  and refusal goes into the realm's audit. 20 requests a minute per
  address on `/v1/confidential`; `store.confidential` names other vendor
  services and roots.

## 0.26.0

- **[D]** `store.realms` answers the client's `policy` (protocol.md 6.18),
  so a device shows its limits ("1 of 3 realms used") before it asks;
  `owner.clientInfo` and `owner.clientList` count the distinct devices the
  client's device lists name (`usage.devices`), never their keys.

## 0.25.1

- **[D]** The tenant key service's AWS identity (protocol.md 6.33):
  `store.awsStsRegions` (default `us-east-1`) lists the STS regions a
  `TSM-AWS` proof may be signed for, `store.awsStsEndpoints` replaces the
  endpoints it may name (a VPC endpoint, a test's fake); a proof naming
  any other endpoint is refused before anything is sent. Tested against a
  fake STS: the trusted role accepted, another role, account or server
  refused, a replayed proof refused without reaching STS, STS down
  `unavailable`.

## 0.25.0

- **[D]** The tenant key service (protocol.md 6.33): `POST /v1/keys`
  wraps, unwraps, reads the version and status of, rotates and imports a
  client's own AES-256 key-encryption keys for a principal proving a
  workload identity the client trusts (an OIDC token checked against its
  issuer's discovery and key set, or an AWS identity proof); per-key
  grants (`encrypt`, `decrypt`, `read`, `rotate`, `import`); the client's
  admins manage keys, trusts and grants as signed requests (`key.*`);
  disabled, deleted and pending keys refused with their own kinds; a
  wrapped import (CKM_RSA_AES_KEY_WRAP) through a per-vault RSA-3072
  import key, pending until confirmed and discarded after an hour; every
  request and refusal in the realm's audit with its request id; 600
  requests per address and minute (`TomSecretsKeyService`).
- **[D]** `tom_secrets_relay keyharness` and `TomSecretsKeyHarness`: a
  throwaway server with a test tenant, key and issuer, and controls that
  disable, enable, delete and rotate the key, revoke the grant, and cut
  and restore the service, for other products' integration tests.

## 0.24.2

- **[D]** The Helm chart 0.24.0 also runs the node service (K-A,
  protocol.md 6.29): `nodeService.enabled` adds a DaemonSet of the secrets
  service on every node (the host's PID namespace, the pods' socket on a
  hostPath, its state on the node, one node at a time, ready once
  unlocked), its service account with `nodes/proxy` `get` and a
  NetworkPolicy; `server.enabled: false` runs it without the tsm server.
  The deployment guide points to the Kubernetes guide.

## 0.24.1

- **[D]** A request with a platform proof (E4, protocol.md 6.27) is kept
  for the client's admins like any other; the group's enrollment agent
  verifies it against the group's policy and answers it here. The
  deployment guide's *The machines that use the secrets* names, per
  platform, the policy rule, `TSM_ENROLL_PROOF`, what the machine needs
  and what the approver reaches (no RBAC or TokenReview permission for
  Kubernetes). Built on age 0.5.3, core 0.6.3, service 0.86.0.
- A server that stops closes its subscriptions with 1000: the 1001 it
  sent is refused by `web_socket` 1.x as a peer's code, which made the
  stop fail with a subscription open.

## 0.24.0

- **[D]** Enrollment requests (protocol.md 6.27): `POST /v1/enroll`
  (`enroll.request {request, client, realm}`, public; the request must
  carry the signatures of the key it names) keeps a workload machine's
  request sealed for the client's admins, who list and answer it
  (`store.enrollments`, `store.enroll.answer`); `POST /v1/enroll/status`
  tells the machine `waiting`, `approved` with the group key file's
  locator, `refused` or `expired`. At most 32 waiting per client, 32 KiB
  each, kept 7 days; 12 enrollment requests per address a minute.

## 0.23.0

- **[D]** Backup targets (protocol.md 6.25): `tom_secrets_relay backup
  --to <target>` (repeatable) sends the export to `path:<folder>`,
  `object:<bucket>/<prefix>` (with `store.backupObject`; keys sealed by
  `storage backup-keys`, or `role` / `gcp`) and `git:<repository>` (one
  commit on `main` replacing `current/` or `current.tsm-backup`; a bare
  repository on disk, made when missing, or an `https` remote with the
  token sealed by `storage backup-git-token`), each with
  `last-backup.json`. A target that fails is `unavailable` after the
  export is kept.
- **[D]** Sealed backups (B3): `--sealed` (to `store.backupRecipients`)
  or `--seal-to <recipients file>` writes `tsm-backup-<time>.tsm-backup`:
  the canonical header line and an `age` file to hybrid recipients, its
  manifest bound to the header (`headerHash`); it names no client.
  `backup keygen <file>` makes a backup identity. `restore` takes a plain
  or sealed export from a file, a folder, `object:` or `git:`, a sealed
  one with `--identity`.
- **[D]** `storage.keysDirectory`: the key files in a folder of their own,
  which several instances take read-only (a Kubernetes Secret); `owner
  show` also makes the link key, so the whole set is prepared before the
  first start.
- A backup folder that exists (a volume's root) keeps its mode; only a
  folder the server makes is set to 0750.
- The image has `/data` and `/backups` owned by uid 65532, so empty named
  volumes are writable; it is published as
  `ghcr.io/al-the-bear/tom-secrets-server`.
- Deployment kits in `deploy/`: Docker Compose (MinIO, a relay for R3,
  Caddy), a Helm chart and plain Kubernetes manifests, examples for EKS,
  ECS Fargate, GKE and AKS; the guide `doc/deployment.md`.
- `restore --token a/b=VAR` is parsed again (a value holding `=` was
  dropped).

## 0.22.0

- **[D]** The store is off by default (`store.enabled`, default false):
  without it the server is the relay alone, answers every store path 404
  `unsupported` and makes no key, database or store folder.
- **[D]** Backups (protocol.md 6.25, B1): `owner.backup.run`
  (`tom_secrets_relay backup [target=path:<folder>]`) writes a tar export
  (`manifest.json` first, then the server's public keys and every
  client's records, realms, device lists, kept vault versions, head log
  and realm audit; never a secret key, token or invitation) into
  `store.backupDirectory` (default `backups` beside the store's folder,
  0750, the exports 0640), keeping `store.backupKeep` (7); the snapshot is
  taken with the writes held back. `owner.backups` lists them; `/ready`
  and the `health` command name the last one. `tom_secrets_relay restore`
  puts an export (the archive or its unpacked folder) back into a stopped
  server's empty store holding the old `keys/`, every file checked
  against the manifest, `github` realms' tokens given with `--token`.
- **[D]** `tom_secrets_relay owner export <file>`: the owner key the
  server holds, written once for the owner's own vault.
- The relay starts on `tom_core_server` 1.36.0 (strict configuration):
  its `config=` argument is declared.

## 0.21.0

- **[D]** The realm's audit (protocol.md 6.17): every head read, blob
  fetch, write, removal, device-list and admin-list change and refusal of a
  realm is recorded with the device, the vault, the version, the time and
  the source address (never a blob), as a hash chain in
  `realm-audit/<client>/<realm>.jsonl` whose head the identity key signs
  (`tsm-store-audithead-v1`); also in the store's audit trail (target
  `realm`, a fetch's `blob` record with its version and address).
  `store.audit` and `store.audit.ack` read and acknowledge it as a client
  admin; a record goes once every client admin acknowledged it and it is
  30 days old.
- **[D]** The devices' subscriptions: `GET /v1/store/subscribe`, a
  WebSocket, pushes new heads of the vaults each device may read, list
  changes, a revocation (the device's connections closed with 4401), the
  session's end, outside-write alerts and the audit (to client admins),
  pinged every `link.pingSeconds`. A subscribed `github` realm's repository
  is watched every `store.watchSeconds` (new, 60) and a commit the server
  did not make is pushed; in server-only mode it is the alert
  `outside_write`. Instances on one MariaDB or PostgreSQL database pass the
  changes to each other over `tom_core_server`'s SQL invalidation channel
  (a short note; the head read from the shared storage); the realm's audit
  stays with each instance's chain.

## 0.20.0

- Files beside a vault (tsm_next3b, protocol.md 6.17): a path
  `<vault>.beside/<name>` is read, written and removed under the vault's
  device list (a shared vault's recipients file and inbox packages); it
  takes no device list of its own and is not counted in the client's
  vault quota.

## 0.19.0

- `object` storage with a Google Cloud workload identity
  (`storage.object.credentials: gcp`, protocol.md 6.24): the server's
  realms in Cloud Storage through its JSON API with the OAuth access token
  of the service account it runs as, from the metadata server; no key
  kept; `endpoint` defaults to `https://storage.googleapis.com`. The
  start-up checks are S3's (a missing bucket, a refused token or no token
  stop the start; versioning off is a warning), and a vault's index is
  written with `ifGenerationMatch`, so of two instances on one bucket only
  one wins a write. Over `tom_core_server` 1.31.0's `TomGcsBlobStore`; the
  server's bucket is a `TomBucketBlobStore`. Tested against
  fake-gcs-server (`tom_secrets_build/ci.sh :gcs`, `TSM_GCS_EMULATOR`).

## 0.18.0

- R4, a third-party tunnel in front of the server (protocol.md 6.22): the
  WebSocket `/v1/e2e` runs one end-to-end stream to the server link key
  (`tom_core_relay_client`'s tunnel session, tsm's protocol name) and
  carries its plaintext to the server's own listener; it needs
  `relay.publicUrl` (else close 4404), runs at most
  `relay.tunnels.streamsPerServer` at once (4429) and counts against
  `relay.tunnels.opensPerHour` per address. `owner.invite.create` takes
  `via` `e2e` (`invitations create --via e2e`): the link
  `tsm-invite:e2e+https://<host>/…`, an offline answer's `reach` `e2e`.
- The challenge is signed for the address the device came by: through the
  outbound tunnel its tunnel address, through `/v1/e2e` `e2e+` and the
  public URL, else as before (a server that serves several reach modes
  signs each device's).
- A request carried in from a stream (R3 or R4) is no longer taken as one
  from the loopback address: `owner.loopbackOnly` refuses it. The relay
  carries each stream to its listener itself and knows its connection.
- On `tom_secrets_relay_api` 0.5.0, `tom_secrets_core` 0.5.1,
  `tom_secrets_service` 0.77.1.

## 0.17.0

- Store sessions for a device listed with a slot key only (protocol.md
  6.17): `store.auth` with `slotKeyId` in place of `keyId` and
  `signatures` is answered with `sealedToken`, the session token in an
  `age` file to the entry's slot key (its id checked against the key); the
  session reads the vaults whose lists name the device and writes none.

## 0.16.0

- The identity and owner keys are the framework's composite identity keys
  (`tom_core_pqc`'s `TomPqcServerIdentity`; fingerprints and words from
  `tom_core_kernel`); key files, the owner set, the KMS wrap and the link
  key unchanged.
- The GitHub realms' token check is `tom_github_api`'s `GitHubTokenCheck`
  (`tomSecretsGitHubTokenCheck({baseUrl, httpClient})`); the `token_*`
  codes are unchanged.
- On `tom_secrets_core` 0.5.0, `tom_secrets_service` 0.77.0 and
  `tom_secrets_client` 0.3.0.

## 0.15.0

- The relay is `tom_core_relay` 0.2.0: its `TomRelayServer` serves the
  nameplates, the pairing and link channels, the mailbox and the tunnels
  over a `TomRelayState` (its rendezvous, mailbox, proofs and tunnels),
  with tsm's recipient proof (`TomSecretsAgeRecipientProof`) and tunnel
  registrar (`TomSecretsTunnelRegistrar`); a store server's own tunnel is
  `tom_core_relay_client`'s `TomRelayTunnelHost`. The relay's own
  rendezvous, mailbox, proofs, tunnel relay and tunnel client are removed.
  Wire, paths and answers unchanged. On `tom_core_server` 1.29.0.

## 0.14.0

- Authentication through `tom_core_server`'s request authenticators
  (1.27.0): the store's device sessions (`Authorization: Tsm`) and signed
  client-admin requests, the owner's signed requests and cosignatures, the
  instance tokens and the recipients' proofs each resolve the principal
  (and a store client as the tenant) before the handler; the endpoints
  declare `@TomRoleAccess` (`TomSecretsRelayRoles`), and a credential that
  does not hold is refused with the protocol's error, byte for byte as
  before. Only the WebSockets, a nameplate, a proof's challenge, the keys
  and the store's challenge and sign-in stay public.
- The remaining limits are `tom_core_server` rules (1.28.0) that refuse
  without blocking: nameplates, mailbox puts per instance token (per
  address without one), proof challenges, the store's challenges, its
  requests per device key, owner requests; the pairing, link, tunnel and
  invitation connections counted by the guard through the same rules
  before it refuses. Their 429s read as before (the relay's and the
  store's messages); the store's requests are counted per device key, its
  signed client-admin requests included, and a proof challenge counts
  whether it is valid or not.

## 0.13.0

- The address filters, the denial-of-service limits (three `address`
  rules counting `/v1`) and the escalating blocks run on
  `tom_core_server`'s rate limiting (`TomRateLimits`, `TomAddressFilters`,
  `TomAddressBlocks`), applied by the server's outermost middleware; the
  request that gets its address blocked is closed without an answer, as
  before. The block list is in the relay's datasource
  (`tom_rate_limit_block`: the store's database, else `relay.sqlite`);
  `blocks.json` is taken in once. `tom_secrets_relay blocks list` and
  `blocks lift <address>` on the host. `TomSecretsRelayCidr` and
  `TomSecretsRelayAddressGuard` are gone (`TomCidrRange`).
- `/ready` on `tom_core_server`'s health checks: the framework's
  (datasources, migrations) and the relay's (the storage directory, the
  store's bucket, the last backup). The framework's metrics endpoint and
  OTLP export, configured by its keys, off by default.
- The store's audit on `tom_core_server`'s audit trail (`TomSqlAuditSink`
  in its database): invitations, the owner's changes with their signers,
  the head logs' appends with the tree heads they sign, the blobs
  fetched; anchors signed with the identity key in `audit-anchors/`.
  `owner.audit` (protocol.md 6.18) and `tom_secrets_relay audit list` ask
  it across every instance. `audit.jsonl` is taken in once.
- The secret store seals with `tom_crypto`'s `TomAead` (AES-256-GCM, the
  same format).
- On `tom_core_server` 1.26.0: the conditional writes of `object` realms
  through `putIfAbsent` / `putIfMatch`.

## 0.12.0

- The tenancy in a SQL database (protocol.md 6.24): each client a tenant
  of `tom_core_server`'s `TomTenancy` (its registry row: id, name, policy,
  admin list, state active, suspended, removed or purged), its realms,
  device lists and invitations tenant rows; the used nonces, a change
  counter and the secret store in the same database. `database:` names it:
  a SQLite file `store.sqlite` in the store's directory by default
  (`tom_core_datasource_sqlite`), MariaDB or PostgreSQL for several
  instances. The migrations are embedded and run at every start; an older
  server's `tenancy.json` and `secrets.json` are taken in once and kept as
  `*.migrated`.
- Several instances on one database and one bucket: each reads the
  tenancy again when another changed it; session tokens are signed with a
  key derived from the identity key and good at every instance;
  challenges and signed requests' nonces are single use across them; an
  `object` realm's uploads go into its bucket. A change that finds the
  tenancy changed meanwhile is answered `unavailable` reason `retry`.
- The annotated classes (the endpoint service interface, the
  configuration, the store's tables) are in the package
  `tom_secrets_relay_api` with its own reflection segment.
- The store's files are made owner-only with libc's `chmod`, so the image
  on `scratch` starts with the store on.
- `health` reads the counts of clients and realms from the database.

## 0.11.0

- The head log of every realm (protocol.md 6.21): every write record and
  every device-signed head the server accepts (`store.heads.put`, the
  signer listed in the vault's device list) appended once to an
  append-only Merkle tree (RFC 6962) kept in `logs/<client>/<realm>.json`;
  its tree head signed with the identity key after every append and at
  least every minute, answered with every head (`store.heads` `sth`);
  `store.log.proof` answers the consistency path between two sizes and the
  audit path of each leaf asked.

## 0.10.0

- GitHub realms, adoption and migration (protocol.md 6.20):
  `store.realm.adopt` registers an existing direct-access realm's
  repository (the token checked, the heads read and answered, the device
  lists of its vaults taken; nothing copied, its vaults kept at the
  repository's root, each written as the vault file and then its write
  records under `.tsm/store/`); `store.realm.serverOnly` ends parallel
  access (the heads written directly until then are its start; a later
  commit the server did not make is served with `alert: outside_write`
  and kept in the realm's `outsideWrites`); `store.realm.migrate` moves a
  realm between `github` and `local` (`dryRun` answers what is left behind
  as `store.migration` `loss`; writes are refused `unavailable`, reason
  `migrating`, while the newest version of each vault is copied; the old
  repository is left, an old directory set aside under `removed/`).
- Parallel access: a write through the server goes only on the file that
  is its previous blob (a direct commit before or during it is
  `stale_base`); `store.heads` names the realm's `mode` and `parallel`;
  `store.realmList` and the owner's realm list name the mode, and
  `parallel`, `adopted`, `outsideWrites`.
- `watchRealmHeads`: a watched realm's repository is asked for its head
  conditionally every 60 seconds while it has watchers.
- `store.githubApi`: the GitHub API of the `github` realms (GitHub
  Enterprise Server).

## 0.9.0

- K3, several owner keys (protocol.md 6.26): `owner.keys` and
  `owner.threshold` make the owner a set of up to 8 keys with a threshold,
  kept in `keys/owner-set.json` from the first start. A read needs one
  owner signature, a change `threshold` of different keys; with fewer it
  waits as a proposal for 7 days (`owner.proposal`), `owner.cosign` adds a
  signature and the one reaching the threshold applies it;
  `owner.proposals` lists them; `owner.keys.set` needs the old threshold
  and drops the waiting proposals. `GET /v1/identity` names the set.
- The owner command line signs with any owner key (`key=<file>`) and
  reaches any server (`server=<url>`); `owner keygen`, `owner proposals`,
  `owner sign <id> [--yes]`, `owner propose`, `owner keys set`.
- K4, keys wrapped by a cloud KMS: `keys.kms` (`aws:`, `gcp:`, `azure:`;
  `kmsRegion`, `kmsEndpoint`, `kmsAlgorithm`) keeps the identity key's,
  the owner key's and the server link key's secrets sealed under data keys
  the KMS wraps (`tom_core_secrets_providers` 1.1.0), unwrapped into memory
  with the server's cloud identity; a refusal, a file in the clear with
  `keys.kms`, or a wrapped one without it stop the start.
  `tom_secrets_relay keys wrap --kms <provider>:<key id>` converts existing
  keys.
- The executable hardens its process at start as the secrets service does
  (`tom_secrets_client` 0.2.62's `hardening.dart`).
- A configuration section whose entries are all commented out (as in
  `relay.example.yaml`) means its defaults instead of failing the start.

## 0.8.0

- The `object` storage kind (protocol.md 6.24): a tsm server's realms in
  S3-compatible object storage (Amazon S3, Google Cloud Storage with HMAC
  keys, MinIO), `storage.object: {endpoint, bucket, region, pathStyle,
  credentials}`, one bucket per server, each realm under
  `clients/<client>/realms/<realm>/` (`blobs/<sha256>`,
  `index/<vault>.json`). A vault's index is written conditionally
  (`If-Match` / `If-None-Match: *`), so of two server instances on one
  bucket only one wins a write and the other answers `stale_base`.
- The credentials: access keys sealed in the store's secret store
  (`tom_secrets_relay storage object-keys`, from the environment), or the
  AWS role the server runs under (`credentials: role`).
- At the start a missing bucket, refused credentials, no kept access keys
  and a store that ignores conditional writes stop the server with what to
  do; versioning off is a warning.
- Policies allow `object` (`storageKinds`), realms are created with it
  (also as an invitation's first realm), and a realm removed without
  `purge` moves to `removed/<client>/<realm>-<time>/` in the bucket.
- Tested against MinIO in a container (`tom_secrets_build/ci.sh :object`).

## 0.7.0

- R3, the outbound tunnel (protocol.md 6.22): as a relay, the tunnels of
  servers without inbound access (`/v1/tunnel/<server>/serve`, registered
  with an instance token and the signed `tunnel.register`;
  `/v1/tunnel/<server>`, one device stream each, bytes only; the limits
  `relay.tunnels.streamsPerServer` and `relay.tunnels.opensPerHour`). As a
  tsm server, `tunnel.relay` / `tunnel.token`: the tunnel kept open and
  reconnected with backoff, each stream end to end to the server link key
  (`keys/server-link-key.json`, `GET /v1/server-key`) and carried to the
  server's own listener. Invitations through the tunnel (`--via tunnel`).
- R5, offline admission (6.23): `owner.admission.import` and `invitations
  import <file>`, the answer file signed by the identity key and sealed to
  the device; `invitations create --file` writes the invitation file; a
  wrong proof counts as a wrong code.
- `store.challenged` names the address it signs for (the public URL, else
  the tunnel address); `owner.invitation` answers the identity key and the
  link key statement.

## 0.6.0

- Invitations (protocol.md 6.19): the owner requests
  `owner.invite.create` (`firstRealm`, `note`, `again`; one invitation per
  client's first device unless `again`), `owner.invites` (state, failures,
  who used it) and `owner.invite.revoke`; the owner's command line
  `invitations create|list|revoke`. The redemption's WebSocket
  `/v1/invite/<invitation>`: SPAKE2 over the link secret and the code with
  ML-KEM-768 inside (`tom_secrets_age` 0.3.0), the server's identity key
  proven, the device recorded as the client's admin and the first realm
  created within the policy. Five wrong codes burn an invitation; expired,
  revoked and used ones open nothing. The server keeps neither the link
  secret nor the code, only the password value, sealed under its identity
  key until the invitation ends. Invitations are audited in
  `audit.jsonl`; `store.invitationOpensPerHour` limits redemptions per
  address. An invitation needs `relay.publicUrl`.

## 0.5.0

- The tsm server's store and administration (protocol.md 6.16 to 6.18):
  the identity and owner keys made at the first start (`/v1/identity`,
  `owner show`); clients with policies (`maxRealms`, `storageKinds`,
  quotas), states and admin lists; realms in `local`, `github` (through
  `TomGitHubStorage`, the token checked by a short-lived branch and kept
  sealed in the server's secret store) or owner-mapped `path` storage;
  the signed single-use challenge (`/v1/store/challenge`, 60 s), sessions
  checked against the device lists, `store.head`, `store.write` (signed,
  newer, fast-forward, limits and quotas), `store.delete`,
  `store.history`, `store.devices(.set)`, `store.admins.set`, blobs up
  and down; client-admin requests (`store.realms`, `store.realm.create`,
  `store.realm.remove`) and owner requests signed one by one; the owner's
  command line (`clients`, `realms`, `owner show`); `health` reports the
  store's clients and realms. `relay.yaml` gains `store:`, `owner:` and
  `storage:`.

## 0.4.2

- A device's mailbox (tom_secrets_manager tsm_next0c): a read-only server's
  waiting requests and audit reach an approver device through its mailbox,
  named by its slot key as a hybrid recipient; the relay takes it as any
  recipient, nothing changed in it. Tested end to end with the real client
  (`test/server_mail_test.dart`); the user guide says it.

## 0.4.1

- On tom_core_server 1.13.0 and tom_core_kernel 1.15.1, whose shared types
  are in tom_core_kernel_base; the reflection metadata regenerated against
  them (`bin/tom_secrets_relay.reflection.dart`). No change in behaviour.

## 0.4.0

The relay hardened against strangers on the internet (tsm_vuln5):

- **Pairing:** `POST /v1/pair` answers a join ticket with the nameplate
  (`{nameplate, ticket, expires}`, four letters); a pairing connection
  names both (`/v1/pair/<number><ticket>`). A connection without the
  ticket or with another, to an unknown or expired nameplate, or to one two
  devices are on gets one and the same 404 (close code 4404), so no one
  learns which nameplates are open or takes one without the code. Each
  address may open 20 pairing connections an hour, refused or not
  (`pairing.joinsPerHour`), and 120 link connections
  (`link.opensPerHour`).
- **The proof:** a challenge's `age` file holds
  `tsm-relay-proof-v1 <relay> <recipient> <token>`, the relay named as the
  client reached it (`relay.publicUrl`, else the trusted proxy's
  `X-Forwarded-Host`, else `Host`), so a client never takes a proof to
  another relay; a token opens the mailbox for one request. Challenges are
  counted per caller address (120 an hour), so no stranger uses up a
  member's.
- **The mailbox:** one sender (an instance token; open mode: an address)
  leaves at most 50 items or 10 MB for one recipient
  (`mailbox.itemsPerSender`, `mailbox.bytesPerSender`), so it cannot fill
  a mailbox for the others.
- Clients need `tom_secrets_core` 0.2.53 (the ticketed codes, the bound
  proof); older ones are refused at pairing and at the mailbox.

## 0.3.3

- On `tom_core_server` 1.5.2 and `tom_core_kernel` 1.2.1 (resolved to the
  newest 1.x): an anonymous request no longer logs `bindParameters`
  warnings, and the configuration's `relay:` section binds as a
  `Map<String, dynamic>` field (`TomSecretsRelayServerConfiguration.relay`)
  instead of being taken out of the resources. The reflection is
  regenerated.

## 0.3.2

- A keepalive frame on every pairing channel and approval link
  (`relay.link.pingSeconds`, 30 by default, 0 switches it off): the text
  `ping`, which clients ignore, so a reverse proxy's idle timeout no
  longer closes a link that carries nothing between prompts. The
  operator's guide no longer asks for a long proxy `timeout`.

## 0.3.1

- An instance token written as a `secret:` reference in `relay.tokens` is
  refused at start: the relay resolves no reference, and the reference
  itself would have become the token. `relay.example.yaml` no longer
  suggests one.
- The operator's guide (`doc/user_guide.md`): building, configuring,
  tokens, address lists, limits and blocks, a reverse proxy (Apache),
  health checks, storage, logs, upgrading; its `curl` transcripts are
  written by `test/guide_transcripts_test.dart`.

## 0.3.0

- The per-address denial-of-service defaults are 10 requests a second, 120
  a minute and 2,000 a day (were 2, 100 and 500, which a single mailbox
  read of the client blocked for a day); `tom_secrets_core` 0.2.24's client
  paces itself at about half of them. A test runs a device's normal use
  (shares to six members, a mailbox read, a pairing, a link) against the
  default limits, paced and unpaced.

## 0.2.0

- The container image (`Dockerfile`): the AOT bundle on `scratch` with the
  Dart image's `/runtime`, uid 65532, `/config/relay.yaml`, `/data`, its
  health check the new `health` mode (`tom_secrets_relay health`, which asks
  the running relay's `/health` and exits 0 or 1;
  `tomSecretsRelayHealthCheck`, `tomSecretsRelayHealthUrl`).
- The `Authorization` header under `/v1/` is claimed as the relay's own
  credential (`TomEndpointCredentials`): an instance token or a proof is no
  longer read as a framework JWT, which logged a warning per request.

## 0.1.0

- The relay server (part-relay, phase C) on `tom_core_server`: the pairing
  rendezvous (`POST /v1/pair`, the WebSocket `/v1/pair/<nameplate>`), the
  approval link (the WebSocket `/v1/link/<link-id>`), the mailbox
  (`PUT`/`GET`/`DELETE /v1/mailbox/<recipient>/<item-id>`, the listing, the
  recipient's proof), `/health` and `/ready`; token mode by default, the
  address filters, the denial-of-service blocks kept across restarts, the
  limits, the expiry job.
