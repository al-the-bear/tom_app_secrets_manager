# Changelog

## 0.1.115

- **[D]** A program in a Docker container (protocol.md 6.34): the approval
  prompt shows its Compose service (`<host>/<project>/<service>`), the
  container's name and its image, offers "Only for this image" (ticked)
  and "Only for this program in the container", and no file pin, as for a
  pod. Texts in English, German, French and Spanish.

## 0.1.114

- **[D]** Configuration entries (protocol.md 5.13): the entry type
  "Configuration" for configuration that is not secret (a publisher
  profile), created from the list's "New configuration" and edited with
  plain custom fields; the editor shows no password, one-time code,
  protect button or attachments for it and refuses to save one holding a
  secret. Programs read it with `config.get` without a prompt. Texts in
  four languages.

## 0.1.113

- **[D]** Fingerprint requests (protocol.md 5.12): a prompt of a program
  that asks only for fingerprints of values, or whether a copy it holds is
  the value, says so with the context, and that the value stays in the
  service.

## 0.1.112

- **[D]** The purpose a program names (protocol.md 5.2): the approval
  prompt shows why the program says it reads ("Purpose"), and Clients ›
  Audit log shows it in each record's line; it never decides anything.

## 0.1.111

- **[D]** Requested entries (protocol.md 5.11): entries a program asked you
  to fill head the Proposals screen (who asked, why, each field to fill or
  filled; counted in the rail's badge) until they are filled; "Fill it",
  and the entry's `tsm-entry:` link, open it in the editor, whose banner
  names the request and attaches a file field under its name. The app
  registers `tsm-entry:` beside `tsm-invite:` (macOS Info.plist, the MSIX
  manifest, the deb's `.desktop` file, a plain install's registry or
  handler entry). Texts in four languages.

## 0.1.110

- **[D]** The approval prompt of a generated entry (protocol.md 5.10):
  "A program asks to create the secret *entry*" (or "to replace the value
  of *entry*"), the entry, its kind, dimensions and purpose, that the
  program gets no value, answered "Create it" / "Replace it" or "Refuse
  it", never remembered; a replacement warns that what uses the value
  stops working. Texts in four languages.

## 0.1.109

- **[D]** A server group's "Security profile…" (Pairing › Server groups,
  the same dialog as a device's): the profile every member takes, a
  development one with the master password, the vaults it may not serve
  named as they leave the group; the group's line names it. The setup
  assistant asks how strict a server group's members are and its step
  opens the dialog with that profile chosen.

## 0.1.108

- **[D]** The setup assistant fills in the screen a step opens: the device
  to pair named on Pairing, "Security profile…" with the chosen profile,
  "New server group…" with its name and vaults, "Enrollment policy…" with
  the step's rule, "New invitation…" for the client (or "New client…"
  with its id) on Servers, the emergency sheet on Keys. Which cloud (AWS,
  Google Cloud, Azure) now also refines a server in a company's cloud, a
  server group and the serverless setups: their steps, identities, KMS
  keys and files are that cloud's.

## 0.1.107

- **[D]** The setup assistant (Help › "Set up Tom Secrets Manager…", the
  First run's last page, an empty Pairing screen; on the phone Settings ›
  "Set up Tom Secrets Manager", copying only): from the scenario catalogue
  built into the app, the questions one at a time with "Why do we ask?",
  the refinements of the chosen setup, the recommendation with its
  alternatives compared (security, effort, what you need), its risk and
  "Updating this setup", the steps with the device that runs each, the
  commands to copy, a check and what to do when it fails (a step the app
  does opens its screen), and the configuration files filled with your
  values, copied or saved. Several setups kept on the device, never a
  secret.

## 0.1.106

- **[D]** A file's password an office application proposes shows under
  Proposals with the file's name (and whether it is the password to modify
  it); "Update the password" updates the login naming the file or the one
  titled with its name, which then names the file too; a new login names
  the file by its key. Settings › Integrations › "Office applications ask
  Tom Secrets Manager for file passwords" links `office-credential-tsm`
  (service 0.136.0, client 0.4.17).

## 0.1.105

- **[D]** Removing a member of a shared vault on a tsm server (or rotating
  its keys) replaces the vault's key on the server: the removed member's
  old key is refused for the vault and the files beside it (service
  0.135.0, core 0.6.30).

## 0.1.104

- **[D]** Environment profiles are created and edited through the entry
  editor's own fields (variables, dimensions, includes, description) and
  checked with Check; their grants and approval prompts name the profile.

## 0.1.103

- **[D]** Entries of type "Environment profile" (`env-profile`, run by
  `tsm env`) are shown with their own label, colour and icon, and a
  `tsm-env` grant on Clients › Grants as the run it is.

## 0.1.102

- **[D]** A server on a confidential VM (AMD SEV-SNP, Intel TDX): its
  line on the Pairing screen reads "identity protection: confidential ·
  slot key released only to its attested launch measurement", and its
  admin-breach warning is the reduced one (root inside the VM reads what
  the service holds while it runs; nothing is kept at rest), acknowledged
  at the level `confidential` and asked again if the level drops
  (tom_secrets_client 0.4.15).

## 0.1.101

- **[D]** A server in a Nitro enclave: its line on the Pairing screen
  reads "identity protection: measured · keys released only to the
  measured enclave image", and its admin-breach warning is the reduced one
  (root reads the values its grants give the programs there, the vaults
  and their keys stay in the enclave), acknowledged at the level
  `measured` and asked again if the level drops (tom_secrets_client
  0.4.13).

## 0.1.100

- **[D]** `tsm-invite:` links open the app at "Add a realm" with the link
  filled in, on every platform: the Info.plist URL type (macOS), the MSIX
  protocol extension and a plain install's registry (Windows), the deb's
  `.desktop` handler and a plain install's own (Linux).
