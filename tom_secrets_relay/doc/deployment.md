# Deploying the tsm server

How to run the tsm server (`tom_secrets_relay` with its store on) from the
kits in [`deploy/`](../deploy/): the container image, Docker Compose,
Kubernetes and Helm, the three large clouds, a client's premises, and the
backups that go with each. What every setting means is in the
[operator's guide](user_guide.md) and `relay.example.yaml`; which setup
fits whom is its section
[Choosing a setup](user_guide.md#choosing-a-setup).

## Contents

- [The kits](#the-kits)
- [The image](#the-image)
- [Which kit for which setup](#which-kit-for-which-setup)
- [Docker Compose](#docker-compose)
- [On the client's premises](#on-the-clients-premises)
- [Kubernetes and Helm](#kubernetes-and-helm)
- [AWS](#aws)
- [Google Cloud](#google-cloud)
- [Azure](#azure)
- [Backups](#backups)
- [Restoring](#restoring)
- [Upgrading](#upgrading)
- [The machines that use the secrets](#the-machines-that-use-the-secrets)

## The kits

| Kit | Folder | For |
| --- | --- | --- |
| Docker Compose | `deploy/compose/` | one host: S1, S4, S5; MinIO beside it (`docker-compose.minio.yml`), a relay of your own for R3 (profile `tunnel`), TLS with Caddy (`Caddyfile.example`) |
| Helm chart | `deploy/helm/tom-secrets-server/` | Kubernetes: S2, S3; one instance as a StatefulSet, several as a Deployment |
| Plain manifests | `deploy/kubernetes/tom-secrets-server.yaml` | the chart rendered with its defaults, for `kubectl apply` without Helm |
| AWS | `deploy/cloud/aws/` | EKS values, the IAM policy, an ECS Fargate task definition |
| Google Cloud | `deploy/cloud/gcp/` | GKE values, the load balancer's BackendConfig and certificate |
| Azure | `deploy/cloud/azure/` | AKS values |

`buildkit -p tom_secrets_build :pipeline ci -- :compose` starts the Compose kit with MinIO and
`:helm` installs the chart into a throwaway kind cluster; both then invite
a client, create its first realm, write and read its primary and write a
backup. The cloud examples are rendered by `:helm` and checked by hand in
the clouds.

**The versions the kits name.** The server image the chart, the plain
manifests, the Compose example and the ECS task definition name by
default is the version of `tom_secrets_relay` (the chart's `appVersion`);
the node image of the node service, the sidecar, the gateway and the sync
controller is the version of the secrets service it carries
(`tom_secrets_service`). Each release of the chart raises its `version:`
and writes both with `dart run bin/chart_versions.dart` in
`tom_secrets_build`; that package's test `chart_versions_test.dart` (in
`buildkit :pipeline ci -- :test`) fails while a default differs from its package's version.

## The image

`ghcr.io/al-the-bear/tom-secrets-server:<version>`, for `linux/amd64` and
`linux/arm64`: the server compiled ahead of time and `tom_pqc`'s native
library on `scratch`, with the C library both need, about 26 MB,
running as uid 65532 with no shell. It reads its configuration from
`/config/relay.yaml` unless the command names another (`config=<file>`),
keeps its storage in `/data` and writes backups
to `/backups`; both belong to uid 65532. Its health check is its own
`health` mode.

Pin it by digest in production and check its signature and SBOM with
cosign and the publisher's public key (`cosign.pub`, published with the
release):

```text
cosign verify --key cosign.pub ghcr.io/al-the-bear/tom-secrets-server:0.29.0
cosign verify-attestation --key cosign.pub --type spdxjson \
    ghcr.io/al-the-bear/tom-secrets-server:0.29.0
```

The SBOM lists the Dart packages the server is compiled from (its locked
closure); the image holds nothing else but the C library. To build the
image yourself from the repository's root:
`docker build -f tom_secrets_relay/Dockerfile -t tom-secrets-server .`
(`buildkit -p tom_secrets_build :pipeline ci -- :relay` does that, writes the SBOM and runs
`tsm doctor --image` on it).

**Nothing secret in an image.** The server makes its identity, owner and
link keys at its first start, in `/data`; an image never holds them, nor
a key file, an enrollment token or bundle, an `age` secret key or a
GitHub token. Check an image you build, the server's or a workload's:

```text
tsm doctor --image ghcr.io/example/web-api:1.4.0
```

It exports the image's file system (Docker), looks for them and exits 1
on a finding; `buildkit :pipeline ci -- :relay` fails on one.

## Which kit for which setup

| Setup | Kit | Reach | Storage | Backups |
| --- | --- | --- | --- | --- |
| S1 an internet-facing host you run | Compose, Caddy for TLS | R1 | `local`, `object` (MinIO) | B3 sealed to any target; B1 pulled over the VPN |
| S2 your cloud account | Helm (EKS, GKE, AKS) or ECS | R1, R4 | `object` | B2 bucket versioning and snapshots, B3 into another account |
| S3 the client's cloud account | Helm, run by the client | R1, R2 | `object` | B2, B3 sealed to the client's backup key |
| S4 the client's premises | Compose | R2, R3 (the client's relay), R5 | `path` on the NAS, `local` | B1, B3 |
| S5 your server at the client | Compose | R3 to your relay | `path`, `object` | B5 into the client's storage, a B3 copy for you |

Reach modes: R1 direct HTTPS; R2 a VPN or the LAN; R3 an outbound tunnel
to a relay; R4 a third-party tunnel (Cloudflare Tunnel, Tailscale
Funnel); R5 offline admission by files. The operator's guide describes
each ([Behind a firewall](user_guide.md#behind-a-firewall-the-tunnel-and-offline-admission)).

## Docker Compose

For one host. The kit runs the server read-only as uid 65532 without
capabilities, its storage on the volume `tsm-data` and its backups on
`tsm-backups`, and publishes plain HTTP on `127.0.0.1:47910` for the TLS
proxy in front.

1. Copy `deploy/compose/` to the host, then `cp .env.example .env` and set
   the image (pinned) in `.env`.
2. In `server.yaml` replace the instance token (`openssl rand -hex 24`;
   devices that use mailboxes and approval links need it) and set
   `relay.publicUrl` to the address devices use.
3. Start it and read the identity's words, which devices compare once:

   ```text
   docker compose up -d
   docker compose logs server | grep "store: identity"
   ```

4. TLS: Caddy on the host with `Caddyfile.example` (certificates by
   itself; WebSockets pass through), or your own proxy with WebSockets on
   every path and a read timeout of at least five minutes.
5. The owner key: the server made one in its keys folder. Export it once
   for your own vault, or better, keep it off the server from the start:
   `tom_secrets_relay owner keygen <file>` on your machine and its public
   key as `owner.publicKey` in `server.yaml` before the first start.
6. The first client: `docker compose exec server /app/bin/tom_secrets_relay
   clients create acme name="Acme" maxRealms=3 storageKinds=local
   config=/config/server.yaml`, then `invitations create --client acme`
   (the operator's guide, [The store](user_guide.md#the-store-a-tsm-server)).

**With MinIO** (`object` realms on the same host): set
`TSM_SERVER_CONFIG=server.object.yaml`, `TSM_MINIO_USER` and
`TSM_MINIO_PASSWORD` in `.env`, and start both files:

```text
docker compose -f docker-compose.yml -f docker-compose.minio.yml up -d
```

MinIO starts, the bucket is made with versioning on, the access keys are
sealed into the server's secret store (`storage object-keys`), then the
server starts. Clients get `storageKinds=object`.

**A relay of your own for R3**: `docker compose --profile tunnel up -d`
starts a store-less relay from `relay.yaml` on port 47911, to run where
devices reach it; the server names it in its `tunnel:` section with that
relay's instance token. One relay can carry tunnels of several servers.

## On the client's premises

The Compose kit, with what a closed network needs:

- **Vaults on the NAS (`path`).** Mount the share on the host and into the
  container (a `volumes:` line `/mnt/nas/tsm:/nas`, writable by uid 65532),
  then map a realm to a directory on it:
  `tom_secrets_relay realms map-path acme main /nas/acme/main`.
  A `path` realm is laid out as a `local` one; the NAS's own snapshots
  are its first backup.
- **R2.** Publish the port on the LAN or VPN address only (`TSM_BIND` in
  `.env`) and give the proxy a certificate of the client's own CA, which
  the devices trust.
- **R3 for phones.** The client runs a relay of its own where phones reach
  it (the `tunnel` profile on another host, or any relay); the server
  keeps its tunnel there. Devices reach it as
  `tsm:tunnel+https://<relay>/<server>/…`, end to end encrypted to the
  server's link key, so the relay sees no content.
- **R5, offline admission.** A device that cannot reach the server when it
  is admitted: `invitations create --client acme --file`, the user's
  `tsm invite --offline`, `invitations import` on the server, the user's
  `tsm invite --import` (the operator's guide has the steps).

## Kubernetes and Helm

```text
helm install tsm deploy/helm/tom-secrets-server -n tsm --create-namespace \
    -f my-values.yaml
```

`values.yaml` documents every value. The chart sets the port,
`relay.storage: /data`, `store.enabled`, `store.backupDirectory:
/backups/exports` and, with `keys.existingSecret`, `storage.keysDirectory`;
the rest of the configuration is `config:` (or the whole file in
`existingConfigSecret`, key `server.yaml`, which keeps the instance tokens
out of a values file). The pod runs as uid 65532 with a read-only root,
no capabilities and the RuntimeDefault seccomp profile; probes ask
`/health` (start, liveness) and `/ready` (readiness); a NetworkPolicy lets
port 47910 in and DNS and TCP 443 out (`networkPolicy.extraEgress` for a
database, MinIO or the metadata endpoint).

**The node service** (K-A): the same chart also runs the secrets service
on every node for the cluster's pods (`nodeService.enabled`; a DaemonSet,
its service account with `nodes/proxy` `get`, a NetworkPolicy), alone with
`server.enabled: false`; with `nodeService.csi.enabled` it is also the
Secrets Store CSI driver's provider `tsm` (K-B: `tokenreviews` `create`,
the driver's provider folder). For a sidecar per pod (K-C) the chart
carries named templates (`tsm.sidecar.initContainer`,
`tsm.sidecar.volumes`, `tsm.sidecar.clientEnv`, `tsm.sidecar.clientMount`)
for another chart's pod template, and `sidecar.example` renders a
Deployment built with them. With `sync.enabled` it runs the sync controller
(K-D: a Deployment writing the values entries ask for into Kubernetes
Secrets of `sync.namespaces`, a Role per namespace on Secrets alone).
**Warning:** a synced value is then protected by etcd (encrypt Secrets at
rest), etcd's backups and every account that may `get secrets` or create a
pod in the namespace; tsm's audit ends at the write. Its values, a pod's spec and its limits are the
secrets manager's Kubernetes guide
(<https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/kubernetes.md>).
With `gateway.enabled` it runs the network gateway (L-B): members of a
server group enrolled by their pods' tokens, serving serverless functions
over HTTPS on `gateway.port`, each session opened with the function's
platform identity (`gateway.trust`: the identities taken) and served as its
grants (`gateway <subject>`) allow; a Service (an internal NLB with TCP
passthrough on AWS: `deploy/cloud/aws/values-gateway-eks.yaml`), a
NetworkPolicy, and `gateway.tls.existingSecret` for more than one replica.
The serverless guide
(<https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/serverless.md>)
covers the functions' side.

**One instance** (the default): a StatefulSet with a volume for `/data`
(the keys, the SQLite database, `local` realms) and one for `/backups`.

**Several instances** behind one Service need what they share outside the
pods: `persistence.enabled: false`, the store in PostgreSQL or MariaDB
(`config.database`), realms in object storage (`config.storage.object`),
and one key set for all of them in a Secret. Make the key set before the
first start and keep a copy in your vault:

```text
mkdir tsm-keys
printf 'store: {enabled: true}\nstorage: {keysDirectory: /keys}\n' > keys.yaml
docker run --rm -u "$(id -u)" -v "$PWD/tsm-keys:/keys" -v "$PWD/keys.yaml:/k.yaml:ro" \
    ghcr.io/al-the-bear/tom-secrets-server:0.29.0 owner show config=/k.yaml
kubectl -n tsm create secret generic tsm-keys --from-file=tsm-keys/
```

`owner show` makes the identity, the owner key and the link key and prints
their words. Then `replicaCount: 3`, `keys.existingSecret: tsm-keys`. With
`keys.kms` (K4) run `owner show` where the KMS answers (the same cloud
identity), so the files are written wrapped.

## AWS

**EKS** (`deploy/cloud/aws/values-eks.yaml`):

1. An S3 bucket for the realms with versioning on, and a KMS key.
2. The IAM role `tsm-server` with `iam-policy.json` (the bucket, a
   write-only backup bucket, the key) and the trust of EKS Pod Identity;
   an association of the namespace's service account
   `tsm-tom-secrets-server` with it
   (`aws eks create-pod-identity-association`). The server reads the
   container credential endpoint; IRSA's web identity token is not read.
3. TLS at an ALB (AWS Load Balancer Controller, a certificate in ACM,
   idle timeout 300 s for the WebSockets), health check `/ready` (R1); or
   R4 with a Cloudflare tunnel in front instead of a public ALB.
4. `helm install … -f values-eks.yaml`.

**ECS Fargate** (`ecs-task-definition.json`): the task role with the same
policy (the server reads the task's credential endpoint), EFS with two
access points owned by uid 65532 for `/data` and `/backups`, the
configuration file kept on the data access point (`/data/config/server.yaml`),
behind an ALB as above. One task; several tasks need the database, the
bucket and the key set as under Kubernetes.

## Google Cloud

**GKE** (`deploy/cloud/gcp/values-gke.yaml`, `backend-config.yaml`):

1. A Cloud Storage bucket with versioning on (`gcloud storage buckets
   update gs://<bucket> --versioning`), a Cloud KMS key ring and key.
2. A Google service account `tsm-server` with
   `roles/storage.objectUser` on the bucket and
   `roles/cloudkms.cryptoKeyEncrypterDecrypter` on the key, and Workload
   Identity: `roles/iam.workloadIdentityUser` for
   `serviceAccount:<project>.svc.id.goog[tsm/tsm-tom-secrets-server]`. The
   server takes the pod's token from the metadata server
   (`credentials: gcp`), no key kept.
3. TLS at Google's load balancer with a managed certificate; the
   BackendConfig sets the health check to `/ready` and a one-hour timeout
   for the WebSockets (R1), or R4.
4. `kubectl -n tsm apply -f backend-config.yaml`, then
   `helm install … -f values-gke.yaml`.

## Azure

**AKS** (`deploy/cloud/azure/values-aks.yaml`): Azure Blob Storage speaks
no S3, so realms go to MinIO in the cluster (or an S3 gateway in front of
Blob Storage) with its keys in the Secret `objectKeys.existingSecret`; the
key files are wrapped by Key Vault (K4).

1. A Key Vault key, and the server's own identity through AKS workload
   identity (the cluster with `--enable-oidc-issuer
   --enable-workload-identity`):
   - a user-assigned identity, `az identity create -g <group> -n
     tsm-server`, given "Key Vault Crypto User" on the key (no node pool's
     identity holds it);
   - a federated credential on it for the server's service account,
     `az identity federated-credential create -g <group> --identity-name
     tsm-server -n tsm-server --issuer <the cluster's OIDC issuer>
     --subject system:serviceaccount:tsm:tsm-server --audiences
     api://AzureADTokenExchange`;
   - its client id in `serviceAccount.annotations`
     (`azure.workload.identity/client-id`), with the pod label
     `azure.workload.identity/use: "true"` (both in `values-aks.yaml`).

   The webhook gives the pod `AZURE_CLIENT_ID`, `AZURE_TENANT_ID` and
   `AZURE_FEDERATED_TOKEN_FILE`; the server exchanges the projected token
   at Entra ID for a token of that identity (read again at each exchange,
   since the kubelet rotates it), so no other pod on the same nodes can
   use the key. Without those variables it takes the managed identity of
   the instance metadata endpoint (the user-assigned one `AZURE_CLIENT_ID`
   names, else the node pool's). A node pool of its own for the server
   (taint `dedicated=tsm`, as the example selects) keeps other workloads
   off its nodes.
2. MinIO in the namespace `minio` with a versioned bucket `tsm-server`,
   `kubectl -n tsm create secret generic tsm-object-keys
   --from-literal=accessKeyId=… --from-literal=secretAccessKey=…`.
3. TLS at ingress-nginx with cert-manager, read and send timeouts of an
   hour (R1), or R4.
4. `helm install … -f values-aks.yaml`.

## Backups

`tom_secrets_relay backup` writes an export of the store (protocol.md
6.25) into the backup folder and sends it to every target named:

```text
tom_secrets_relay backup [--to <target>]... [--sealed | --seal-to <recipients file>]
```

| Target | Writes |
| --- | --- |
| `path:<folder>` | the export into a folder (a NAS share, a second disk), written as `.part` and renamed |
| `object:<bucket>/<prefix>` | `<prefix>/<export>` and `<prefix>/last-backup.json` into a bucket of `store.backupObject` (its endpoint and credentials; keys sealed with `tom_secrets_relay storage backup-keys`, or `credentials: role` / `gcp`) |
| `git:<repository>` | a commit on `main` replacing `current/` (plain) or `current.tsm-backup` (sealed) and `last-backup.json`: a bare repository on disk (made when missing) or `https://…` with the token sealed by `storage backup-git-token` |

Every export is also kept in the backup folder (the newest
`store.backupKeep`), and `/ready`, `tom_secrets_relay backups`, the
`health` command and the manager app's Servers screen name the last one;
each target holds `last-backup.json`. A target that fails makes the
command fail after the export is kept.

**Sealed backups (B3).** An export sealed to the owner's backup keys tells
whoever holds the file nothing, not even the clients' names: a header
line, then an `age` file to hybrid (X25519 + ML-KEM-768) recipients.

```text
tom_secrets_relay backup keygen ~/tsm-backup-identity.txt   # prints the recipient age1pq1…
```

Keep the identity file in your vault and on your emergency sheet; put the
recipient (one per line, `#` comments) into `store.backupRecipients`
(then `backup --sealed`) or a file named by `--seal-to`.

**Snapshots and bucket versioning (B2).** In a cloud the volumes and
buckets are the first recovery: snapshot the data volume daily (EBS
snapshots with Data Lifecycle Manager, GCE snapshot schedules, Azure disk
backups), keep the realms' bucket versioned with a lifecycle rule for old
versions, and replicate it to another account or region. A sealed export
(B3) into that other account survives losing the first.

**At the client (S5, B5).** The exports go into the client's own storage
only (`--to path:` its NAS, or `--to object:` its bucket), and a sealed
copy for you (`--seal-to` your recipients, `--to` your target) shows you
nothing.

**When.** The server writes a backup only when asked. Run the command from
the scheduler of the host you choose (a systemd timer, a Kubernetes
CronJob with the image and the owner key, legiondary01's task scheduler
for bigbeast's server): the kits install none.

## Restoring

Onto a new host or an emptied store, with the old key set in its keys
folder and the server stopped:

```text
tom_secrets_relay restore <source> [--identity <backup identity file>] \
    [--token <client>/<realm>=<VAR>]... config=<file>
```

`<source>` is an export file, a folder it was unpacked into,
`object:<bucket>/<prefix>` (its `last-backup.json`, or a file name after
the prefix) or `git:<repository>`; the keys of the backup bucket or the
git token come from `TSM_BACKUP_ACCESS_KEY_ID` /
`TSM_BACKUP_SECRET_ACCESS_KEY` and `TSM_BACKUP_GIT_TOKEN`. A sealed export
needs `--identity`; without it, or with another identity, it is refused.
Every file is checked against the manifest (and a sealed export's manifest
against its header) before anything is written.

## Upgrading

Pull the new image (pinned by digest), check its signature, and replace
the container (`docker compose up -d`, `helm upgrade`). The store migrates
its database at the start; several instances on one database upgrade one
after the other (a rolling update). Write a backup first.

## The machines that use the secrets

The application servers that read secrets run the secrets service in
server mode, usually as a **server group** (one group per service, every
instance a member; protocol.md 6.28): one group key file in the group's
control location, the vaults and grants for all members, each member
added, removed or declared compromised on its own. A machine joins by
**enrollment** and always makes its own keys; nothing of it is in the
image.

**A machine you reach over SSH** (E1): pair it from the approver's
Pairing screen with the group chosen, the machine running
`tsm pair --server --group web-api <host:port> <code>`.

**An isolated machine** (E2: reached only by SSH, no route to the
repositories), step by step:

1. On an approver (a desktop with command-line approvals on), once per
   group: `tsm groups create web-api --vault api --control
   github:example-org/tsm-web-api --layout per_type` and `tsm groups
   bundle web-api --out web-api.tsm-bundle`.
2. Copy the bundle to the machine (`scp`); on Linux run `sudo tsm install
   --system` there.
3. On the machine: `tsm enroll --request --group web-api --bundle
   web-api.tsm-bundle > node7.tsm-enroll`. Note the words it prints.
4. Copy the request back; on the approver: `tsm groups admit
   node7.tsm-enroll` and compare the words.
5. On the machine: `tsm enroll --import web-api.tsmx` with the group key
   file copied from the control location (`hosts/groups/web-api.tsmx`),
   then `tsm start --unlock`. Carry the file again whenever the group
   changes (a member, a vault, a grant).

**A machine that reaches this server** (E3): create the group with this
server as its store (`tsm groups create web-api --vault api
--store-server https://tsm.example.org --store-client acme --store-realm
main`, on a device that is an admin of the client; or `--relay` naming
this server for its mailboxes), make a token for each new machine (`tsm
groups token web-api --ttl 1h`) and give it with the bundle to the
deployment as secrets (`TSM_ENROLL_TOKEN` or `TSM_ENROLL_TOKEN_FILE`,
`TSM_ENROLL_BUNDLE_FILE`), never in the image. At its first `tsm start`
the machine posts its request here (`POST /v1/enroll`); an approver
approves it (`tsm groups requests`, `tsm groups answer`, or the app's
Pairing screen), the server tells the machine where its key file is, and
it serves from its next fetch. A
token enrolls one machine once and lives at most a day: use it for
machines with persistent state, not for images started again and again.

**Machines that come and go** (E4, autoscaling groups, pods): no token
or key in the deployment at all. The machine proves its platform
identity, and the group's **enrollment policy**, signed by an approver,
says who joins. On an approver that is always on (it is the policy's
enrollment agent and admits without a person; the app's Pairing screen ›
a group's "Enrollment policy…", or `tsm groups policy`):

```text
tsm groups policy web-api --max 20 \
  --rule kubernetes:issuer=https://oidc.eks.eu-central-1.amazonaws.com/id/EXAMPLE,namespace=web,serviceAccount=web-api
```

The machine gets the bundle (`TSM_ENROLL_BUNDLE_FILE`) and
`TSM_ENROLL_PROOF=<kind>`; its first `tsm start` asks to join with a
proof made from its platform, and the service makes a fresh one each time
it sends the request again. Members the policy admitted that stop sending
their audit are removed after `--stale-after` (default 24h). What each
platform needs:

| Platform | Rule | `TSM_ENROLL_PROOF` | What the machine needs | What the approver reaches |
| --- | --- | --- | --- | --- |
| AWS, a role | `aws:account=<id>,role=arn:aws:iam::<id>:role/<role>,proof=aws-sts` | `aws-sts` | the role's credentials (instance profile, ECS task role, EKS Pod Identity or IRSA); no permission is needed for `sts:GetCallerIdentity` | `sts.amazonaws.com` (or the rule's `stsRegion`'s endpoint) |
| AWS, an instance | `aws:account=<id>,region=<region>,proof=aws-iid` with `--aws-certificate <AWS's PEM for the region>` | `aws-iid` | IMDSv2 reachable; it enrolls within 10 minutes of its launch | nothing |
| Google Cloud | `gcp:project=<project>,serviceAccount=<name>@<project>.iam.gserviceaccount.com` | `gcp` | the metadata server (a Compute Engine instance, or GKE Workload Identity binding the pod's service account) | `www.googleapis.com` (Google's keys) |
| Azure | `azure:tenant=<tenant id>,principal=<object id>` (or `subscription=`, `resourceGroup=`) | `azure` | a system- or user-assigned managed identity (`AZURE_CLIENT_ID` for a user-assigned one) | `login.microsoftonline.com` (Entra ID's keys) |
| Kubernetes | `kubernetes:issuer=<the cluster's OIDC issuer>,namespace=<ns>,serviceAccount=<sa>` | `kubernetes` | a projected service-account token with audience `tsm`, at most 10 minutes, at `/var/run/secrets/tokens/tsm` (or `TSM_ENROLL_TOKEN_PATH`) | the issuer's discovery and keys, or `--jwks <file>` for an issuer that is not public |

The Kubernetes pod spec's projected token:

```yaml
volumes:
  - name: tsm-token
    projected:
      sources:
        - serviceAccountToken:
            path: tsm
            audience: tsm
            expirationSeconds: 600
containers:
  - name: web-api
    env:
      - name: TSM_ENROLL_PROOF
        value: kubernetes
    volumeMounts:
      - name: tsm-token
        mountPath: /var/run/secrets/tokens
        readOnly: true
```

No RBAC is needed for the pod (it reads its own token); no TokenReview
permission is needed either, since the approver checks the token against
the issuer's keys. The issuer is the cluster's OIDC provider URL on EKS,
`https://container.googleapis.com/v1/projects/<p>/locations/<l>/clusters/<c>`
on GKE, and the cluster's OIDC issuer on AKS (enable it with
`--enable-oidc-issuer`).
A policy trusts whoever controls what its rule names (security.md, *Server
groups and enrolling isolated machines*): name the narrowest role, service
account or namespace, and keep `--max` near the group's size.

**The group's security profile** applies to every member (a member's own
profile first): `tsm groups profile web-api production` (or
`dev-server`, `dev-workstation`; the app's Server groups › "Security
profile…"); vaults the profile may not serve leave the group. A member
may read the repositories with a fine-grained token
of its own (`tsm groups member-token`), and the group's key file moves
with `tsm groups move` without the members enrolling again.

The step-by-step guides are the `tsm` guide's *Server groups and
enrollment* and the service guide's *Server mode*; security.md compares
the enrollment modes.
