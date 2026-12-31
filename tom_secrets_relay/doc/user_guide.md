# The relay server: operator's guide

This guide is for the person who hosts a Tom Secrets Manager relay server
(`tom_secrets_relay`) for a team or for themselves: what it does, how to
build, configure and deploy it behind a reverse proxy, how it protects
itself, and how to keep it running. The package's [README](../README.md)
is the reference for its endpoints; every setting is in the
[configuration reference](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/configuration.md#the-relay-servers-relayyaml).
The kits for Docker Compose, Kubernetes (a Helm chart) and the three large
clouds, and the backups to every target, are in
[Deploying the tsm server](deployment.md).

The blocks starting with `$` are real exchanges with a relay started by the
package's tests, shown as `curl -i` against `https://relay.example.org`.

## Contents

- [What a relay does and does not see](#what-a-relay-does-and-does-not-see)
- [Building it](#building-it)
- [Configuring it](#configuring-it)
- [Token mode and open mode](#token-mode-and-open-mode)
- [Address lists](#address-lists)
- [Limits and blocks](#limits-and-blocks)
- [Behind a reverse proxy](#behind-a-reverse-proxy)
- [Health checks](#health-checks)
- [Storage and expiry](#storage-and-expiry)
- [Logs](#logs)
- [Upgrading](#upgrading)
- [The store: a tsm server](#the-store-a-tsm-server)
- [The tenant key service](#the-tenant-key-service)
- [Releasing a confidential VM's slot key](#releasing-a-confidential-vms-slot-key)
- [GitHub realms, adoption and migration](#github-realms-adoption-and-migration)
- [Behind a firewall: the tunnel and offline admission](#behind-a-firewall-the-tunnel-and-offline-admission)
- [The head log](#the-head-log)
- [Vaults in object storage](#vaults-in-object-storage)
- [Who holds the owner key](#who-holds-the-owner-key)
- [Choosing a setup](#choosing-a-setup)
- [The alternative: a magic-wormhole server](#the-alternative-a-magic-wormhole-server)

## What a relay does and does not see

Two of the user's devices normally reach each other directly: on the same
network or over a VPN. A relay carries their traffic when they cannot. It
serves three things:

- **Pairing:** a new device and the giving app meet on a numbered
  nameplate for 10 minutes; the relay joins the two WebSockets. A device
  names the nameplate with its join ticket, four letters the relay made
  with it and the giving app shows in the pairing code
  (`7kqfm-guitar-orbit-maple`): without the code, a connection gets the
  answer an unknown nameplate gets, so no stranger finds an open pairing
  or takes it.
- **The approval link:** a server and the desktop that approves its
  prompts meet on a random link id and stay joined.
- **The mailbox:** a member puts an entry shared with another member into
  that member's mailbox, where it waits up to 30 days.

This diagram shows where the relay sits between two devices, and what
passes through it.

![The relay between two devices](images/diagrams/user_guide/1-relay-between-devices.svg)

<!-- diagram 1-relay-between-devices
```mermaid
flowchart LR
  subgraph a["Device A"]
    appa("App, service"):::program
  end
  subgraph remote["The internet"]
    relay["Relay server"]:::external
    box["Mailbox items<br/&gt;age packages"]:::file
  end
  subgraph b["Device B"]
    appb("App, service"):::program
  end
  appa -- pairing, link: encrypted frames --&gt; relay
  relay -- pairing, link: encrypted frames --&gt; appb
  appa -- put --&gt; box
  box -- list, fetch with the proof --&gt; appb
  relay --- box
  class a zoneDevice
  class b zoneDevice
  class remote zoneRemote
```
-->

**The relay sees only ciphertext.** The pairing (SPAKE2 with ML-KEM-768)
and the link (Noise KK with ML-KEM-768) run their handshakes end to end
inside the relay's channels; a mailbox item is an `age` package encrypted
to the recipient's member key. The relay never learns the pairing code's
words, a secret, a vault or a key (it makes the join ticket, the code's
first part, itself). It does see the addresses that connect, when,
how much they send, and which mailbox (a fingerprint) an item is for. It
imports no vault format.

## Building it

**The published image** is `ghcr.io/al-the-bear/tom-secrets-server:<version>`
(amd64 and arm64, signed, with an SBOM; [The image](deployment.md#the-image)).

**To build the container image:** from the `tom_app_secrets_manager`
repository's `tom_secrets_build`, run `buildkit :pipeline ci -- :relay` (needs a
running Docker). It builds the package's `Dockerfile`, tags the image
`tom_secrets_relay:<version>` and
`ghcr.io/al-the-bear/tom-secrets-server:<version>` and writes its SBOM. Or, from
the repository's root (the image needs the package and its path dependency
`tom_secrets_relay_api`; `Dockerfile.dockerignore` keeps the rest out of the
context):

```sh
docker build -f tom_secrets_relay/Dockerfile -t tom_secrets_relay .
```

The image is the AOT-compiled relay and `tom_pqc`'s native library on
`scratch`, with the Dart image's runtime libraries; it runs as uid 65532,
keeps its storage in `/data` and backups in `/backups` (both its own), and
checks its own health.

**To run the AOT bundle without a container:**

```sh
dart build cli -t bin/tom_secrets_relay.dart -o build/relay
build/relay/bundle/bin/tom_secrets_relay config=relay.yaml
```

Keep `bundle/bin` and `bundle/lib` together: the executable loads
`tom_pqc`'s library from `lib/`. `dart compile exe` does not build that
library.

## Configuring it

The relay reads `relay.yaml`: named by `config=<file>`, else by
`TSM_RELAY_CONFIG`, else `./relay.yaml`. The package's `relay.example.yaml`
lists every setting with its default. The top level holds the server's own
keys; the relay's are under `relay:`.

```yaml
port: 47910
host: 127.0.0.1           # behind the reverse proxy, on the loopback
logLevel: production      # info, warnings, errors

relay:
  mode: token
  tokens:
    team-a: <a long random token>
  deny: []
  allow: []
  trustedProxies: [127.0.0.1, '::1']
  storage: /data
```

The environment and `key=value` arguments override the file. The full
table, every key with its type and default, is the configuration
reference's
[relay section](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/configuration.md#the-relay-servers-relayyaml).

## Token mode and open mode

| Mode | Mailbox puts and approval links | Pairing | Reading a mailbox |
| --- | --- | --- | --- |
| `token` (the default) | only with an instance token | open to anyone | the recipient's proof |
| `open` | open to anyone, limited per address | open to anyone | the recipient's proof |

Use token mode unless the relay is only reachable by your own devices. A
relay in token mode without tokens starts, warns, and refuses every put
and link:

<!-- transcript put-without-token -->

```text
$ curl -i -X PUT -H 'Tsm-Expires: 2026-12-01T00:00:00Z' --data 'age-encryption.org/v1' https://relay.example.org/v1/mailbox/abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrst/item-1
HTTP/1.1 401
content-type: application/json

{"error":"this relay accepts mailbox items only from holders of an instance token: add the token to the relay in the app's relay settings (the operator sets the tokens under relay.tokens, or relay.mode: open)"}
```

Reading a mailbox needs the recipient's proof in either mode: the relay
answers a challenge with a token encrypted to the recipient's member key,
which only the member can decrypt.

A device has a mailbox too: a read-only server (Tom Secrets Manager's
protocol.md 6.14) puts its waiting requests and audit into the mailbox of
each of its approver devices, named by the device's slot key, which is the
same hybrid type as a member key. The relay treats it as any recipient:
the server puts with the instance token its key file carries, the device
proves its slot key, then lists, fetches and deletes. A server sends at
most one package per waiting request and one audit batch per five
minutes, well within its limits.

This diagram shows the mailbox's exchange: the sender's service puts the
package with its instance token; the recipient proves its member key, then
lists, fetches and deletes.

![A share through a relay mailbox](images/diagrams/user_guide/2-mailbox.svg)

<!-- diagram 2-mailbox
```mermaid
sequenceDiagram
  participant A as Alice's app
  participant S as Alice's service
  participant R as Relay server
  participant B as Bob's app
  A-&gt;&gt;S: relay.put (relay, members, package)
  S-&gt;&gt;R: PUT into Bob's mailbox (instance token)
  B-&gt;&gt;R: challenge, answered with his member key
  B-&gt;&gt;R: list, fetch
  Note over B: import
  B-&gt;&gt;R: delete
```
-->

<!-- transcript list-without-proof -->

```text
$ curl -i https://relay.example.org/v1/mailbox/abcdefghijklmnopqrstuvwxyz234567abcdefghijklmnopqrst
HTTP/1.1 401
content-type: application/json

{"error":"the mailbox needs the recipient's proof: POST /v1/mailbox/<recipient>/challenge, then the decrypted token as Authorization: Bearer (a token is good for one request)"}
```

**To make an instance token:** give each team or user their own, at least
16 characters, for example from `openssl rand -base64 32`, and name it in
`relay.tokens`:

```yaml
relay:
  tokens:
    team-a: <the token>
    alice: <another token>
```

The name appears in the logs and the per-token limits. Write the token
itself: the relay resolves no `secret:` reference and refuses one at start.
So `relay.yaml` holds secrets; make it readable only by the relay (mode
0600, mounted read-only into the container).

**To hand a token out:** send it to the team over a channel you trust. Each
member enters it once: in the desktop app's Sharing › Relays (the key
button beside the relay), or on a server with
`tsm pair --relay tsm:https://relay.example.org --token-env VAR`. The
service keeps it in the device's keychain. To withdraw a token, remove it
from `relay.tokens` and restart the relay.

## Address lists

`relay.deny` and `relay.allow` are lists of CIDR ranges (IPv4 and IPv6),
checked before anything else. A denied address gets 403; with `allow` set,
only the addresses in it are admitted.

```yaml
relay:
  deny: [203.0.113.0/24]
  allow: [198.51.100.0/24, '2001:db8::/32']
```

The address is the client's: behind a proxy, the one in `X-Forwarded-For`,
believed only from the addresses in `relay.trustedProxies`.

## Limits and blocks

**Limits** answer 429 with `Retry-After` (seconds) and a message saying
which limit; the apps and `tsm` wait that long and try once more. They are
`tom_core_server` rate-limit rules that refuse and never block: the
server's rate-limit middleware counts a request once its credential is
known (puts per instance token, the store's requests per device key), the
relay's guard counts each pairing, link, tunnel and invitation connection
before it answers a refusal of its own, and the refusal reads as below:

| What | Limit | Key |
| --- | --- | --- |
| nameplates | 10 per address per hour, 10 minutes each | `pairing.*` |
| pairing connections | 20 per address per hour, refused or not | `pairing.joinsPerHour` |
| a pairing channel | 64 KB per frame, 1 MB in all | `pairing.*` |
| approval links | 10 open per token, 64 KB per frame, 24 hours alone | `link.*` |
| link connections | 120 per address per hour, refused or not | `link.opensPerHour` |
| mailbox puts | 30 per token per hour (open mode: per address) | `mailbox.putsPerHour` |
| a mailbox item | 1 MB, at most 30 days | `mailbox.*` |
| a recipient | 200 items or 50 MB | `mailbox.*` |
| one sender's items for a recipient | 50 items or 10 MB | `mailbox.*PerSender` |
| proof challenges | 120 per caller address per hour; a proof is good for one request within 5 minutes | `proof.*` |

**A nameplate is not told to anyone who asks:** a pairing connection to a
nameplate never allocated, expired, already taken by two devices, or named
without its join ticket gets the same 404, and every pairing connection
counts against its address's 20 an hour.

**The mailbox is the recipient's alone:** a proof challenge is counted
against the address that asks for it, so no stranger who knows a member's
key uses up that member's challenges; each proof opens the mailbox for one
request and names the relay as the device reached it (below), so it is
useless on any other relay. A sender (an instance token, in open mode an
address) leaves at most 50 items or 10 MB in one mailbox, so it cannot
fill it for the others.

<!-- transcript rate-limited -->

```text
$ curl -i -X POST https://relay.example.org/v1/pair
HTTP/1.1 429
content-type: application/json
retry-after: 3600

{"error":"at most 10 nameplates per address per hour"}
```

**Denial-of-service blocks** stop an address that floods the relay: more
than 10 requests to `/v1` in a second, 120 in a minute or 2,000 in a day
(the `dos.*` keys) blocks it. A blocked address's connections are closed
without an answer, the request that crossed the limit's included: 24
hours the first time, 48 the second, a week the third, each further block
twice the one before, at most a year (`dos.blockHours`); a past block
counts for 90 days (`dos.rememberDays`). `/health` and `/ready` are not
counted. The relay sets these up on `tom_core_server`'s rate limiting:
three `address` rules, the deny and allow ranges as its address filters,
and its escalating blocks, applied by the server's outermost middleware
before a request is read. The block list is kept in the relay's
datasource (`tom_rate_limit_block`: the store's database, or
`relay.sqlite` in the storage directory without the store), so a restart
lifts no block and instances sharing the store's database share it; a
`blocks.json` of an older relay is taken in at the first start
(`blocks.json.migrated`).

The apps pace themselves at about half of these limits (5 requests a
second, 60 a minute, 1,000 a day per relay), so a device's normal use
never comes near a block. A WebSocket the relay ends gets a close code from
4000 (the README lists them), for example 4429 for too many links.

**To list and lift blocks**, on the relay's host (the running relay takes
a lift within seconds, no restart):

```text
tom_secrets_relay blocks list [config=<file>]
tom_secrets_relay blocks lift 198.51.100.41 [config=<file>]
```

## Behind a reverse proxy

The relay speaks plain HTTP. Put it behind a reverse proxy that terminates
TLS, forwards the WebSockets and adds `X-Forwarded-For`.

This diagram shows the deployment: the proxy in front, the relay on the
loopback, its configuration and storage on the host.

![The relay behind a reverse proxy](images/diagrams/user_guide/3-reverse-proxy.svg)

<!-- diagram 3-reverse-proxy
```mermaid
flowchart LR
  devices["Devices<br/&gt;apps, services, tsm"]:::client
  subgraph host["The relay's host"]
    proxy["Apache<br/&gt;TLS, port 443"]:::external
    relay("tom_secrets_relay<br/&gt;127.0.0.1:47910"):::program
    conf["relay.yaml"]:::file
    data["Storage<br/&gt;mailbox, block list"]:::file
  end
  devices -- HTTPS, WebSockets --&gt; proxy
  proxy -- HTTP, X-Forwarded-For --&gt; relay
  conf --&gt; relay
  relay --&gt; data
  class host zoneDevice
```
-->

**An Apache example** (2.4.47 or later, with `mod_proxy`, `mod_proxy_http`
and `mod_ssl`), for the relay on the loopback port 47910:

```apache
<VirtualHost *:443>
  ServerName relay.example.org
  SSLEngine on
  SSLCertificateFile    /etc/ssl/relay.example.org/fullchain.pem
  SSLCertificateKeyFile /etc/ssl/relay.example.org/privkey.pem

  ProxyRequests Off
  ProxyPreserveHost On
  # The WebSockets: pairing channels and approval links, and with the
  # store its devices' subscriptions, invitations and tunnels. The relay
  # sends a keepalive frame on each every 30 s (link.pingSeconds).
  ProxyPass /v1/pair/ http://127.0.0.1:47910/v1/pair/ upgrade=websocket
  ProxyPass /v1/link/ http://127.0.0.1:47910/v1/link/ upgrade=websocket
  ProxyPass /v1/store/subscribe http://127.0.0.1:47910/v1/store/subscribe upgrade=websocket
  ProxyPass /v1/invite/ http://127.0.0.1:47910/v1/invite/ upgrade=websocket
  ProxyPass /v1/tunnel/ http://127.0.0.1:47910/v1/tunnel/ upgrade=websocket
  ProxyPass /v1/e2e http://127.0.0.1:47910/v1/e2e upgrade=websocket
  # Everything else: nameplates, the mailbox, the store, the probes. A
  # vault blob may take 64 MiB (store.maxBlobBytes): long enough to move.
  ProxyTimeout 300
  LimitRequestBody 104857600
  ProxyPass        / http://127.0.0.1:47910/
  ProxyPassReverse / http://127.0.0.1:47910/
</VirtualHost>
```

- **The relay's own name:** a proof challenge names the relay as the
  device reached it, and the device sends the proof back only to that
  relay. The relay takes the name from `relay.publicUrl` when it is set,
  else from the trusted proxy's `X-Forwarded-Host` (`mod_proxy_http` adds
  it), else from `Host` (`ProxyPreserveHost On`). Set `relay.publicUrl`
  (`https://relay.example.org`) when the proxy sends neither.
- **`X-Forwarded-For`:** `mod_proxy_http` adds it. The relay believes it
  only from `relay.trustedProxies` (the loopback by default), so with the
  relay on the loopback the default is right. In a container with a
  published port, trust the address the proxy's requests arrive from
  inside the container instead.
- **The idle time:** an approval link carries nothing between prompts,
  so the relay sends a keepalive frame on every pairing channel and link
  every `relay.link.pingSeconds` (30 by default; 0 switches it off).
  Behind a proxy whose idle timeout is shorter than that (Apache's is 60 s,
  nginx's `proxy_read_timeout` 60 s), lower the interval instead of
  raising the proxy's timeout. A link the proxy closes all the same is
  opened again by the approving device.
- **The container** behind such a proxy, with host networking and bound to
  the loopback:

  ```sh
  docker run -d --name relay --network host --read-only --cap-drop ALL \
    -v /srv/relay/relay.yaml:/config/relay.yaml:ro \
    -v /srv/relay/data:/data \
    tom_secrets_relay
  ```

  with `host: 127.0.0.1` and `relay.storage: /data` in `relay.yaml`, the
  data folder owned by uid 65532.

Devices then use the relay as `tsm:https://relay.example.org`.

## Health checks

`GET /health` (and `GET /ready`) answer 200 while the relay runs:

<!-- transcript health -->

```text
$ curl -i https://relay.example.org/health
HTTP/1.1 200
content-type: text/plain; charset=utf-8

OK
```

`GET /ready` is the readiness a load balancer asks: 200 with `ready` and
one line per check, 503 with `not ready` when one fails. It runs
`tom_core_server`'s checks (every datasource answering `SELECT 1`, the
migrations of this process) and the relay's own: the storage directory
takes a file, the store's object bucket answers (`storage.object`), and
the store's last backup (`backup: last <time>`, or `none yet` before the
first):

```text
ready
datasource tsm_store: ok
migrations system/tsm_store/tsm: ok
storage /data: ok
backup: none yet (tom_secrets_relay backup)
```

`GET /health` answers 200 while the process runs, whatever `/ready` says:
a datasource that is down takes the relay out of the load balancer, not
restarted.

`tom_secrets_relay health [config=<file>]` asks the running relay's
`/health` on the configured port (on the loopback when it listens on every
address) and exits 0 on 200, else 1; the image uses it as its
`HEALTHCHECK`, since `scratch` has no `curl`. `docker ps` shows the
result.

**Metrics** are `tom_core_server`'s, off by default:
`metricsEndpoint: true` (with `metricsToken`, sent as `Authorization:
Bearer <token>`) serves them at `metricsPath` (`/metrics`) in the
Prometheus text format: the requests by route and status, their duration,
the rate-limit refusals and blocks, the datasource pools. `otlpEndpoint`
(with `otlpHeaders` and `otlpMetricsIntervalSeconds`, 60) pushes them to an
OpenTelemetry collector instead or as well.

Every path the relay does not serve answers 404, the framework's own
services among them:

<!-- transcript unknown-path -->

```text
$ curl -i https://relay.example.org/admin
HTTP/1.1 404
content-type: application/json

{"error":"not found"}
```

## Storage and expiry

`relay.storage` (default `relay-data`, relative to the working directory;
`/data` in the container) holds:

- `mailbox/`: one file per item, with a JSON index per recipient;
- without the store, `relay.sqlite`: the block list (with the store it is
  in the store's database).

Nameplates, pairing channels and links live in memory only.

<!-- transcript pair -->

```text
$ curl -i -X POST https://relay.example.org/v1/pair
HTTP/1.1 200
content-type: application/json

{"nameplate":"42","ticket":"kqfm","expires":"2026-11-24T09:10:00.000Z"}
```

**The expiry job** runs every `expiryMinutes` (10): it deletes the items
past their `Tsm-Expires` (at most `mailbox.maxExpiryDays`, 30 days, after
the put) and closes the nameplates past their 10 minutes. Members delete an
item themselves once they imported or declined it. Back up the storage
folder if you want the waiting items to survive the loss of the host; the
mailbox is a convenience, and a share can always be sent again.

## Logs

The relay logs to standard output (`docker logs relay` in a container),
at the level `logLevel` sets (`production`: info, warnings and errors).

- **Every request:** its method, route, status, size and duration; never a
  body.
- **The relay's own lines**, starting with `relay:`:
  - `relay: listening on port 47910 (token mode, 2 instance tokens)` at
    start;
  - `relay: token mode without instance tokens: every mailbox put and
    approval link is refused…` (a warning) when it has none;
  - `relay: put 1532 bytes for abcdefgh (token team-a)` for a mailbox put,
    a recipient shown only by its first 8 characters;
  - `relay: abcdefgh deleted an item`;
  - `relay: expired 3 mailbox items and 1 nameplates` from the expiry job;
  - `Blocked an address (block 1, until …) for exceeding the rate limit
    'second'.` (a warning, `tom_core_server`'s), and `Lifted the block of
    an address` after `blocks lift`;
  - `relay: blocks.json taken into the datasource …` once, after an
    upgrade from a relay that kept the block list in a file.

## Upgrading

**To upgrade:**

1. Build the new image (`buildkit :pipeline ci -- :relay`, or `docker build`).
2. Replace the container: stop and remove the old one, start the new one
   with the same `relay.yaml` and storage volume.
3. Check `/health` and the start line in the log.

The mailbox and the block list survive in the storage folder (the block
list in the store's database when it is not there). A restart
ends the pairings in progress (their WebSockets close with 4503, the relay
stops) and the open links, which the approving devices open again. Upgrade
when no one is pairing.

## The store: a tsm server

The relay also keeps vaults for **clients** (a person, a family, a team,
a company): the **tsm server** of protocol.md 6.16 to 6.18. It keeps
ciphertext only: the vault files the clients' devices encrypt, and the
records that say which device wrote what. It is **off by default**: turn
it on with `store.enabled: true`. Without it the server is the relay
alone (pairing, approval links, mailboxes, tunnels), answers every store
path with 404 `unsupported`, and makes no key, database or store folder.

**The two keys.** At its first start the server makes, in the store's
`keys/` folder (readable by the server's account only):

- the **identity key** (`server-identity.json`), which devices pin, as
  they pin a service's (it signs every store challenge);
- the **owner key** (`owner-key.json`), which alone administers clients,
  policies and realms.

Both are composite ML-DSA-65 + Ed25519 keys. The server logs both
fingerprints and their eight words at every start;
`tom_secrets_relay owner show` prints them, and the owner key's public
half. `tom_secrets_relay owner export <file>` writes the owner key the
server holds into a file once, readable by you only, for your own vault
(the manager app's Servers screen imports it); keep it there and delete
the file. To keep the owner key off the server, make it on your own machine
(`tom_secrets_relay owner keygen <file>`) and set `owner.publicKey` to its
public half: the server then holds only that, and owner requests are
signed where the key is (`key=<file>`). Several owner keys with a
threshold, and keys wrapped by a cloud KMS, are in
[Who holds the owner key](#who-holds-the-owner-key).

**Who is who.** Each credential is a `tom_core_server` request
authenticator that resolves the caller before the endpoint runs: a device
session (`Authorization: Tsm <token>`) the device, its key and its client
(the tenant); a signed client-admin request the admin device; the owner's
signatures the owner; an instance token or a recipient's proof (both
`Authorization: Bearer`) the sender or the mailbox's recipient. The
endpoints name the role they need; a credential that does not hold is
refused with the protocol's error before anything else runs. The pairing,
link and tunnel WebSockets, a nameplate, a proof's challenge, the identity
and server keys and the store's challenge and sign-in are public by design.
A host the client's admins list with its slot key only (a server-mode
host's reading access) opens a read-only session by that key: the server
answers its session token sealed to the slot key, and refuses every write
of that session.

**Clients and policies.** Owner requests are signed with the owner key on
the server's host and sent to the running server (or, with `key=<file>`
and `server=<url>`, from wherever the key is; `owner.loopbackOnly: true`
takes them only from the server's loopback address):

```text
tom_secrets_relay clients create acme name="Acme Demo" maxRealms=3 \
    storageKinds=local,github quotaBytes=1073741824 \
    adminDevice=mbp adminKey=mbp-approver.json
tom_secrets_relay clients list
tom_secrets_relay clients policy acme maxRealms=5 storageKinds=local
tom_secrets_relay clients suspend acme        # "off" resumes it
tom_secrets_relay clients remove acme         # "purge" deletes its realms
tom_secrets_relay realms list [acme]
tom_secrets_relay realms map-path acme legacy /srv/nas/acme
```

A policy says how many realms a client may have (`maxRealms`), the storage
kinds its admins may choose (`storageKinds`: `local`, `github`, `object`
where the server has a bucket), its quota
in bytes over every realm and kept version (`quotaBytes`), and optionally
`maxVaults`, `maxBlobBytes` and `keepVersions` below the server's. A
suspended client's every request is refused; nothing is deleted. A
client's first admin device comes by an **invitation** (below), or is
named when the client is created (`adminDevice`, and `adminKey`: the
device's approver public key as `{ed25519, mlDsa65}` JSON), for a setup
without invitations. The client's admins then create
their realms (`local`, `github` or `object`, within the policy; a `path`
realm is one you map) and sign the device
lists themselves; you never hold a realm's key or master password, and
you see ids, names, sizes and times only.

**Inviting a client.** An invitation admits a client's first device
without you ever handling its keys (protocol.md 6.19). It needs
`relay.publicUrl`, the `https` address devices reach the server at: the
link names it.

```text
tom_secrets_relay invitations create --client acme [--expires 7d]
    [--first-realm local|github] [--note "Alice's laptop"] [--words]
    [--via tunnel [--relay tsm:https://<relay>] | --via e2e]
    [--file [--out <folder>]]
tom_secrets_relay invitations import <invitation>.tsm-admission [--out <folder>]
tom_secrets_relay invitations list [--client acme]
tom_secrets_relay invitations revoke <invitation>
```

`create` prints three things:

1. **The link**,
   `tsm-invite:https://<server>/<invitation>?k=<fingerprint>#<secret>`:
   send it to the client's first user (an e-mail is fine). It names the
   server and its identity key; its secret (128 bits) is never stored on
   the server.
2. **The verification code**, 8 digits (`--words`: 4 words), shown only
   this once: send it by **another channel** than the link (a call, a text
   message, in person). The server keeps neither it nor the link secret,
   only the SPAKE2 password value made from both, sealed under its
   identity key, until the invitation ends.
3. **The server's words**, which the device shows: tell them to the user
   with the code, so they compare them.

**The link in an e-mail.** `tsm-invite:` is no web address, so a mail
client does not make it a link: put it on a line of its own as plain text
(it has no spaces; check that the mail client did not break it across
lines), and ask the user to copy it whole into the manager app's
redemption, or into `tsm invite '<link>'` with the quotes (its `?` and `#`
mean something to a shell). The e-mail holds the link only: the code and
the words go by the other channel. A link that leaked alone opens
nothing; with its code it admits one device before the user does, so a
user who finds the invitation used tells you, and you revoke and invite
again (`--again`).

The user runs `tsm invite <link>` (or the manager app's redemption) and
types the code when asked. Link and code are proven together without
either crossing the network; the server proves its identity key to the
device; the device sends the public keys it made for the realm and is
recorded as the client's first admin; the first realm is created within
the policy (`--first-realm` fixes its storage kind) or the realm you
mapped is taken.

**Inviting from the app.** The manager app's **Servers** screen (Settings
› This app › "Servers I own…") does the same with your owner key: on the
server, "New invitation…" (the client, its first realm's storage or the
person's choice, the days it is valid, a note, the code as digits or words,
"Invite again"), then the invitation handed over in two steps, never both
on one screen: the link with "Copy the link", and after "Next: the code"
the code with "Copy the code" and the server's words. "Revoke" ends an open
invitation; "Policy…" changes a client's realms, storage kinds and quota,
and the client's line shows its usage (realms of the limit, devices, bytes;
never content). With several owner keys and a threshold, an invitation
waits as a proposal; the owner whose signature applies it is shown the link
and the code.

An invitation is valid 7 days by default (`--expires`, at most 30) and
used once. Five wrong codes **burn** it; it then opens nothing and you
make a new one. One invitation per client's first device: another, for
example after a lost first device, only with `--again`. Further devices
join through the client's own devices, without you.

`invitations list` shows each invitation's state: `open` (until when, and
the wrong codes so far), `used` (when, by which device, its platform,
approver key id and address, into which realm), `burnt`, `expired`,
`revoked`. Every invitation made, used, burnt, revoked or expired, and
every wrong code with its address, is also recorded in the store's audit
trail ([The audit trail](#the-audit-trail)). Redemptions are limited per address
(`store.invitationOpensPerHour`, 10 by default), refused or not.

**The storage layout**, all under `storage.directory` (default
`<relay.storage>/store`):

| Path | Holds |
| --- | --- |
| `keys/` | the identity and owner keys |
| `store.sqlite` | the store's database when `database:` names none ([The store's database](#the-stores-database)): the clients, realms, device lists and invitations, the used nonces, the secret store, the owner proposals, and the realms' head logs and audit chains |
| `migrations/` | the database's migration tree, written by the server at each start |
| `tenancy.json.migrated`, `secrets.json.migrated` | an older server's files, taken into the database at the first start; delete them once the server runs |
| `audit-anchors/` | the anchors of the audit trail's hash chain, signed with the identity key ([The audit trail](#the-audit-trail)) |
| `audit.jsonl.migrated` | an older server's invitation audit, taken into the audit trail at the first start; delete it once the server runs |
| `clients/<client>/realms/<realm>/` | a `local` realm: `blobs/<sha256>` and `index/<vault>.json`, the last `store.keepVersions` versions |
| `uploads/` | files uploaded for a write not yet made (not an `object` realm's: those go into its bucket), removed after an hour |
| `removed/` | `local` realms removed without `purge`, kept for you to delete |
| `logs/<client>/<realm>.json.migrated`, `realm-audit/<client>/<realm>.*.migrated` | an older server's head logs and realm audits, taken into the database at a realm's first use; delete them once the server runs |

The backup exports go into `store.backupDirectory` (default `backups`
beside the store's folder, `<relay.storage>/backups`): a folder the server
makes gets mode 0750 with the exports 0640, so a backup account of the
host reads them through the folder's group and never the store's own
folder (0700); a folder that exists (a volume's root) keeps its mode.

A `github` realm keeps its vaults in its repository (in the folder its
repository names, else `tsm/`), each write one commit with the vault file
and its record (`.tsm/store/<vault>.json`); the repository's history
keeps the older versions. A `path` realm is a directory you mapped, laid
out as a `local` realm's. Every path is made by the server from ids it
checked, so two clients never share a directory.

**Backups.** `tom_secrets_relay backup` (the owner request
`owner.backup.run`, protocol.md 6.25) writes an export of the store at once:
one tar archive `tsm-backup-<yyyymmdd>T<hhmmss>Z.tar` in the backup folder,
its newest `store.backupKeep` (7) kept. The server holds its writes back
for the moment of the snapshot (a write that comes meanwhile waits and
lands after it), so the export is consistent whatever the database.
`manifest.json` comes first and names every other file with its size and
SHA-256: the identity key's and the owner keys' public halves, every
client's record, every realm's record, device lists, kept vault versions
(their blobs, as the devices encrypted them), head log and audit chain. It
never holds a vault key, the server's or the owner's secret keys, an
invitation, or a `github` realm's token (nor its vaults, which its
repository keeps). `tom_secrets_relay backups` lists the exports; the
server's `/ready` and the `health` command's store line name the last one,
and so does the manager app's Servers screen. Running it regularly is
your own scheduler's.

**Targets and sealed backups.** `backup --to <target>` also sends the
export to `path:<folder>`, `object:<bucket>/<prefix>` (with
`store.backupObject`) or `git:<repository>` (a bare repository on disk or
an `https` remote), each repeatable, and `--sealed` (to
`store.backupRecipients`) or `--seal-to <recipients file>` seals it to the
owner's backup keys first (B3): a header line and an `age` file to hybrid
recipients, which names not even the clients. `backup keygen <file>` makes
a backup identity and prints its recipient. The targets, their
credentials (`storage backup-keys`, `storage backup-git-token`), snapshots
and bucket versioning (B2) and backups at a client (B5) are in
[Deploying the tsm server](deployment.md#backups).

Keep a copy of `keys/` apart from the exports, where only you reach it:
the export holds no secret key, and a server restored without its
identity key is a new server every device must pin again.

**Restoring** onto a new host (or the same one, emptied): install and
configure the server as before with `store.enabled: true`, put the old
`keys/` into the new store folder, leave the server stopped, and run

```text
tom_secrets_relay restore <source> [--identity <backup identity file>]
    [--token <client>/<realm>=<VAR>] ... [config=<file>]
```

`<source>` is an export (plain or sealed), the folder it was unpacked
into, `object:<bucket>/<prefix>` or `git:<repository>`; a sealed export
needs `--identity` and opens with nothing else.

It checks every file against the manifest, refuses an export made under
another identity key and a store that holds clients already, and puts the
clients, realms, device lists, vault versions, head logs and audit
chains back. A `github` realm's token is read from the variable `--token`
names; without it the realm waits until its client admin gives the token
again. Then start the server: the devices find the same identity key, the
same heads and the same head log, and go on.

**The devices' mirrors on GitHub.** Besides the server's own backups, a
vault on the server may be mirrored by its devices (protocol.md 6.17):
the vault's entry in the user's primary names a `github:` locator, and
the device that writes a version to the server pushes the same encrypted
file there, as one commit without history. The server takes no part in
it. While the server is down, devices read a newer version from the
mirror, read-only; once the server runs again (the same address and the
identity key from `keys/`, emptied or not), the user restores it from the
mirror in the manager app (Keys, "Restore the server from the mirror"),
which writes the mirror's newest version as a new version. The server's
head log then begins again; the devices' books begin again with it. When
the server and its keys are lost for good, the same button restores onto
a realm of another server instead: the user compares the new server's
words, the vault is created there with the user's device as the client's
admin (you create the client on the new server first, naming that device
as its admin), and the vault's entry in the user's primary names the new
server; the user's other devices follow at their next sync.

### The store's database

The store keeps its tenancy in a SQL database (protocol.md 6.24): each
client is a tenant of `tom_core_server`'s tenancy (its registry row holds
the client's id, name, policy, admin list and state: active, suspended,
removed or purged), and its realms, device lists and invitations are rows
of that tenant (`tsm_realm`, `tsm_device_list`, `tsm_invitation`). A
request never names its tenant: it is the client of the device that
authenticated, or of the client admin or owner that signed. The same
database holds the used nonces of challenges and signed requests
(`tsm_nonce`), a change counter (`tsm_store_state`), the secret store
(`tsm_secret`: the `github` realms' tokens, the open invitations' SPAKE2
password values and the object storage's access keys, sealed with
AES-256-GCM under a key derived from the identity key) and the owner
requests waiting for more owner-key signatures (`tsm_owner_proposal`, K3:
the request, its signatures, when it was proposed and when it is dropped;
[Who holds the owner key](#who-holds-the-owner-key)), at most 64 at once.

By default it is a SQLite file, `store.sqlite` in the storage directory:
nothing to set up, for one instance. For several instances name a MariaDB
or PostgreSQL database every instance reaches, in `relay.yaml`:

```yaml
database:
  type: postgresql          # sqlite (default), mariadb, postgresql
  host: db.internal
  port: 5432
  databaseName: tsm_store
  username: tsm_server
  password: ...             # keep relay.yaml readable by the server only
  sslMode: require          # PostgreSQL: disable, require, verifyFull
```

The server migrates the database at every start (the tree it writes into
`migrations/`, the same for every instance), so an upgraded server brings
its tables along. A server that finds `tenancy.json` and `secrets.json`
of an older version takes them in at its first start and renames them
`*.migrated` (`store: tenancy.json and secrets.json taken into the
database ...` in its log), and so the waiting owner proposals of
`owner-proposals.json` (`store: owner-proposals.json taken into the
database ...`; an expired one is left out). `tom_secrets_relay health`
reads the counts of clients and realms from the database.

### The audit trail

The store records what happened in `tom_core_server`'s audit trail, the
table `tom_audit_trail` of its database: one hash chain per instance
(`store@<host name>:<port>`, the same after a restart), each record
chained to the one before, so an edited or removed record breaks the
chain. Every hour and at a stop the server
writes an **anchor** of its chain's head, signed with its identity key,
into `audit-anchors/` in the storage directory; copy them somewhere the
server cannot write if the trail is to survive a server that lies about
its past. It records, never a secret:

- every invitation made, used, burnt, revoked or expired, and every wrong
  code with its address (target `invitation`);
- every change the owner made or tried (`owner`), with the owner keys
  that signed it;
- every leaf a realm's head log appended (`head_log`), with the vault and
  the tree head the log then signs (The head log, below);
- every blob a device fetched (`blob`), with the device, the vault, its
  version, the size and the source address;
- every head read, write, removal, device-list and admin-list change and
  refusal of a realm (`realm`, key `<client>/<realm>`), with the device,
  the vault, the version and the source address.

The owner reads it (one owner signature, protocol.md 6.18), across every
instance's chain, newest first:

```text
tom_secrets_relay audit list [--target invitation|owner|head_log|blob|realm]
    [--client acme] [--key <key>] [--since 2026-12-01T00:00:00Z] [--limit 100]
```

### The realm's audit and the devices' subscriptions

Besides the owner's trail, each realm has an audit of its own for the
client's admins (protocol.md 6.17): the same head reads, fetches, writes,
removals, list changes and refusals, as a hash chain in the store's
database (`tsm_realm_audit`), its head signed with the identity key. The
client admins' devices receive it as it happens and acknowledge it
(`tsm_realm_audit_state` keeps how far each did); a record is dropped once
every client admin acknowledged it and it is 30 days old. Several instances
append to the one chain of a realm, in order, and each tells the others of
its records over the database (as the other push events): a client admin's
device subscribed to any instance receives every instance's records.
Records of other instances may come out of order; the device sorts them
and reads a gap from the server.

Devices subscribe to their realm while unlocked: `GET /v1/store/subscribe`
is a WebSocket (behind a reverse proxy, let it upgrade: Apache needs
`proxy_wstunnel`, nginx `proxy_set_header Upgrade` and `Connection`). The
server pushes new heads, device-list changes, revocations (the revoked
device's connections closed at once), outside-write alerts and the audit,
and sends `ping` every `link.pingSeconds` (30), so the proxy's idle
timeout does not close a quiet subscription. Instances on one MariaDB or
PostgreSQL database pass the events to each other over `tom_core_server`'s
cluster invalidation bus through that database (its SQL channel, polled
every 2 seconds; a short note of each change, the head read from the
shared storage), so a device subscribed to one instance hears of a write
through another.

A subscribed `github` realm's repository is asked for its head every
`store.watchSeconds` (60), conditionally, so an unchanged head costs no
GitHub quota:

```yaml
store:
  watchSeconds: 60
```

### Enrollment requests

A workload machine joining a server group (protocol.md 6.27) may post
its enrollment request here: `POST /v1/enroll` (public, the request
signed by the key it names, for a client and realm that exist) keeps it,
sealed in the store's secret store, for the client's admins, who list and
answer it over their sessions (`store.enrollments`,
`store.enroll.answer`); the machine asks after it with
`POST /v1/enroll/status`. The server decides nothing: it checks the
request's signatures, the client and the realm, and limits a client to
32 waiting requests of at most 32 KiB, kept 7 days, and an address to 12
enrollment requests and status questions a minute. Behind a reverse
proxy, pass `/v1/enroll` and `/v1/enroll/status` like the other `/v1`
paths.

## The tenant key service

With the store on, the server also answers `POST /v1/keys`: each client's
(tenant's) own AES-256 key-encryption keys, used by a program of another
product that proves a workload identity the tenant trusts (protocol.md
6.33). Tom UAM wraps a tenant's token-signing keys with it.

- **What the tenant does,** as a client admin device, on the desktop
  app's Servers screen (Tenant keys) or with `tsm tenant-keys`: trusts
  an identity (`trust uam --issuer https://uam.example.org --subject
  tom-uam --audience tsm-key-service`, or an AWS account and role),
  creates or lets the program import a key at `<realm>/<vault>/<key>`,
  grants it `encrypt`, `decrypt`, `read`, and if
  it chooses `rotate` and `import`, and disables (revokes), enables,
  rotates or deletes the key (`delete --yes`: its material gone, a
  tombstone kept).
- **What the program does,** with `tom_secrets_client`'s
  `key_service.dart`: wrap, unwrap (any version not deleted), version,
  status, rotate, and the wrapped import of a key it generated or opened
  from a file (pending until it confirms; discarded after an hour).
- **What the server keeps:** the keys sealed in the store's secret store
  (under the identity key; with `keys.kms`, a KMS wraps that), the trusts
  (issuer, subject, audience; account, role), the grants, and per vault
  an RSA-3072 import key. No credential of the program. Every request and
  refusal goes into the realm's audit with the caller's request id.
- **An OIDC identity:** a program sends `Authorization: Bearer <identity
  token>` of its issuer (Tom UAM, a Kubernetes service account, Google
  Cloud, Azure). The key service verifies it against the tenant's trusts;
  the server itself claims `/v1/keys` (`TomEndpointCredentials`), so it
  neither reads such a token as one of its own nor logs a warning for it.
- **An AWS identity:** a program on AWS sends `Authorization: TSM-AWS
  <proof>`, a signed, unsent `sts:GetCallerIdentity` request naming the
  server's identity fingerprint and a random nonce (the signed header
  `x-tom-nonce`, so two proofs of one second differ). The server checks it
  is that request,
  for this server, signed within five minutes and never presented
  before, then sends it to STS, whose answer names the caller's account
  and role; the tenant's `aws` trust must name both. `store.awsStsRegions`
  lists the regions a proof may be signed for (default `us-east-1`, the
  global endpoint `https://sts.amazonaws.com/`); add the regional ones a
  program signs for (`eu-central-1` sends to
  `https://sts.eu-central-1.amazonaws.com/`). `store.awsStsEndpoints`
  replaces the endpoints (a VPC endpoint, or a test's fake); a proof
  naming any other endpoint is refused before anything is sent. STS
  that cannot be reached answers `unavailable`.
- **Its limits:** 600 requests per address and minute; answers come from
  the store in milliseconds. Behind a reverse proxy, pass `/v1/keys` like
  the other `/v1` paths, over TLS 1.2 or later.

### The key service's test harness

For another product's integration tests (Tom UAM's test stack),
`tom_secrets_relay keyharness` starts a throwaway server in a temporary
directory with:

- a test tenant `test-tenant`, realm `keys`, vault `uam` and key
  `tenant-key`;
- a demo OIDC issuer the tenant trusts (subject `tom-uam`, audience
  `tsm-key-service`), whose principal `uam` is granted `encrypt`,
  `decrypt`, `read`, `rotate` and `import` on the key.

```text
dart run bin/tom_secrets_relay.dart keyharness port=47930 control=47931
# prints one JSON line: service, control, keyReference, issuer, ...
```

Options `host=` (`0.0.0.0` in a container), `port=` (the service) and
`control=` (the controls; `0` picks a free port). On the control port:

| Request | What |
| --- | --- |
| `GET /state` | the service's address, `keyReference` (`tsm-key:http://127.0.0.1:47930/test-tenant/keys/uam/tenant-key`), the issuer, subject, audience and principal, `reachable` |
| `POST /token` | `{"token": ...}`, an identity token of the issuer; body `{subject?, audience?, lifetimeSeconds?}` for a token the tenant does not trust |
| `POST /control/disable`, `/control/enable` | revoke the key and enable it again (`key_disabled` meanwhile) |
| `POST /control/delete` | delete it (`key_deleted`, a tombstone) |
| `POST /control/rotate` | a new current version, as the tenant |
| `POST /control/revoke-grant`, `/control/grant` | revoke the principal's grant (`not_authorized`) and give it again |
| `POST /control/grant-import` | body `{"key": "keys/uam/<name>"}` (or `?key=`): grant the principal `encrypt`, `decrypt`, `read`, `rotate` and `import` at another path of the harness vault, where no key need exist, so a test imports a key there (`key.importKey` on `keys/uam`, `key.import`, `key.confirm`); another path is refused (`invalid_input`) |
| `POST /control/cut`, `/control/restore` | close the service's port (an unreachable service) and open it again |

The harness is an open relay without TLS holding demo data; it stops on
SIGINT or SIGTERM and removes its directory. In Dart tests,
`TomSecretsKeyHarness.start()` runs the same in-process.

## Releasing a confidential VM's slot key

With the store on, the server can release a confidential server's slot
key when none of its approver devices answers (protocol.md 6.11;
security.md, "The tsm server as the releasing party"). So a server in
server mode on a confidential VM (AMD SEV-SNP, Intel TDX, also under
Azure's paravisor) restarts unattended with no approver on line.

- **What the client does,** as a client admin device, an approver of
  that server: `tsm server confidential <host> --release-server
  https://tsm.example.org --release-client <client> --release-realm
  <realm>` (the server's words compared). The approver writes the
  server's expectation with its escrowed slot key into that realm
  (`confidential.set`), and the key file tells the confidential server
  where to ask. `--release-server none` takes it off.
- **What the confidential server does:** when no approver has released
  its key 30 seconds into its start (and every 30 seconds after), it asks
  a single-use challenge (`POST /v1/confidential/challenge`) and sends
  its evidence, bound to that challenge and to this server's identity, to
  `POST /v1/confidential/release`.
- **What this server does:** the check an approver runs
  (`tom_secrets_attestation`): the vendor's chain, the debug flag, the
  binding, the expected launch measurement and service version, the host
  data, the platform's TCB and revocations; then it answers the slot key
  sealed to the guest's one-time key. Every escrow written or removed,
  release and refusal goes into the realm's audit (`confidential_set`,
  `confidential_removed`, `confidential_release`,
  `confidential_refused:<reason>`), which the client's admins read.
- **What it keeps:** the expectations and escrowed keys in the store's
  sealed secret store (`confidential/<client>`), never answered back. The
  trade-off: whoever controls this server (its owner, root on its host,
  whoever reads its secret store's key; with `keys.kms`, the KMS key's
  administrators and the server's cloud identity) can release the key to
  a VM of the expected image. Offer it only on a server protected at
  least as well as the clients' approver devices.
- **Its limits:** 20 requests per address and minute on
  `/v1/confidential`; a challenge holds 2 minutes and is used once. Pass
  `/v1/confidential` through a reverse proxy like the other `/v1` paths.
- **What it reaches:** AMD's key distribution service and Intel's
  provisioning certification service for the collateral, kept for an
  hour (the service's operator guide names the paths). `store.confidential`
  names other ones, and other roots, for a test or a private mirror:

  ```yaml
  store:
    confidential:
      kds: https://kdsintf.amd.com
      pcs: https://api.trustedservices.intel.com
      pcsRootCrl: https://certificates.trustedservices.intel.com/IntelSGXRootCA.der
      # amdArks: {Milan: <SHA-256 of the ARK, 64 hex>}  # default AMD's
      # tdxRoots: [<SHA-256 of the root, 64 hex>]       # default Intel's
  ```

## GitHub realms, adoption and migration

A client's realm can keep its vaults in a GitHub repository instead of a
directory of the server (protocol.md 6.20). The client's admin gives the
repository and a fine-grained token for it (Contents read and write,
Metadata read); the server checks the token by making and deleting a
short-lived branch, keeps it sealed in its secret store, and from then on
writes every vault there, one commit per write. Allow it with
`storageKinds=...,github` in the client's policy. For GitHub Enterprise
Server, name its API:

```yaml
store:
  githubApi: https://github.example.org/api/v3
```

**Adopting a direct-access realm.** A client whose vaults are in a GitHub
repository already (the devices read and write it with their own tokens)
keeps them there: its admin registers the repository with
`tsm realms adopt`, and nothing is copied. The server reads the heads
(the files' hashes, never their content) and takes the device lists the
admin signed. Its vaults stay where the devices put them, at the
repository's root, with the server's write records under `.tsm/store/`.

**Parallel access.** Until the client's admin makes the realm
server-only, devices that have not switched to the server keep writing the
repository directly. The server takes a commit it did not make as an
outside write: it serves it, and a write through the server that finds
the file moved is refused (`stale_base`), so the device merges. Your
guarantees as the server's operator hold only on your own path: the device
lists, the audit of fetches and the signed writes do not cover a device
writing GitHub directly. `tom_secrets_relay realms list` shows the realm's
mode; while devices may write directly the store answers `parallel`. A
watched realm's repository is asked for its head conditionally every 60
seconds (an unchanged branch costs no GitHub quota).

**Server only.** The client's admin ends parallel access
(`tsm realms server-only`): from then on only the server's token should
write, the devices drop their own tokens, and a commit the server did not
make is marked `outside_write` and remembered (the last 50) for the
client's admins.

**Migration.** A realm moves between `github` and `local` storage
(`tsm realms migrate --to local|github`): the server refuses writes to it
while it copies each vault's newest version with its write record, then
switches it. Older history is not carried (the tool says so first). The
old repository is left as it is (the server forgets its token); an old
directory is set aside under the store's `removed/` folder until you
delete it.

## Behind a firewall: the tunnel and offline admission

A tsm server needs no inbound port. It can keep an **outbound tunnel** to
a relay (reach mode R3), sit behind a **third-party tunnel** such as
Cloudflare Tunnel or Tailscale Funnel (R4), and devices that cannot reach
it at all can be admitted by **files** (R5).

**Running behind a firewall (R3).** Give the server a relay and one of
that relay's instance tokens:

```yaml
tunnel:
  relay: tsm:https://relay.example.org   # the relay the tunnel goes to
  token: replace-with-the-relay-instance-token
  maxBackoffSeconds: 60                  # reconnect after 1, 2, 4 ... 60 s
```

At its start the server opens a WebSocket to
`wss://relay.example.org/v1/tunnel/<server>/serve` and registers with a
statement its identity key signs; it reconnects by itself when the relay
restarts or the line drops (`tunnel: registered at …` in its log). It
needs only outbound HTTPS to the relay. Devices then reach it through the
relay: invite them with `--via tunnel` (the link reads
`tsm-invite:tunnel+https://relay.example.org/…`) and their vault
locators name the tunnel (`tsm:tunnel+https://relay.example.org/<server>/…`).

Each device connection is one stream end to end to the server: a Noise
handshake with ML-KEM-768 to the server's **link key**
(`keys/server-link-key.json`, an X-Wing key signed by the identity key),
then the store API inside. The
relay checks the registration's signature and tells the device the
server's keys, which the device checks against the link before it sends
anything; a relay that changes a byte breaks the stream. The relay learns
which server, when and how much, never a client, a realm or a vault.

**Choosing or running a relay.** Any `tom_secrets_relay` can carry
tunnels: it needs nothing configured for it beyond instance tokens (a
server registers only with one, in token mode). Its limits are
`relay.tunnels.streamsPerServer` (64 device streams per server at once)
and `relay.tunnels.opensPerHour` (600 tunnel connections per address).
Using the operator's relay means the operator sees the metadata above;
to keep the operator out entirely, the client runs the relay package
itself (any host with a public HTTPS address, as in "Behind a reverse
proxy") and points `tunnel.relay` at it.

**Behind Cloudflare Tunnel or Tailscale Funnel (R4).** A tunnel provider
gives the server a public `https` hostname without an inbound port, but it
terminates TLS, so it would see the store API in the clear. The devices
therefore never send the store API to it: each connection is a WebSocket
`/v1/e2e` the server answers, and inside it the same end-to-end stream to
the server's link key as through a relay. The provider sees the upgrade,
the server key, when and how much; never a client, a realm or a vault.

1. Point the tunnel at the server's port and set its public hostname as
   the server's public URL:

   ```yaml
   relay:
     publicUrl: https://tsm.example.org   # the tunnel's hostname
     trustedProxies: [127.0.0.1/32]       # the connector, e.g. cloudflared
   ```

   With Cloudflare Tunnel, `cloudflared tunnel route dns <tunnel>
   tsm.example.org` and an ingress rule `service: http://localhost:8080`
   (the server's port); WebSockets pass by default. With Tailscale Funnel,
   `tailscale funnel 8080` on the server's machine, and the `ts.net`
   hostname it prints as `publicUrl`. The connector runs beside the server,
   so its address is the loopback one; list it in `trustedProxies` so the
   per-address counts take the device its `X-Forwarded-For` names.
2. Invite with `--via e2e`: the link reads
   `tsm-invite:e2e+https://tsm.example.org/…` and the device's vault
   locators `tsm:e2e+https://tsm.example.org/<client>/<realm>/…`.

The device reads the server key through the tunnel (`/v1/server-key`) and
uses it only when it verifies under the identity key the link names, so a
provider that answers another key opens nothing. Without `publicUrl` the
server answers `/v1/e2e` with a close (4404) and makes no `e2e`
invitation. Its limits are the tunnels' (`relay.tunnels.streamsPerServer`
streams at once, `relay.tunnels.opensPerHour` connections per address).
A request through a stream never counts as one from this host:
`owner.loopbackOnly` refuses it.

**Offline admission, step by step (R5).** When a device cannot reach the
server at all at its admission:

1. Make the invitation with a file:

   ```text
   tom_secrets_relay invitations create --client acme --file --out /tmp/acme
   ```

   Besides the link, code and words it writes
   `<invitation>.tsm-invite` (the link, the server's identity key and its
   link key statement). Hand the file to the user, the code by another
   channel.
2. The user runs `tsm invite --offline <invitation>.tsm-invite`, compares
   the words, types the code, and gets back `<invitation>.tsm-admission`:
   sealed to your server's link key, with the device's new public keys
   and a proof made from the link secret and the code. They bring it to
   you.
3. Import it on the server:

   ```text
   tom_secrets_relay invitations import <invitation>.tsm-admission --out /tmp/acme
   ```

   The server checks the proof (a wrong one counts as a wrong code, five
   burn the invitation), the device's signature and that the invitation
   is still open, admits the device, creates its first realm, burns the
   invitation, and writes `<invitation>.tsm-admitted`: signed by the
   identity key and sealed to the device.
4. The user runs `tsm invite --import <invitation>.tsm-admitted` and types
   the code again; the device checks the answer against the key from the
   invitation file and writes its realm the first time it reaches the
   server (directly, or through the tunnel).

A request that is used, expired or revoked is refused; importing the
same file again is refused, as the invitation is used.

## The head log

Every realm has a **head log** (protocol.md 6.21): an append-only Merkle
tree as Certificate Transparency builds it, over every write record the
server accepted and every head a device signed and handed over
(`store.heads.put`). The server signs its **tree head** (size, root, time)
with its identity key after every append and at least every minute, and
answers it with every head and every proof (`store.log.proof`: the
consistency path between two sizes, the audit path of each head).

Devices check it at every fetch and compare what they saw over their
approval links. A server that shows two devices different heads of one
vault, or rewrites its log, is found: the devices stop writing the vault
(`split_view`) until their user keeps one head. Nothing is to configure;
the log is kept in the store's database (`tsm_head_leaf`), one log per
realm that every instance appends to and signs the same tree head of, and
goes into the backups with the rest (an older server's
`logs/<client>/<realm>.json` is taken in at the realm's first use). Do not
edit or prune it: a log that lost or changed a leaf no longer proves
consistency with the tree heads devices verified, and every device of the
realm stops writing.

## Vaults in object storage

A tsm server in a cloud (S2, S3) or a client's MinIO (S4, S5) keeps its realms
in **object storage**: the storage kind `object`. Amazon S3 and MinIO (through
the S3 API) and Google Cloud Storage (through its own JSON API with the
server's workload identity, or through its S3-compatible XML API with HMAC
keys) work alike. The server gets one bucket of its own; each realm is a
prefix in it, `clients/<client>/realms/<realm>/`, holding the blobs
(`blobs/<sha256>`) and one index per vault (`index/<vault>.json`, its kept
versions). The bucket holds ciphertext and records only (hashes, sizes, ids
and times); the server's keys stay in its storage directory, its realm table
and secret store in its database.

**Configure it** in `relay.yaml`:

```yaml
storage:
  object:
    endpoint: https://s3.eu-central-1.amazonaws.com  # or https://storage.googleapis.com, http://minio.lan:9000
    bucket: tsm-acme-server       # one bucket per server
    region: eu-central-1          # "auto" for Google Cloud Storage; default us-east-1
    pathStyle: true               # <endpoint>/<bucket>/<key>; false: <bucket>.<host>
    credentials: keys             # keys (default), role or gcp
```

With `credentials: keys` the access keys are kept in the server's secret
store (sealed under a key of its identity key, never in `relay.yaml`).
Put them there on the server's host before the start, from the
environment, never as arguments:

```text
TSM_OBJECT_ACCESS_KEY_ID=... TSM_OBJECT_SECRET_ACCESS_KEY=... \
    tom_secrets_relay storage object-keys
```

(`--access-key-id-env <VAR>` and `--secret-env <VAR>` name other variables;
the server reads them at its next start.) With `credentials: role` the
server uses the AWS role it runs under, an ECS task's or an EC2 instance's,
and keeps no key. With `credentials: gcp` the server uses the Google Cloud
service account it runs as (a Compute Engine instance's, a GKE workload
identity's, a Cloud Run service's) and keeps no key either: it asks the
metadata server for an OAuth access token (cached until a minute before it
expires) and speaks Cloud Storage's JSON API with it; `endpoint` defaults
to `https://storage.googleapis.com`, `region` and `pathStyle` are not used:

```yaml
storage:
  object:
    bucket: tsm-acme-server
    credentials: gcp
```

Outside Google Cloud there is no metadata server, and the start stops
with "no credentials" (`GCE_METADATA_HOST` names another metadata server,
which only a test needs).

A client's policy allows the kind (`storageKinds=local,object`), and its
admins create `object` realms (`tsm invite --storage object` for the first
one, or an invitation `--first-realm object`). A realm removed without
`purge` is moved to `removed/<client>/<realm>-<time>/` in the bucket.

**At the start** the server checks the bucket and stops with what to do
when it is missing, when the credentials are refused, when no access keys
are kept, or when the store ignores conditional writes. It warns when the
bucket keeps no versions: turn **versioning on**, so a vault overwritten or
removed by mistake can be brought back from the bucket. The server still
keeps only `keepVersions` versions of each vault itself.

**Restrict the bucket to the server.** Only the server's identity reads
and writes the bucket. On AWS, a bucket policy for the server's role (or
its IAM user):

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "TsmServerOnly",
      "Effect": "Deny",
      "NotPrincipal": {"AWS": "arn:aws:iam::111122223333:role/tsm-acme-server"},
      "Action": "s3:*",
      "Resource": [
        "arn:aws:s3:::tsm-acme-server",
        "arn:aws:s3:::tsm-acme-server/*"
      ]
    },
    {
      "Sid": "TsmServer",
      "Effect": "Allow",
      "Principal": {"AWS": "arn:aws:iam::111122223333:role/tsm-acme-server"},
      "Action": [
        "s3:GetObject", "s3:PutObject", "s3:DeleteObject",
        "s3:ListBucket", "s3:GetBucketLocation", "s3:GetBucketVersioning"
      ],
      "Resource": [
        "arn:aws:s3:::tsm-acme-server",
        "arn:aws:s3:::tsm-acme-server/*"
      ]
    }
  ]
}
```

(A `NotPrincipal` deny also shuts out the account's administrators' own
roles; keep a break-glass role in it if you need one.)

**On Google Cloud**, with `credentials: gcp`: uniform bucket-level access,
versioning on, and the server's service account as the only member, bound
on the bucket, with no HMAC key:

```text
gcloud storage buckets create gs://tsm-acme-server --uniform-bucket-level-access
gcloud storage buckets update gs://tsm-acme-server --versioning
gcloud storage buckets add-iam-policy-binding gs://tsm-acme-server \
    --member=serviceAccount:tsm-server@acme-demo.iam.gserviceaccount.com \
    --role=roles/storage.objectUser
gcloud storage buckets add-iam-policy-binding gs://tsm-acme-server \
    --member=serviceAccount:tsm-server@acme-demo.iam.gserviceaccount.com \
    --role=roles/storage.legacyBucketReader
```

`roles/storage.objectUser` covers the objects (read, write, list, delete);
`roles/storage.legacyBucketReader` lets the server read the bucket's
versioning setting at its start (without it the start warns that the
versioning is unknown). Run the server as that service account: on Compute
Engine the instance's service account (with the `cloud-platform` scope),
on GKE a Kubernetes service account bound to it through Workload Identity
Federation, on Cloud Run the service's identity. Bind no other member on
the bucket and inherit none from the project. Through the XML API instead
(`credentials: keys`, `endpoint: https://storage.googleapis.com`,
`region: auto`), the same binding plus an HMAC key of that service account
(`gcloud storage hmac create ...`), kept with `storage object-keys`.

The start-up checks are the same: a missing bucket, a token the bucket
refuses (the binding is missing) and a store that ignores conditional
writes stop the start; versioning off is a warning. Of two instances on
one bucket only one wins a vault's write: the index is written with
`ifGenerationMatch`, the generation the instance read.

**MinIO on the premises** (S4, S5): a user of its own for the server with a
policy on its bucket only, and versioning on:

```text
mc mb local/tsm-acme-server
mc version enable local/tsm-acme-server
mc admin user add local tsm-server <secret>
mc admin policy create local tsm-server tsm-server-policy.json
mc admin policy attach local tsm-server --user tsm-server
```

where `tsm-server-policy.json` allows `s3:*` on
`arn:aws:s3:::tsm-acme-server` and `arn:aws:s3:::tsm-acme-server/*` only.
Set `pathStyle: true` (the default) for MinIO.

**Several instances** of one server serve one store when they share its
database, its bucket and its keys: `database:` names a MariaDB or
PostgreSQL database every instance reaches ([The store's
database](#the-stores-database); the default SQLite file is for one
instance), `storage.object` the same bucket, and every instance has the
same `keys/` (one storage directory on a shared volume, or the same key
files, or the same keys wrapped by one KMS). Then:

- an owner or client-admin request goes to any instance and holds on every
  other at once: each reads the tenancy again when another changed it (the
  change counter), with no restart;
- a session one instance opened is good at every other (its token is
  signed with a key derived from the identity key), so the load balancer
  needs no session affinity;
- a challenge and a signed request's nonce are taken once across all
  instances;
- a blob uploaded to one instance lies in the bucket, so the write may come
  to another;
- a vault's index is written with a conditional request (`If-Match` on the
  version read, `If-None-Match` for a new vault), so of two instances
  writing the same vault from the same head only one wins and the other
  answers `stale_base` (the device fetches and merges, as after any other
  device's write);
- a change that finds the tenancy changed by another instance since the
  request read it is answered `unavailable` with reason `retry`, and the
  device sends it again;
- an owner proposal (K3) made at one instance is listed and cosigned at
  any other: a cosignature reads, extends and writes the proposal under a
  lock every instance takes (`tsm-owner-proposals`), and only the instance
  that deletes the completed proposal applies it, so two cosignatures at
  two instances neither lose a signature nor apply the request twice.

Serve `object` and `github` realms this way; a `local` or `path` realm
lives in one instance's directory and belongs to one instance. A realm's
head log and its audit chain are the database's, so any number of
instances serve one realm: they append to one log and sign the same tree
heads, and append to one audit chain. Each instance keeps its own hash
chain in the owner's audit trail, which `audit list` reads across all of
them.

What the cloud provider sees is in the security model's
[Deployment setups compared](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/security.md#deployment-setups-compared).

## Who holds the owner key

The owner key administers clients (protocol.md 6.26). Four ways to hold
it; the security model compares them in
[Deployment setups compared](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/security.md#deployment-setups-compared).

- **K1, you:** the owner key the server makes at its first start
  (`keys/owner-key.json`); sign on the server's host or move the file to
  your machine and sign with `key=<file>`.
- **K2, the client:** the client makes its key on its own machine
  (`tom_secrets_relay owner keygen client-owner.json`) and the server is
  configured with its public half (`owner.publicKey`).
- **K3, both:** several owner keys and a threshold, below.
- **K4, a cloud KMS:** the server's keys kept only wrapped by AWS KMS,
  Google Cloud KMS or Azure Key Vault, below. K4 combines with K1, K2 or
  K3.

### K3: you and the client together (S5)

For a server you manage in a client's network, make the owner two keys
with threshold 2: neither of you can admit, change or remove a client, or
make an invitation, alone.

1. Each of you makes an owner key on your own machine and sends the other
   the public key it prints (and compares its words over another channel):

   ```text
   tom_secrets_relay owner keygen operator-owner.json
   tom_secrets_relay owner keygen client-owner.json
   ```

2. Configure the server before its first start (the set is kept in
   `keys/owner-set.json` from then on):

   ```yaml
   owner:
     keys:
       - label: operator
         publicKey: <the operator's public key>
       - label: client
         publicKey: <the client's public key>
     threshold: 2
   ```

   The server then makes no owner key of its own; `tom_secrets_relay owner
   show` and `GET /v1/identity` name the two keys and the threshold.
3. One of you proposes a change, signed with the own key, from anywhere
   the server answers (`server=`, the server's words printed to compare):

   ```text
   tom_secrets_relay clients create acme name="Acme" maxRealms=2 \
       key=operator-owner.json server=https://tsm.acme.example
   ```

   With one of two signatures the server keeps it as a proposal for 7 days
   and prints its id. Reading (`clients list`, `realms list`,
   `invitations list`, `owner proposals`) needs one signature.
4. The other reads what it does and signs it; the signature that reaches
   the threshold applies it, and its answer (an invitation's code, say)
   goes to that signer:

   ```text
   tom_secrets_relay owner proposals key=client-owner.json server=...
   tom_secrets_relay owner sign <id> key=client-owner.json server=...
   tom_secrets_relay owner sign <id> --yes key=client-owner.json server=...
   ```

   (`owner propose <request>` is the same as the request itself, said
   explicitly.) A proposal nobody signs is dropped after 7 days.

An owner who uses the desktop app does the same on its **Servers** screen
(the app's user guide, "Servers you own"): the owner key made or imported
there (the file `owner keygen` wrote), the server pinned by its words, the
proposals read and signed, a new client, a suspension or a removal
proposed, the clients, realms and invitations read, and a notification
when a proposal waits for that key.

Changing the owner set is itself an owner request that needs the old
threshold; it drops every waiting proposal:

```text
tom_secrets_relay owner keys set threshold=2 operator=operator-owner.json \
    client=<public key> auditor=auditor.pub key=operator-owner.json
```

Changing `owner.keys` in `relay.yaml` later changes nothing: the server
keeps its set and says so in the log.

### K4: the server's keys wrapped by a cloud KMS (S2, S3)

With `keys.kms` the identity key's, the owner key's and the server link
key's secrets are written only sealed under data keys the KMS wraps, and
unwrapped into memory at each start with the server's cloud identity. A
copy of the server's storage in another account cannot start. Set it
before the first start:

```yaml
keys:
  kms: aws:arn:aws:kms:eu-central-1:111122223333:key/<key id>
  # kms: gcp:projects/acme/locations/europe-west3/keyRings/tsm/cryptoKeys/server
  # kms: azure:https://acme-tsm.vault.azure.net/keys/tsm-server
```

or convert the keys of a running server: stop it, wrap, configure, start.

```text
tom_secrets_relay keys wrap --kms aws:arn:aws:kms:eu-central-1:111122223333:key/<key id>
```

Each file is read back through the KMS before it replaces the old one. A
key file in the clear while `keys.kms` is set, a wrapped one without it,
and a KMS that refuses all stop the start with what to do. The server
also hardens its process at start as the secrets service does (no core
dumps, no debugger, its memory locked where the memory-lock limit allows:
`LimitMEMLOCK=infinity` under systemd, `--ulimit memlock=-1` in Docker).

**AWS KMS.** A symmetric customer managed key. The server's role (an EC2
instance profile or an ECS task role; static `AWS_ACCESS_KEY_ID` /
`AWS_SECRET_ACCESS_KEY` only for a test) may encrypt and decrypt with it,
with the encryption context the server binds:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "TsmServerKeys",
      "Effect": "Allow",
      "Principal": {"AWS": "arn:aws:iam::111122223333:role/tsm-acme-server"},
      "Action": ["kms:Encrypt", "kms:Decrypt"],
      "Resource": "*",
      "Condition": {
        "StringLike": {"kms:EncryptionContext:tom-data-key": "tsm-server:*"}
      }
    }
  ]
}
```

(the key policy's statement; the key's administrators keep their own).
The region is the ARN's, else `keys.kmsRegion` or `AWS_REGION`;
`keys.kmsEndpoint` names a VPC endpoint.

**Google Cloud KMS.** A symmetric `ENCRYPT_DECRYPT` crypto key; the
service account the server runs as (Compute Engine, a GKE workload
identity, Cloud Run) holds `roles/cloudkms.cryptoKeyEncrypterDecrypter`
on that key alone:

```text
gcloud kms keys add-iam-policy-binding server --keyring tsm \
    --location europe-west3 \
    --member serviceAccount:tsm-server@acme-demo.iam.gserviceaccount.com \
    --role roles/cloudkms.cryptoKeyEncrypterDecrypter
```

The token comes from the metadata server; no key file.

**Azure Key Vault.** An RSA key (or an AES key on a Managed HSM with
`keys.kmsAlgorithm: A256KW`); the server's managed identity has the
**Key Vault Crypto User** role on the key (RBAC), or an access policy
allowing `get`, `wrapKey` and `unwrapKey`:

```text
az role assignment create --role "Key Vault Crypto User" \
    --assignee <the managed identity's principal id> \
    --scope /subscriptions/<sub>/resourceGroups/<rg>/providers/Microsoft.KeyVault/vaults/acme-tsm/keys/tsm-server
```

Name the key without a version to use its current one; a wrapped file
records the version that wrapped it, so a rotated key still opens it.

## Choosing a setup

This section is about the relay as a **tsm server** that keeps vaults for
clients: the store and its administration, invitations, the reach modes
R1 to R5 ("Behind a firewall"), the storage kinds, the backups and the
owner-key options K1 to K4, each described above. The protocol
document's sections 6.16 to 6.26 specify them, and the security model
compares the options in
[Deployment setups compared](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/security.md#deployment-setups-compared).
The kit for each setup is in
[Deploying the tsm server](deployment.md#which-kit-for-which-setup).

A setup is five choices. Whatever you choose, devices pin the server's
identity key and are admitted by an invitation's link and code, and no
one but the client's own devices can read a vault.

Root on the tsm server's host reads ciphertext, the storage tokens and
the tenant keys it keeps, never a vault's contents. The machines that use
the secrets are another matter: root or an administrator of a server that
runs the secrets service reads every vault that server serves, and a
rebuilt service run by its ordinary users gets nothing only where its
identity key is behind the system install or the macOS keychain item.
Choose those machines with
[A rebuilt or modified service](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/security.md#a-rebuilt-or-modified-service)
in mind.

1. **Where the server runs:**
   - S1: an internet-facing host you run (a VM, a machine like bigbeast);
   - S2: your account in a public cloud;
   - S3: the client's own cloud account, run by the client;
   - S4: the client's premises, not reachable from outside;
   - S5: your server placed in the client's network, managed remotely.
2. **How devices reach it:**
   - R1: direct HTTPS;
   - R2: a VPN or the LAN only;
   - R3: an outbound tunnel the server keeps to a relay (yours or one the
     client runs), end to end encrypted to the server;
   - R4: a third-party tunnel (Cloudflare Tunnel, Tailscale Funnel), end
     to end encrypted to the server;
   - R5: offline admission by files carried by a person, then R1 to R4.
3. **Where vaults are stored:** `local` (the server's disk), `object`
   (an S3-compatible bucket: AWS S3, Google Cloud Storage, MinIO),
   `github` (a repository per realm) or `path` (a directory or NAS share
   you map).
4. **Backups:**
   - B1: a trusted machine pulls the export over the VPN into a private
     repository;
   - B2: cloud snapshots or bucket versioning, with a copy in another
     account or region;
   - B3: the export sealed to your backup keys, kept anywhere; the backup
     key goes on your emergency sheet;
   - B4: each realm mirrored to GitHub;
   - B5: (S5) backups into the client's storage only, optionally a sealed
     copy for you.
5. **Who holds the owner key:** K1 you, K2 the client, K3 both (two of
   two signatures for every change), K4 wrapped by a cloud KMS.

**Families and small teams:** S1 or S2, R1, `local` or `object`, B3 and
B4, K1. You run one server for several households; each is a client with
its own realms. Sealed backups (B3) can lie on any storage without
showing even who your clients are, and each realm's GitHub mirror (B4)
lets a family read its vaults if your server is gone. You hold the owner
key: you can admit and suspend clients, never read them.

**A company that wants control:** S3, R1 or R2, `object`, B2 and B3, K2
or K4. The company runs the server in its own cloud account, so nothing
leaves it; R2 keeps the server off the internet where every device has the
VPN. A bucket with versioning and a copy in another account (B2) is the
cloud's own recovery, a sealed export (B3) the one that survives losing
the account. The company holds the owner key (K2), or lets its cloud
KMS hold it (K4) so a copied server cannot start elsewhere.

**Closed networks:** S4, R2 with R3 through a relay the client runs for
phones, `path`, B1 or B3, K2. The server is not reachable from outside;
laptops reach it on the LAN or VPN, phones through a relay the client
also runs, so no outside operator sees even the metadata. Devices that
cannot reach it when they are admitted use offline admission (R5).
Vaults live on the client's NAS (`path`), backups are pulled over the VPN
(B1) or sealed (B3).

**A managed service at a client:** S5, R3, `path` or `object`, B5 (and
B3), K3. Your server runs in the client's network and keeps an outbound
tunnel to your relay, so it needs no inbound port; the client's data stays
in the client's storage (B5), and a sealed copy for you (B3) shows you
nothing. The owner is both of you (K3): neither admits or removes a
client, or changes a policy, without the other.

**What each choice exposes** is in the security model's table: the
network path, the relay operator, the tunnel provider, the cloud
provider, the NAS's administrators and GitHub each see metadata or
ciphertext, never content, and each can deny service.

## The alternative: a magic-wormhole server

For pairing alone, the apps and `tsm pair` can use a magic-wormhole mailbox
server instead of a relay server (`wormhole:ws://…`): the magic-wormhole
project's public one (`ws://relay.magic-wormhole.io:4000/v1`) or one you
run yourself (`magic-wormhole-mailbox-server`), unchanged. It needs no
token and carries only the pairing's encrypted messages, under the app's
own application id. It offers no approval link and no mailbox. The public
one is run by volunteers and is not always up; a relay server of your own
is the dependable choice.

The flows draw the pairing and the approval link through a relay server
too:
[the flows document](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/flows.md).