- **[D]** "Make a token on GitHub…" for an invitation's first realm in
  GitHub (service 0.111.0).

## 0.1.99

- **[D]** "Serve through a tsm server…" in a realm's menu: adopt a
  realm's GitHub repository by a tsm server, see each device's route,
  switch this device, make it server-only (the GitHub access to revoke
  listed) and move it to another storage kind, what is left behind stated
  first (service 0.110.0).

## 0.1.98

- **[D]** "Add a realm › On *server*": a client's admin device makes a
  further realm on its tsm server (on the server or in a GitHub
  repository), the client's policy shown first; the emergency sheet
  offered (service 0.109.0).

## 0.1.97

- **[D]** Joining a tsm server by invitation: "Check the server" shows the
  server's words before the code is asked (`invite.server`, service
  0.108.0); the first realm on the server or in a GitHub repository; the
  emergency sheet offered; an expired, used, revoked or burnt invitation
  said plainly.
- **[D]** Servers I own (Settings › This app, the Servers screen): a
  client's policy and usage (realms of the limit, devices, bytes), "New
  invitation…" handed over in two steps (the link, then the code, never on
  one screen), "Revoke"; the owner key kept in a personal vault entry and
  read back from it.

## 0.1.96

- **[D]** The All realms view of Keys, Clients and Pairing (protocol.md
  6.15): the keys and secrets due, the alerts, grants and audit, and the
  devices of every unlocked realm, the realm on every row, each action
  (renew a token, revoke a grant or an alert's grant, mark an alert
  expected, revoke a device) sent in its row's realm; the rail's Keys,
  Clients and Pairing keep the All realms view. The alerts on unusual use
  are watched in every unlocked realm, each naming its realm.

## 0.1.95

- **[D]** Fills across realms (protocol.md 6.15): the macOS AutoFill
  snapshot holds the personal and shared logins and passkeys of every
  unlocked realm, each naming its realm (a further realm's ids prefixed
  `<realm>:`); the provider's list shows the realm once more than one is
  there; a realm locked on its own drops its logins. Windows' passkey list
  names each passkey's realm once more than one realm is unlocked.

## 0.1.94

- **[D]** The All realms view's header is read in its own words again (its
  search field and chips) and fits a narrow window.

## 0.1.93

- **[D]** Realms in the app (protocol.md 6.15): the realm switcher in the
  rail (each realm's colour and lock state), the All realms view (every
  unlocked realm's entries and health findings, the realm on every row),
  "Add a realm" (a new or an existing primary, a pairing into one, an
  invitation of a tsm server, online or by files), a realm's menu (rename,
  make the default, remove, leave), unlock per realm, the realm in every
  prompt, notification and the Clients, Settings and Pairing screens; the
  Pairing screen's "Also a client admin", "Join another realm", "Leave this
  realm", a device that left with "Revoke", and "Also in your other realms".
  On `tom_secrets_client` 0.4.3.

## 0.1.92

- **[D]** On `tom_secrets_service` 0.106.0, `tom_secrets_core` 0.6.16 and
  `tom_secrets_client` 0.4.2 (pairing into a realm, protocol.md 9.8): the
  Pairing model names its realm on every request and passes a new device's
  store keys of a server realm to `pair.record`.

## 0.1.91

- **[D]** Realm uids (protocol.md 6.15): the app and its packages take
  `tom_secrets_client` 0.4.1, `tom_secrets_core` 0.6.14 and
  `tom_secrets_service` 0.105.0. A primary made by the First run, or the
  demo vault of the user's own, carries a realm uid; the Pairing screen
  hands the giver's uid on in the bundle (`giverKeys.realm`); the phone
  checks revocations in the primary's realm.

## 0.1.90

- Flutter 3.50 and Dart 3.14: the apps and `tom_secrets_ui`,
  `tom_secrets_desktop` and `tom_secrets_mobile` are built on
  `package:material_ui` (floors `sdk: ^3.14.0`, `flutter: ">=3.50.0"`),
  over the Tom UI modules on it (`tom_ui_support` 0.2, `tom_credentials_ui`
  0.2, `tom_sync_ui` 0.2, `tom_host_ui` 0.1.2, `tom_flutter_ui` 2). The key
  fields and the merge view are constructed in their module's scope and
  read the module's words, which the apps mount under `tom_credentials_ui`
  and `tom_sync_ui` (English; the other languages filled from it).

- **[D]** A pod's approval prompt offers "Any image signed by …" where the
  node service verified the image's Sigstore signature.

## 0.1.89

- **[D]** Clients › Release keys (protocol.md 6.31): the release keys of
  groups and hosts, added from the pipeline's public half, removed; the
  statements published and taken. Grants: "Approve the next version…".
  The approval prompt offers "Any build signed by …" for a signed program.

## 0.1.88

- **[D]** Pairing: a server group member replaced as cattle says "Replaced
  by …" (and the new one "Replaces …") instead of an audit lag alert
  (protocol.md 6.28).

## 0.1.87

- **[D]** Servers › Tenant keys (protocol.md 6.33): the clients on tsm
  servers this device is an admin of (named by its server vaults, or
  added by address with the server's words compared); per client its
  keys (state, versions, grants per identity) created, rotated, disabled
  ("revoked"), enabled and deleted with the path typed again; OIDC
  identities trusted (the issuer's discovery checked once) and AWS ones,
  removed with their grants; grants ticked per identity and key, and
  revoked. Through the service's `serverRealm.keys`; desktop only.

## 0.1.86

- **[D]** Clients › Audit log ("… (server vaults)") shows the tenant key
  service's records (protocol.md 6.33): the principal as the client, the
  key and version, the caller's request id, a refusal's kind. Built on
  service 0.88.0.

## 0.1.85

- **[D]** The approval prompt of a program in a pod (a Kubernetes node
  service, protocol.md 6.29): the pod, its service account and its image
  shown; "Only for this image (digest)" preselected and "Only for this
  program in the pod" offered; no file pin for a pod. Built on service
  0.87.0.

## 0.1.84

- **[D]** Server groups (protocol.md 6.27, E4): "Enrollment policy…" on a
  group's line: rules typed and checked one per line, the member limit,
  how long a member may go unseen, the end, autoscaling and whether a
  person confirms (off by default for Kubernetes and autoscaling groups);
  signed by this device, named on the group's line, removed. A waiting
  request the policy covers shows its policy and what its proof showed
  (core 0.6.3, service 0.86.0).

## 0.1.83

- **[D]** Server groups (protocol.md 6.27): "New server group…" offers
  "Machines post their requests to a tsm server" (address, client, realm,
  the server's words compared before Create), sent as the group's
  `store`, which its bundle carries; the group's line names its tsm
  server; each waiting request names the way it came (the tsm server, a
  relay mailbox, the control location, a request file) (service 0.85.0).

## 0.1.82

- **[D]** Server groups (protocol.md 6.28): "Members…" gives each member
  its own GitHub token through the token guide (checked, sealed to that
  member in the group key file) and shows its reach; "Control location…"
  moves a group's key file, its members following without enrolling
  again, the group's line saying how many have; a new group's control
  repository token is kept as a server's is. The group's buttons sit
  under its line (core 0.6.2, service 0.84.0).

## 0.1.81

- **[D]** Server groups (protocol.md 6.27, 6.28): the Pairing screen's
  Server groups section creates a group with its control location, shows
  its members (removed one by one), its vaults, an enrollment token and
  the enrollment bundle once, lists the machines asking to join with their
  words to approve or refuse, and admits a request file; a server pairing
  in can join a group; "For every member of …" in Waiting on a server
  (core 0.6.0, service 0.82.0).

## 0.1.80

- **[D]** "Restore the server from the mirror" offers another server when
  the old one and its keys are lost: its address, client and realm (or
  its pasted key), its words compared, then the vault restored there and
  its entry moved; the other devices follow at their next sync (service
  0.81.0).

## 0.1.79

- **[D]** The Servers screen shows each tsm server's last backup (its
  newest export, `owner.backups`, protocol.md 6.25), or that it has none.

## 0.1.78

- **[D]** A vault on a tsm server can be mirrored on GitHub: the Keys
  screen's "Mirror on GitHub…" sets or removes the mirror (the row says
  where), and "Restore the server from the mirror" writes the mirror's
  newest version to a new or emptied server; the app says the server's
  head log begins again from that version. While the server is down and
  the mirror is newer, the vault is shown read-only from it (service
  0.80.0).

## 0.1.77

- **[D]** Clients › Alerts tells of a tsm server realm's revoked device
  trying again, a vault fetched by a device for the first time, the fetch
  volume and refusal bursts; Clients › Audit log shows the realm's records
  the server sent ("… (server vaults)"), checked against its identity key.

## 0.1.76

- Shared vaults on a tsm server (tsm_next3b): "New shared vault…" offers
  "On a tsm server" (the server's words compared; shared within the
  server's client), the vault with a key of its own there carried in its
  recipients file; "Open a shared vault…" takes a `tsm:` location after
  the server's words were compared; "Move to another backend…" moves a
  shared vault with its recipients file and inbox, written for the new
  place. Built on tom_secrets_core 0.5.3 and tom_secrets_service 0.78.0.

## 0.1.75

- The Servers screen (tsm_next2j, protocol.md 6.18, 6.26): the owner of
  tsm servers works from the app. An owner key made or imported (the file
  `tom_secrets_relay owner keygen` writes), kept in the app's keychain
  item, its public key copied for the operator; servers pinned by their
  identity words; per server the proposals (what each does, who proposed
  and signed it, until when; Sign, Decline), the clients (New client…,
  Suspend, Resume, Remove: applied, or proposed while the threshold needs
  other owners), the realms and the invitations; a badge and a
  notification when a proposal waits for this owner key. Built on
  tom_secrets_core 0.5.2's owner client.

## 0.1.74

- Vaults on a tsm server (tsm_next3): created in the New vault dialog ("On
  a tsm server", the server's words compared), opened, refreshed and saved
  like vaults on GitHub, and moved between GitHub, a file and a tsm server
  with "Move to another backend…" (the old copy removed once confirmed);
  the Keys and Environments screens name each vault's backend. Built on
  tom_secrets_core 0.2.88 and tom_secrets_service 0.71.0.

## 0.1.73

- A server's own token (tsm_next0d, protocol.md 6.14): each server machine
  gets a fine-grained GitHub token of its own, `tsm-<server>`. The Pairing
  screen asks for it when a server pairs and after "Make it a server…";
  "Renew its token…" and the Keys screen renew it. The guide names the
  repositories and permissions and opens GitHub's new-token page filled
  in; the service it carries (0.67.1) checks the token before keeping it.

## 0.1.72

- Read-only servers (tsm_next0c, protocol.md 6.14): a server paired or made
  from now on writes to no repository; the Pairing screen's "Read-only…"
  switches it and names its relays. Its waiting requests and audit reach
  this device over the approval link or this device's relay mailbox, which
  the service it carries (0.66.0) reads. With tom_secrets_core 0.2.82.

## 0.1.71

- A server's control location (tsm_next0b, protocol.md 6.14): the Pairing
  screen asks where a server's key file, waiting requests and audit go
  when it pairs and when a device is made a server (layouts L1–L4, never
  the primary's repository), and moves a server's control files off the
  primary's repository ("Control location…"). With tom_secrets_core 0.2.81,
  tom_secrets_client 0.2.58 and the service 0.65.0 it carries.

## 0.1.70

- The app speaks English, German, French and Spanish (tsm_i18n12): the
  system's language when it is one of them, else English; chosen on the
  First run's first page and in Settings › This app ("Language", found by
  the settings search), kept as `app.language` and applied at once, open
  dialogs included, without a restart. Material's own texts (date
  pickers, text menus) follow the same locale. The macOS menu bar, the
  AutoFill extension, the local-network question and the browser
  extension follow the system's (the browser's) language in the four.
  German, French and Spanish are machine-made translations (glossary
  `tom_secrets_ui/lib/resources/glossary.md`), for the user's review.

## 0.1.69

- The text move is complete: every text of the app comes from the
  resources and every element the user acts on is declared for the UI
  authorization, both checked by the packages' coverage tests; the
  GitHub token's name and description on GitHub's new-token page too. No
  visible change.

## 0.1.68

- The phone app's own screens (the shell, the setup, Settings and its
  search, the Autofill and passkey screens) read their texts from
  resources and check every button and field against the UI
  authorization (no visible change but counts of one in the singular: "1
  conflict to settle").

## 0.1.67

- The service's errors, the notices, the notifications, the tray menu and
  the desktop package's texts come from resources (no visible change but
  counts of one in the singular, e.g. "1 grant saved as JSON", "1 vault"
  after a pairing); the desktop components are constructed in the
  `desktop` scope.

## 0.1.66

- Settings (its search finds settings by their translated titles and words),
  Status, Import, Export and the vault dialogs read their texts from
  resources and check every button and field against the UI authorization
  (no visible change but counts of one in the singular: "1 vault, 1 item",
  "1 day ago").

## 0.1.65

- Keys, Pairing (with a paired host's settings), Sharing, the shared
  vaults, the share dialogs, the relays and the emergency sheet read their
  texts from resources and check every button and field against the UI
  authorization (no visible change; the all-full policy allows
  everything).

## 0.1.64

- The approval prompts, Clients, Grants, Alerts, Proposals and Health read
  their texts from resources and check every button and field against the
  UI authorization (no visible change; the all-full policy allows
  everything). Counts of one read in the singular ("1 of 1 grant",
  "Saved 1 record").

## 0.1.63

- The vault browser, the entry editor, the password generator, overlays,
  Environments, Conflicts and quick access read their texts from resources
  and check every button and field against the UI authorization (no
  visible change; the all-full policy allows everything). Counts of one
  read in the singular ("1 overlay", "1 entry, 1 field", "1 byte").

## 0.1.62

- The gate screens, the First run, the service choice and the main window
  read their texts from resources and check every button and field against
  the UI authorization (no visible change; the all-full policy allows
  everything). A few counts now read in the singular for one ("1 approval
  waiting", "1 key due", "1 attempt left").

## 0.1.61

- The look comes from a theme resource (no visible change): colours, text
  styles, radii and spacing are read from `tom_secrets_ui`'s theme file at
  start, and a theme overrides file (`~/.config/tsm/theme.json`,
  `%APPDATA%\tsm\theme.json`) changes any of them; the user guide's
  "Changing the look (advanced)" describes it.

## 0.1.60

- The app takes its texts and UI authorization from Tom Core's text
  resources (no visible change yet): `buildkit :tom-resources` assembles
  `assets/resources/tom_secrets_app_en.json` and `tom_secrets_app_auth.json`
  from tom_secrets_ui (scope `ui`) and tom_secrets_desktop (scope
  `desktop`), with `auth_policy.yaml`, which allows everything; the app
  installs both at start, under a root that rebuilds on a language change.

## 0.1.59

- The window at its minimum width (960 px) has nothing cut: the vault
  browser shows two panes below 900 px beside the rail (the entries, or
  "Groups" / "Filters" in their place, beside the editor), the top bar's
  search reads "Search" and the last fetch's time moves into the Refresh
  tooltip below a 1200 px window, the Environments header breaks into two
  lines, and the Clients grants keep their spacing.

## 0.1.58

- A save GitHub cannot take (no network, a refused token) is said in the
  editor ("Saved on this device; GitHub cannot be reached. It is written
  there when GitHub answers."), shown in a bar naming the vault and since
  when until the service writes it, counted in Status with the time of the
  save, and a message says when it was written.
- The Refresh button says why the last fetch failed ("GitHub cannot be
  reached", "GitHub refused the token") instead of "fetch failed".
- The check for changes while the app is open goes on while the desktop
  window is minimised, covered or closed to the menu bar, and the macOS app
  opts out of App Nap, which held up its reaction to another device's
  change by up to 99 s: a change made elsewhere shows within the check's
  interval (30 s), not at the service's 5-minute refresh.

## 0.1.57

- "Set this machine up again…" in Settings › This machine, and on the
  Unlock screen once the primary vault does not open with the keys held:
  the service stopped, the setup moved aside (`<data folder>.aside-<date>`,
  nothing deleted), this setup's keychain items removed, the First run
  next (pairing or the emergency sheet).

## 0.1.56

- The text of every screen and dialog can be selected and copied (mouse,
  long press on the phone, Cmd/Ctrl+C, the context menu); secrets never
  join a selection. Error messages have a Copy button, error notices a
  "Copy" action, and "Copy details" copies a paired device, a Status block,
  sections of Keys and Clients, an alert and the audit records shown.

## 0.1.55

- Every field where a secret is typed has a reveal button ("Show" /
  "Hide"), starting with the Pairing screen's master password: device
  changes, security profiles, a compromised device, the pairing tokens,
  Export, Import, the new vault and rotation dialogs, the First run, the
  PIN, the shares and relays, and on the phone its setup and Settings. It
  stays shown until pressed again and is masked again when the window loses
  the focus. Masked, the field takes a paste but gives nothing to copy or
  cut, as the entry editor's fields; the editable value cells of
  Environments, the overlay editor and Conflicts do the same.

## 0.1.54

- The vault browser's dividers drag: between the tree (or the filters) and
  the entries, and between the entries and the details. Each pane keeps a
  minimum, a double-click restores its width, the arrow keys move a focused
  divider, and the tree and list views remember their widths across
  restarts. The Environments key column drags the same way.

## 0.1.53

- Pairing shows each device this one approves for with its key file (a
  server) and its vaults as it last said over the approval link: offline
  with the cached copy's time and age in red, or "all 2 vaults current";
  with the link closed, as of when (tom_secrets_service 0.64.0,
  `hosts.state`).

## 0.1.52

- Pairing › a paired device › "Settings…" labels every setting in words
  ("Minutes between pulls of the GitHub vaults", "(b) when idle") instead
  of its dotted key, and a refused value names the setting by its label.
  The "applies at the next unlock" notices name settings the same way
  (tom_secrets_client 0.2.57).

## 0.1.51

- At the window's minimum size (960 x 600) the navigation rail scrolls and
  every destination opens its screen, and the Environments screen's
  toolbar no longer overflows: its key filter narrows.

## 0.1.50

- Taking over a running service asks for the master password once: a
  locked service is unlocked with the same entry. The password is not kept
  after the step; an unlock that needs more (a repository key, a GitHub
  token) leaves the Unlock screen to ask.

## 0.1.49

- The approval prompt says which machine asks: a request of another
  machine is titled "bigbeast asks for telegram.bot_token". A `tsm` request
  that can be approved only once (`ssh host tsm get …`, whose caller cannot
  be read) says why and what allows a lasting answer; `tsm get` shows the
  chain that called it, and Clients › Grants shows each `tsm get` and `tsm
  run` grant by its chain.
- A request waits 3 minutes for an answer by default (was 60 seconds).
- A lasting answer for a paired server reaches it before its key file is
  written, so a request answered late in its wait no longer times out
  there (tom_secrets_service 0.63.1).

## 0.1.48

- A group created or renamed to an overlay name (`@host:…`) no longer
  vanishes without a word: a notice says it is an overlay group whose
  entries are edited in an entry's overlay editor, with "Show overlay
  groups". That switch (a vault's menu, the list view's filters) shows the
  overlay groups in the tree, to rename or delete them.
- The vault browser's name dialogs (New group, Rename, New entry) no longer
  trip an assertion while they close.

## 0.1.47

- The overlay editor's close button is in the dialog's top right corner,
  as in the app's other dialogs; the field picker moved to the row below
  the title.

## 0.1.46

- The screens breathe: one spacing scale (4, 8, 12, 16, 24) everywhere,
  form sections with even rows, no controls closer than 8 px, no cut field
  labels or helper texts (long labels shortened, helpers wrap), the rail
  scrolls on a short window, the top bar's switches show their icons alone
  below 1500 px so the search keeps its room, and the entry editor puts the
  type under the title on a narrow pane. Checked on every screen, dialog
  and gate at 1280 x 800 and 1920 x 1080 and on the phone and tablet.

## 0.1.45

- Touch ID after switching the service: a service taken over is used over
  a connection attached with the app's new key, so a saved Touch ID unlock,
  the PIN and the biometric after a lock work at once; an unlock kept for
  another service is not offered, and the Unlock screen says Touch ID works
  again after one unlock with the master password. No error about a bundle.

## 0.1.44

- Settings can be searched: on Settings the top bar's field reads "Search
  settings" (Cmd/Ctrl+F); typing keeps only the matching settings, tinted,
  with the matches listed above them; Enter or a match goes to the setting
  and focuses it; Esc clears; no match offers searching the user guide.
  The phone's Settings has a search field of its own.

## 0.1.43

- Every screen before the vaults are open (Take over the service, the
  Unlock and PIN screens, the service not running or not starting, "Is this
  your secrets service?", "The service's identity changed") has a way back:
  "Use another service…" shows the service choice again, sending the
  service found nothing more; "Use the app's own service" starts it at once
  and, when the remembered choice led there, stops remembering it (ticked,
  can be unticked). No restart needed.

## 0.1.42

- A masked password field takes a paste again (Cmd/Ctrl+V, its context
  menu, the phone's long-press menu) and stays masked; its menu offers
  Paste and Select all only, and copy and cut stay off while it is masked,
  so a value leaves only through Copy, whose clipboard is cleared.

## 0.1.41

- Settings has no Save to press: every setting applies as it is changed
  (the device settings too; a quick run of + and − clicks written once,
  text when you press Enter or leave the field), the message says what
  changed and whether it is in effect, with Undo; a refused change puts the
  screen back. The hotkeys' Set and the ssh hosts' Apply are gone; only the
  shared configuration keeps its button, beside "Saved" or "Not saved".

## 0.1.40

- A new passkey whose site no vault holds is never put into the first vault
  silently: the browser's "Save a passkey for …?" prompt lists the vaults
  and waits for the choice, a passkey Password AutoFill made waits on the
  Proposals screen ("Choose its vault…"), with one vault it goes there;
  Settings › Password AutoFill says the rule (core 0.2.78, service 0.63.0).

## 0.1.39

- When this device lost the primary's repository key, the Unlock screen
  says so and asks for the repository key (or recovery key) from the
  emergency sheet, which the service keeps for the next unlock; a refused
  password where the device holds no key file says the key file may be
  missing (service 0.62.8).
- On Windows and Linux the app's OS keychain is the user's own only for
  the user's own data directory (`TSM_DATA_DIR` elsewhere: a name of its
  own).

## 0.1.38

- When GitHub refuses the device's token for the primary vault at the
  unlock, the Unlock screen offers "Enter a new GitHub token…": the token
  is checked by the service and kept in the keychain, and the unlock goes
  on with the master password still typed (service 0.62.7).

## 0.1.37

- An approval prompt closes only itself: when the service's
  `approval_closed` reached the dialog while it was still closing after
  the answer, it was popped a second time and took the main window with
  it, which stayed black until the app was restarted.
- A prompt brings the open window in front of the app you are in (on macOS
  the app is activated over it; the Dock icon bounces if macOS keeps the
  other app in front). A window closed to the tray stays closed; its
  notification opens it.
- The overlay editor has a row for every paired device of the primary, so
  an overlay for another host (`@host:bigbeast`) can be created there.
- The First run says why the setup failed (a keychain write refused, a
  service that did not start) instead of spinning on.

## 0.1.36

- "Leave the demo vault" (the demo banner, Settings › This machine): the
  service stops, the demo setup moves aside (`<data folder>.demo-<date>`,
  nothing deleted, the app's preferences kept), the service's keychain
  items of it go, and the First run opens again.
- A launch of another build (another path or version: an old development
  build still a login item) no longer hands over to the running one: it
  says "Another copy of Tom Secrets Manager is running: `<path>, <version>`.
  Quit it?" with "Quit it and start this one" and "Keep it running". The
  same build started again still brings the window to the front.
- At the start, the login items of the product's other builds (on macOS
  also those of the bundle id before the rename) are offered for removal;
  `--remove-login-item` removes this build's own login item and ends.
- `tomSecretsAppVersion` (`lib/src/app_version.dart`, the pubspec's version,
  checked by `test/app_version_test.dart`).

## 0.1.35

- Refresh: a button in the top bar and Cmd+R (Ctrl+R on Windows and
  Linux) fetch every vault now, with the time of the last fetch beside it;
  while the window is open the app also checks for changes every 30 seconds
  (Settings › "While this app is open, check for changes every").
- An entry saved or added shows at once; "Saving…" with a spinner stays in
  the top bar while its commit goes to GitHub (a few seconds).

## 0.1.34

- The app icon: the Tom bear of enterprise-flutter.dev with TSM written
  bottom to top (`design/tsm-icon.svg`, rendered by `tom_secrets_build`'s
  `tool/app_icons.py`), on macOS and Windows; Flutter's placeholder is gone.

## 0.1.33

- The bundle ids are the ones registered for the team 76GL2352WM: the macOS
  app `de.kyaw.tomSecretsApp`, its AutoFill provider and Safari extension
  `de.kyaw.tomSecretsApp.autofill` and `.safari`, the iOS app
  `de.kyaw.tomSecretsApp.mobile`; the App Group of a team-signed build is
  `group.de.kyaw.tomSecretsApp` (`Autofill.xcconfig`). `tom_secrets_client`
  ^0.2.53 admits the renamed Safari extension.

## 0.1.32

- The injection variables a device allows ("Programs may be started
  with") are let through only for the secrets of development vaults on a
  development device; on a `production` device they are ignored and
  status names them (protocol.md decision 83). The app carries
  `tom_secrets_service` 0.62.0.

## 0.1.31

- System secrets have a maximum age (365 days unless their vault or entry
  says otherwise, a device setting shortening it): listed in Health and
  Keys from 30 days before it, with a notification once a week.
- An approval for a program a systemd unit started (Linux) holds only in
  that unit unless unticked.
- The Pairing screen shows what a server lacked at its last unlock (memory
  lock, unencrypted swap, on a development profile core dumps and
  attaching).
- tom_secrets_core 0.2.73, tom_secrets_client 0.2.52, tom_secrets_service
  0.61.0.

## 0.1.30

- Alerts on unusual use (protocol.md 7.8), computed here from the audit
  the paired devices ship: a secret served to a program for the first
  time under a grant (grouped per device and minute), unusually many
  secrets read, a program refused 5 times in 10 minutes; development
  secrets on a development profile quieter. Each is a notification and an
  entry in Clients › Alerts with the audit records behind it and "Revoke
  this grant", "This device was compromised…" and "Expected" (which
  raises the program's baseline for 7 days); the state is shared with
  `tsm alerts` in `alerts.json` beside the pins. Settings › This machine
  › "Alerts on unusual use" makes the rules stricter.
- On client 0.2.51, core 0.2.72 and service 0.60.1.

## 0.1.29

- "This device was compromised…" (protocol.md 6.13) on a device's line of
  the Pairing screen: what it does, "Rotate the vault keys" and "Mark the
  served secrets for rotation" (both ticked), the master password typed
  again; the device revoked at once with its grants, links and waiting
  requests, then the report (served, reachable, whether the served list may
  be incomplete, what was done), copied or saved as Markdown, also when it
  follows another device's approval. The row says "declared compromised".
- On core 0.2.71 and service 0.60.0; the guided rotation's prepare is
  core's `tomSecretsPrepareGuidedRotation`.

## 0.1.28

- The audit of other devices (protocol.md 7.7): Clients › Audit log
  chooses "This device" or a host this device approves for, whose shipped
  records it shows with how far they are held and signed, "Verify the audit
  of …" and "Export as JSON"; a host whose audit is behind, changed or
  unsigned shows red on the Pairing screen with the reason, and an
  `audit_alert` is a notification. The app's own audit-line class is
  `TomSecretsAuditLine` (core's `TomSecretsAuditEntry` is the chain's).

## 0.1.27

- Derived credentials (protocol.md 5.2): the entry editor's "Derive
  short-lived credentials" makes an API token an AWS source (role ARN,
  external id, lifetime, STS region) or a GitHub App source (App id,
  installation id, the App's private key from a file, repositories and
  permissions), a login names the source its password comes from, and
  "Test" has the service make one credential (`derive.test`) and says how
  long it holds or why it failed, never the credential.

## 0.1.26

- Device security profiles (protocol.md 6.12): Pairing › a device ›
  "Security profile…" sets `production`, `dev-server` or `dev-workstation`
  (a development profile with the master password typed again); a device
  on a development profile shows a coloured badge; the approval prompt
  names the asking device's profile; a profile change brings the
  notification "Security profile changed". Apps on core 0.2.68, client
  0.2.49, service 0.57.0; the guide.

## 0.1.25

- A per-device vault the app writes gives a server in server mode a slot
  only when the server serves it (`vaultKeys`' scoped devices); the phone
  does the same. Apps on core 0.2.67, service 0.56.0.

## 0.1.24

- A server paired before server mode is moved into it from the Pairing
  screen: "Make it a server…" on its line writes its key file with the
  vaults ticked and moves its grants there (`host.serverMode`); its line
  then says it held the primary's keys and offers "Rotate the primary's
  keys…" until the primary is re-keyed. A device line's actions sit under
  its text, so any number fits. Apps on core 0.2.66, service 0.55.0; the
  guide.

## 0.1.23

- A server's key file stays current: the vaults' new keys of a rotation
  (at once or guided), a renewed token kept in the vaults and a re-keyed
  shared vault reach the servers that serve the vault; a guided rotation
  no longer waits for a server once its key file holds the new key;
  revoking a server deletes its key file. Apps on core 0.2.65, service
  0.54.0; the guide.

## 0.1.22

- Pairing a server (protocol.md 9.8): when a server proves the code, the
  Pairing screen says "This is a server", offers every vault but the
  primary, sends a server's bundle (its key file's location, no vault),
  keeps it as a server and writes its key file with the vaults ticked.
  Apps on core 0.2.64, client 0.2.48, service 0.53.0.

## 0.1.21

- A server in server mode on the Pairing screen: its line names the vaults
  its key file gives it ("server mode, serves: …") and **Change…** chooses
  them (`host.keys.set`); its grants on the Grants screen are read from its
  key file. Apps on core 0.2.63, client 0.2.47, service 0.52.0.

## 0.1.20

- Grant maintenance: Clients › Grants (in place of the Allow list) finds
  grants by device, label, address range, kind, decision, store, program,
  use, end and pin (chips) and a search, groups them by program, device,
  kind or store, and revokes several at once after a confirmation naming
  them, turns them into "confirm each use", renews or shortens them, or
  exports them as JSON. A reminder names the grants unused for six months
  with Review. Pairing: a device's Grants and Labels…, its addresses and
  labels on its line. Service 0.50.0, core 0.2.61, client 0.2.46.

## 0.1.19

- Development vaults: the New vault dialog's kind "Development: relaxed
  checks" with the checks relaxed for its secrets (injection variables and
  the folder pin by default; no pin by default, the `tsm run` command
  pin, the prompts' limits and wait, "Always for this folder"
  preselected), changed later with the vault's "Development checks…". The
  prompt names the relaxed checks and starts from them. Service 0.49.0,
  core 0.2.60.

## 0.1.18

- Remote pairing's words dialog offers "Not the same" beside "The same":
  words that differ forget the service at once, which revokes this device
  there. The user guide says what "Always in this browser" with "All
  logins" gives a browser.

## 0.1.17

- A device key set by hand shows its id to compare with the device's
  Status › Device key: in "Set its device key…" as it is pasted, in the
  master password's dialog, and in the prompt on the device that approves
  it, which cannot approve a key it cannot read. The prompt says "device
  key" like the rest of the app. The service audits the change with the
  id (service 0.48.1).

## 0.1.16

- Signed shares: a share is signed with the sender's member signing key
  (made from the member key) and the receiving app checks it against the
  signing key it recorded for the member it names. Refused when signed by
  another key or not verifying; said when not signed (a QR code) or
  unchecked. The member key's text, file and QR code name the signing key,
  and the fingerprint compared covers it; a member added from a bare key
  is marked and takes the signing key from their key file later.
  Shares written by this version are read by this version on.

## 0.1.15

- Hardening (tsm_vuln6):
  - every vault's key derivation is checked when it opens (Argon2id, at
    least 19 MiB and 2 passes, at most 1 GiB and 32 passes);
  - "Always, confirm each use" in the approval prompt, and helpers' grants
    held to the tool as its launcher started it;
  - the one-instance channel proves a token only the user's data
    directory holds;
  - a login is offered only on its own port;
  - a share's reserved fields are imported under "(imported) …";
  - a 1PUX export that unpacks to more than 256 MiB is refused.

## 0.1.14

- Pairing through a relay shows a longer code: three words, and on a relay
  server a join ticket after the number (`7kqfm-guitar-orbit-maple`), so a
  stranger who reaches the relay neither takes the pairing nor guesses it.
  Shares read from a relay server's mailbox send each proof only to the
  relay that made it, once (tsm_vuln5). Needs `tom_secrets_relay` 0.4.0.

## 0.1.13

- Auto-type types only into the window it matched, checked before every
  key; the quick-access popup names the program. Password AutoFill's
  copy is deleted at the lock. Android Autofill fills web logins only
  for the allow-listed browsers and the focused frame, and app logins
  only for Digital Asset Links-verified apps (tsm_vuln4).

## 0.1.12

- macOS: the app keeps its admin keys and its remote-admin link key in its
  own keychain item (`tsm.keys.app`), which only the app reads without a
  prompt; the items an older version kept with the `security` command line
  move into it once. The First run hands the secrets it makes (key files,
  repository keys, the container key, GitHub tokens, the slot key) to the
  service (`keychain.take`) and keeps none of them (tsm_vuln3).

## 0.1.11

- Only the published browser extensions are served (tsm_vuln3): an
  unpacked extension, the development build included, is refused by the
  release's browser host and service; a browser approval names the
  extension. A development build (`--dart-define=tsm.development=true`)
  offers to trust the development extension in Settings › Integrations ›
  Browsers.

## 0.1.10

- A service on another machine (protocol.md 6.9): "Pair with a service…"
  in the start-up question pairs this device with the code `tsm remote
  pair` printed there and shows the service's words; the paired services
  are offered by name and address, last used first, administered over the
  admin link; Forget revokes this device there. A remembered one that does
  not answer brings the question back with the reason.

## 0.1.9

- An older vault file put back (protocol.md 6.8): the vault and Status say
  so, a notification tells it, and "The older file…" keeps this machine's
  copy or takes the older file; a pairing hands the new device the
  versions this machine has seen.

## 0.1.8

- The app runs a service of its own by default, as its child process
  with no endpoint; the start-up question chooses it or this machine's
  running service, "Remember my choice" keeps the answer, Shift (Alt on
  Windows) or `--choose-service` asks again, Settings › This machine
  changes it.

## 0.1.7

- Pairing: a device with "no device key yet" gets "Set its device key…":
  its key pasted (from its Status › Device key or `tsm status
  --device-key`), approved like a revocation, then every vault with
  per-device keys written again with its slot. A row with a key shows its
  id.
- Status shows this device's key (Device key: its id, "Copy").

## 0.1.6

- `tom_secrets_core` 0.2.43: when you decline a device on the Pairing
  screen, the device is told it was declined (on Windows it heard only
  that the pairing closed).
- On Windows a copied password or other protected value stays out of the
  clipboard history (Win+V) and the cloud clipboard.
- The vault browser hides the app's own groups (`.tom-secrets`,
  `tsm.grants`, `tsm.sharing`) and each vault's `.tom-secrets` entry: the
  tree, the lists, the search and the places to move or import into leave
  them out. "Show the app's own groups" (a vault's menu, the list view's
  filters) shows them with a lock, read-only.

## 0.1.5

- Per-device keys: Keys › "Use per-device keys…" writes a vault with outer
  encryption with a slot for each of your devices and one for a new
  recovery key, printed once on the emergency sheet; "Back to the shared
  key…" writes it under its repository key again and cuts the history. A
  revoked device opens nothing written afterwards.
- Revoke on the Pairing screen needs another of your devices to approve it
  (a prompt on top there: "Approve" or "Refuse"), or the master password
  when there is no other; the row shows the revocation waiting and who
  approved it.
- The phone keeps its device key from the pairing and opens vaults with
  per-device keys.
- The release carries the service 0.31.0.

## 0.1.4

- A paired host's device settings from this desktop: Pairing › Paired
  devices › "Settings…" (for a host this device approves for) reads them
  over the approval link and writes what is changed; the host refuses what
  it cannot take with the reason (a store its primary does not list) and
  records the change in its audit log.
- The release carries `tsm` 0.2.20 (`tsm settings`) and the service
  0.30.0.

## 0.1.3

- A group (an imported category, for example) is deleted from its menu,
  "Delete…": the question says whether it is empty and how many entries it
  holds; its entries go to the recycle bin with it. The recycle bin's menu
  empties it for good.
- A vault is removed from its menu, "Remove the vault…": its file deleted
  from GitHub or the disk on request, then on request its repository's
  history cut so no commit keeps it; its keys kept in the primary for
  adding it again, or forgotten (`tom_secrets_service` 0.29.0).
- "New vault…" also adds an existing vault: the vault files found beside
  your vaults and the vaults removed with their keys are listed, or its
  location is typed in.
- Quick unlock: a PIN undoes an idle or screen lock (at least 6
  characters; 5 wrong PINs, a restart, "Lock completely" or 7 days end it),
  and on the desktop Touch ID or Windows Hello does the same after the first
  unlock; "Remember the master password" warns (`tom_secrets_service`
  0.28.0).
- "Run the service on its own" in Settings installs the service for you,
  so it keeps running when the app quits, is ended or is updated
  (`tom_secrets_service` 0.27.2).
- The service keeps its identity key where the system keeps your other
  programs out: on macOS in a keychain item that trusts the service alone
  (an update asks once), on Windows protected with DPAPI; on a shared Linux
  server an administrator installs it for every user
  (`tom_secrets_service` 0.27.0).
- The app talks only to the secrets service whose identity key it pinned
  (when it started it, by pairing, or after you compared its words), and
  the master password of a claim is encrypted to that service. A service
  it has not met shows its identity words to compare; a service whose key
  changed is refused. Status and the Pairing screen's device list show the
  words (`tom_secrets_service` 0.26.0, `tom_secrets_client` 0.2.25).

## 0.1.2

- Imported fields keep their own labels (`tom_secrets_core` 0.2.28): no
  section prefix such as "Weitere Details · ".
- Attachments are shown in the app, from memory only: pictures (PNG, JPEG,
  GIF, WebP, BMP) in a viewer, text files (`.txt`, `.csv`, `.md`, keys,
  `.ovpn` profiles, any UTF-8 text) as selectable text; Save as… stays for
  every file.

## 0.1.1

- Vaults of any size: a save over 64 KiB and a vault over 1 MiB cross the
  admin endpoint as chunks (`tom_secrets_client` 0.2.19,
  `tom_secrets_service` 0.25.6), so a large import no longer hangs; a
  failed save is reported at once.

## 0.1.0

- The AutoFill provider signs in with passkeys and makes them (macOS 14,
  `ProvidesPasskeys`); a new passkey waits in the pending file until the
  app saves it into a vault.
- Auto-type and quick access: the host gets the desktop keyboard and
  hotkeys (`tomSecretsDesktopKeyboard`, `tomSecretsDesktopHotkeys`).
- The desktop app: one instance per user, the tray, start at login hidden,
  the window kept out of screen capture, over `tom_secrets_ui` and
  `tom_secrets_desktop`.
