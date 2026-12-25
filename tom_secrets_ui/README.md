# tom_secrets_ui

> Part of the Tom Secrets Manager by Peter Nicolai Alexis Kyaw, BSD-3-Clause.

The screens and state of the Tom Secrets Manager's manager app, shared by the
desktop app and the mobile app.

## Overview

The package is the whole user interface of the manager app, without a
platform. A host (the desktop app, the mobile app) implements its ports in a
`TomSecretsHost` (the secrets service, the tray, the window, notifications,
screen capture, files, printing, the clipboard, pairing discovery) and runs
`TomSecretsApp` with it. `TomSecretsApp` holds a `TomSecretsServiceConnection`
to the user's secrets service and shows the screen its phase calls for: the
First run wizard on a machine that is not set up, the connection, claim and
unlock screens, then the main shell with its rail of screens.

The vaults are opened in the app's memory from the copy the service holds,
through `tom_secrets_core` (the only way to KDBX); every change is saved
through the service against the revision read. Nothing here decides a
platform, and nothing here reads or writes a vault file directly.

```text
 tom_secrets_app (composition root)
   |-- tom_secrets_desktop (ports on macOS, Windows, Linux)
   '-- tom_secrets_ui (this package)
         |-- TomSecretsApp -> screens (lib/src/screens/)
         |-- state: connection, session, models (lib/src/state/)
         '-- ports: TomSecretsHost (lib/src/ports/)
               |
               v
         the secrets service (admin connection, protocol)
```

## Getting it

The package is not published (`publish_to: none`); the apps of this
repository take it by path:

```yaml
dependencies:
  tom_secrets_ui:
    path: ../tom_secrets_ui
```

It needs Flutter 3.50 or later (Dart 3.14) and is built on
`package:material_ui`. Its own dependencies come from
pub.dev (see [Dependencies](#dependencies)).

## Quick start

A host builds a `TomSecretsHost` and runs the app. The smallest host has the
service only (the shape tests use):

```dart
import 'package:material_ui/material_ui.dart';
import 'package:tom_secrets_desktop/tom_secrets_desktop.dart';
import 'package:tom_secrets_ui/tom_secrets_ui.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final host = TomSecretsHost.headless(TomSecretsDesktopServiceHost());
  runApp(TomSecretsApp(host: host));
  // The window shows "Connecting", then the First run wizard on a machine
  // that is not set up, or the unlock screen.
}
```

The desktop app's `lib/main.dart` (in
[`tom_secrets_app`](../tom_secrets_app/)) is the full composition: every port
filled from `tom_secrets_desktop`, and the First run wizard's last step
offering the import and the pairing.

## What it holds

- `TomSecretsApp`: The root: the controllers provided to the widget tree, the
  screen the connection's phase calls for, the compact theme.
- `TomSecretsServiceConnection`: The admin connection: attaching, starting and
  claiming the service, unlock and lock, `status`, the event stream (`locked`,
  `unlocked`, `store_state`, `unlock_needed`, `approval_needed`, `key_expiry`,
  `proposal`), the proposed logins (`proposals`, `TomSecretsProposal`, in
  memory only, forgotten at the lock; `dropProposal`),
  a dropped connection; the waiting prompts (`prompts`,
  `TomSecretsApprovalPrompt`) and `approve` (a client token made by the app for
  an `always` that asked for one, protocol 7.4).
- `TomSecretsSession`: The vaults open in the app's memory: the copy the service
  holds of each store (`vaultKeys`, then `vaultFile`, protocol 6.4), opened with
  its keys through `tom_secrets_core`; the search index; the selection; the
  tree/list and vault-aware/uniform switches (kept per device); the resolution
  model (`resolution`); overlays created and edited; conflicts settled field by
  field; the vaults the primary lists that this machine does not serve
  (`unserved`), opened for editing only through the service (`openUnserved`:
  `vaultKeys` and `vaultFile` naming the vault) and saved like every other;
  edits saved through the service (`save` against the revision read), a change
  from elsewhere read again; key rotation by hand (`rotateKeys`: the new keys
  into the primary, each affected vault saved re-keyed, the GitHub history cut
  with `compact` retention 0; `pendingRotations` / `finishRotations` for a
  re-keyed save that failed; the state's rotation spec is
  `TomSecretsKeyChanges`); the guided rotations with a migration period
  (`startMemberKeyRotation` / `finishMemberKeyRotation`,
  `rotateSharedVaultKeys` / `finishSharedVaultRotation`, the running
  records `memberKeyRotation` and `sharedVaultRotation`; the own vaults'
  `prepareGuidedRotation` / `switchGuidedRotation` /
  `finishGuidedRotation` / `cancelGuidedRotation`, `guidedRotationOf`,
  `guidedRotationMissing`); a proposed login saved as a new login
  (`saveProposalAsNew` into one of `proposalVaults`) or written into the
  login of that site and user (`proposalMatches`, `applyProposal`: the old
  password to the history); everything dropped on `locked`.
- `TomSecretsAutofill`: Password AutoFill on macOS (part-os-integration,
  DP-50, DP-51) over the host's `TomSecretsAutofillPort`: after every
  unlock, edit and sync, while the provider is on in System Settings and
  in the app, the snapshot of the personal and shared vaults' logins
  (`tomSecretsAutofillDocument`: id, title, user name, password, the web
  URLs with host and registrable domain, the match rule, the TOTP) sealed
  with AES-256-GCM under a key made for each unlock
  (`TomSecretsAutofillSnapshot`; the key handed to the host for the
  keychain), and the QuickType identities (site and user name); off deletes
  the snapshot, its key and the identities; the lock keeps the snapshot.
  The snapshot carries the passkeys of those vaults
  (`tomSecretsAutofillPasskeyJson`) and their identities. Each sync first
  saves the passkeys the provider made into a vault
  (`TomSecretsSession.keepPasskey`), then clears them from the pending
  file (`TomSecretsAutofillPending`).
  Settings › Password AutoFill shows the provider's state, the way to
  System Settings, the switch and QuickType.
- `TomSecretsProposalsView`: The Proposals screen (BP-28, DP-43, DP-52): the
  logins the browser extension and git's credential helper proposed, each
  updating a login of that site and user, saved as a new login in a vault
  chosen, or dropped; a known password said so.
- `TomSecretsQuickAccess`, `TomSecretsQuickAccessDialog` and
  `TomSecretsAutoTyper` (part-app, part-password-manager, DP-41): the
  quick-access popup a global hotkey or the tray opens (Enter copies the
  password, Shift+Enter the user name, Alt+Enter types it into the window it
  was opened for), the global auto-type hotkey (the entry associated with
  the active window typed at once, several listed), the entry editor's
  Auto-type section (sequence, window associations, "Type into the window
  behind"), Settings › Auto-type and quick access (the state with Grant…,
  the hotkeys). The typer runs `tom_secrets_core`'s parsed sequence through
  the host's `TomSecretsKeyboard`, stopping when the window changes, on
  secure input and when the system refuses keys; hotkeys through
  `TomSecretsHotkeys` (`TomSecretsHost.keyboard`, `.hotkeys`, `.macOS`).
- `TomSecretsHealthView` and `TomSecretsHealth`: The Health screen
  (part-password-manager, DP-39, DP-179): weak (zxcvbn), reused, old (the
  age chosen, one year by default), expiring and breached passwords and
  short SSH keys of the open vaults, each opening its entry, a breached one
  excluded with "Exclude"; the breach check on by default over the Have I
  Been Pwned range API (`TomSecretsHost.breachCheck`, else the app's own):
  new and changed passwords at once, all of them once a week, each run on
  `TomSecretsHealth.runs`, which the host bridge shows as a notification
  with "Turn off breach check" (a host without notifications, the phone,
  shows them itself); the device keeps only the setting and, per login, the
  time of the password checked with its count.
- `TomSecretsFirstRunWizard`: Opened when the machine is not set up (no service
  runs and the data directory holds no `bootstrap.yaml`). Step 1: create a
  primary vault or open one, on this computer or in a GitHub repository (the
  token entered through `showTomTokenDialog` and the repository checked through
  `withTomTokenFlow`, its expiry as GitHub reports it or entered); the master
  password (`TomKeyFields` with the key file when opening). Step 2: the key file
  and the outer encryption (XChaCha20-Poly1305 or AES-256-GCM), each optional,
  with a copy saved where the user chooses, and the emergency sheet printed or
  saved as a PDF. Step 3: the machine's name, default environment, the files it
  serves, the lock mode, where the device settings' key is kept. Then
  `tom_secrets_core`'s `TomSecretsFirstRun` writes the setup, the service is
  started and unlocked with the master password, and step 4 offers the import
  and the pairing the host provides (`TomSecretsHost.firstRunActions`;
  `tomSecretsShowPairing` opens the Pairing screen). Instead of step 1, "Pair
  with another desktop" takes the address and code the other machine's Pairing
  screen shows, this machine's approval link (optional;
  `TomSecretsFirstRunModel.pairLink`, sent to the giver as its `linkAddress` and
  written as the device setting `approvalLink`) and this machine's name,
  receives the pairing (`tomSecretsReceivePairingForSetup`: fresh approval keys,
  nothing stored; with the address left empty the window is found on the LAN by
  the code's number, `tomSecretsFindPairingWindow`; with the relay the giving
  machine names, `TomSecretsFirstRunModel.pairRelay`, through that relay
  server, or through that GitHub repository with this machine's own token
  for it, `pairRelayToken`, after the address when one is typed,
  part-relay), shows what it gave and
  takes the master password; step 2 is left out, and the setup is
  `TomSecretsFirstRun.runPaired` (the keys and tokens in the keychain, the
  giving device recorded as approver and host in the trust material).
- **Unlock, claim, connection screens**: The master password and key file
  (`TomKeyFields`); "Unlock with Touch ID / Windows Hello" and "Remember the
  master password with …" where the host has an OS unlock
  (`TomSecretsOsUnlock`); a store with a password of its own opened on the vault
  browser (BP-8); the warning before a claim sends the master password (DP-16);
  starting a service that is not running; "This is not your secrets service"
  (`TomSecretsServiceUntrusted`, the phase `untrusted`) when what answers on
  the admin endpoint is not the user's service, with what is wrong and what
  to do and no password field (protocol.md 6.0); a service whose identity
  key is not pinned or differs from the pin, with its eight words to
  compare. After an unlock with the master password the PIN step offers a
  quick unlock (`TomSecretsPinStepScreen`): a PIN of at least 6 characters,
  or the biometric's token, undoes the next idle or screen lock; 5 wrong
  PINs, "Lock completely", a re-keyed primary, a restart and 7 days after
  the last unlock with the master password end it.
- `TomSecretsMainShell`: The rail (Vaults, Environments, Conflicts with the
  count of conflicted entries, Clients with the count of waiting approvals,
  Proposals with the count of proposed logins, Health, Keys with the count
  of keys due, Pairing, Sharing, Import, Settings, Status); a banner while
  a key is due (Snooze until its next reminder step, Open Keys); a new approval
  prompt shown on top at once, one at a time; the top bar (search over every
  vault, tree/list, vault-aware/uniform, the sync status of the GitHub vaults,
  the approvals and key-expiry badges, lock) and the keyboard shortcuts
  (Cmd/Ctrl+F search, +L lock, +N new entry, +1 tree, +2 list, +S save in the
  editor).
- `TomSecretsVaultBrowser`: The tree view (group tree, entry list, details) and
  the list view (vault, type and tag filters); overlay groups (`@host:…`) shown
  as the entry's overlays, not folders; multi-select move, tag, delete to the
  recycle bin; groups created, renamed and moved; an offline vault marked with
  its reason and age. The product's own groups (`.tom-secrets`, `tsm.grants`,
  `tsm.sharing`) and each vault's metadata entry are hidden; "Show the app's own
  groups" (a vault's menu, the list view's filters) shows them read-only, never
  as a place to move into. In the vault-aware view a system vault's entry shows
  its key, the dimensions it is bound in and which clients read it and when (the
  grants of every host), a personal or shared vault's entry its login, URL and
  TOTP; the uniform view shows each of them the entry has
  (`tomSecretsEntryDetails`).
- `TomSecretsEntryEditor`: Login, API token, secure note, SSH key, certificate
  and PGP key: title, user name, the password with the generator, URLs, TOTP
  with its countdown (an `otpauth://` URI, an `otpauth-migration://` export,
  a base32 or hex secret pasted; its QR code scanned with a camera, or on a
  desktop "Read a QR code…" from an image file, the clipboard's picture or
  the screen, `tomSecretsReadQr`, `TomSecretsHost.qrSources`), notes,
  custom fields (protected or not), tags, expiry, attachments (pictures and
  text files shown in the app from memory, `showTomSecretsAttachment`; any
  file saved or shared), "How clients name
  it" (the path reference and the `tsm.key`, checked for uniqueness in the
  vault), "Overlays…" opening the overlay editor, the history with Restore; for
  an SSH key its type, fingerprint and public key, a key generated (Ed25519, or
  RSA 4096) or taken from a file, whether the ssh-agent serves it and why not,
  and confirming each of its signatures; for a certificate or PGP key what it
  says (validity, key, fingerprint, expiry), one generated (ECDSA P-384, or
  RSA 4096) or taken from a file, and its public part copied
  (`TomSecretsCertificateSection`, `TomSecretsPgpKeySection`). Protected
  values are masked, revealed
  one at a time for 30 seconds and copied through the protected clipboard
  (cleared after 30 seconds). A vault served from the offline cache opens
  read-only; one the service holds in memory through an outage is edited,
  the change waiting in memory (`keepsUnwritten`).
- `TomSecretsResolutionModel`: The open vaults as the service's resolver sees
  them: the primary's configuration (the dimensions in priority order), every
  vault as a store; the dimension values a matrix has rows for (hosts from the
  grants, the devices and the bindings; every platform; the configured
  environments); what a request gets, step by step (the request's values, every
  candidate kept with its rank vector or dropped with the binding that drops it,
  the answer: the shared entry, an overlay, another file, none, ambiguous); the
  clients granted an entry.
- `TomSecretsOverlayEditor`: One entry and its overlays as a matrix: the shared
  entry, then per dimension one row per value with the value it gets (masked
  when protected) and where it comes from; a cell edited in place; a click on a
  row without an overlay of its own creates one
  (`@<dimension>:<value>/<groups>/<title>`, a copy of the shared entry) and
  edits it; an overlay removed with its menu; a row of a dimension the file is
  bound to edits the entry in that value's file. "Which value does … get?" takes
  qualifiers (`[env:prod,host:server1]`) and shows the resolution step by step;
  ambiguities in red.
- `TomSecretsEnvironmentsView`: The keys (`tsm.key`) across the environments'
  files side by side, one column per served file and per vault not served that
  is open for editing; the vaults the primary lists that this machine does not
  serve offered to open (the service reads each from its location with its
  listed keys and writes its saves there, protocol 6.4), the configured files
  the primary lists no keys for named; a cell edited in place and saved, an
  empty cell creating the entry.
- `TomSecretsConflictsView`: The entries with an unsettled conflict
  (`tsm.conflict`) and `TomMergeView` over their fields: the value the merge
  kept and the one it replaced (from the entry's history), masked when
  protected; keep one side or edit the result; confirming writes it, takes the
  field off the record (the last one clears it) and saves.
- `TomSecretsApprovalPromptDialog`: Which host asks, who asks there (executable
  or interpreter and script, arguments, folder, parent, as that host's service
  measured them), which secrets (references and resolved entries), and the
  answer: once, always, always for a folder, never (a helper's pick prompt lists
  the host's logins to pick one: this time, always this login, none); covering
  the reference, the store or everything; pinned to the program file or not;
  only when started by the same parent. An ssh-agent signature shows the key,
  the destination host (its `known_hosts` names) and the purpose, and a lasting
  answer may hold only for that host; a confirmation (a forwarded agent, a key
  or vault that asks) is answered for that signature only. **[C]** A browser
  prompt of passkeys names them so; a new passkey ("Save a passkey for …?")
  shows the site, the user and the page, and is saved once or not now.
  Closes itself when the prompt ends elsewhere; Later leaves it under
  Clients.
- `TomSecretsClientsView`: Approvals (the waiting prompts, answered from here),
  the allow list of every host (filtered by host, grouped by executable, script,
  folder, interpreter; last use, accepted or not, Revoke), pre-approving a
  client for any host (`grants.add`; an executable started by a parent; agent
  grants with their keys, hosts and forwarding), the approval code
  (`approval.issue`, and for a lasting answer the grant, its subject named as
  the waiting host shows it), the audit log (by time, host, client, reference,
  outcome; an SSH signature with its key and host).
- `TomSecretsSettingsView`: Each setting says whose it is. This machine
  (`settings.get` / `settings.set`): the files served, the default environment,
  the lock mode and its times, the approval timeout and the code's validity, the
  pull interval, the offline cache (off by default: the vaults are held in
  memory only), the reminder period, the approval link; command-line
  approvals (DP-19). Unlock: the quick unlock's PIN (set, change, remove,
  the attempts left) and the biometric after a lock. This app: screen
  capture (DP-33; Linux cannot exclude a window), start at login, stopping
  the service. Run the service on its own
  (`TomSecretsHost.serviceInstaller`): installed for this user and started
  at login, so it keeps running when the app quits, is ended or is
  updated. Shared: `tsm.config` in the primary vault, checked before it is
  saved. Integrations (with
  `TomSecretsHost.integrationPaths`): ssh using the agent and git's credential
  helper, switched on and off, their host patterns and problems; **[C]** AWS
  profiles (a profile and the reference of its key entry added, each removed)
  and Docker registries (added, removed, or every registry), with the
  kubectl exec stanza named; checked and repaired at every start
  (`tomSecretsCheckIntegrations`)
- `TomSecretsImportView`: The export (1Password 1PUX or CSV, Enpass JSON or CSV,
  Bitwarden JSON — a password-protected one opened with its password —, a
  browser's CSV; the format by extension, and by content where several fit
  (`tomSecretsGuessImportFormat`), chips to choose another), where each source
  vault goes (a vault and a group, so source vaults go to groups of one vault or
  to different vaults), archived items or not, the preview (`tomSecretsImport`
  dry run: counts per outcome, what the format loses, the largest attachments,
  every item), the import saved through the service (every vault read again when
  a save is refused), the report, and the offer to delete the export. Also
  opened by the First run wizard's last step (`tomSecretsShowImport`). A `.kdbx`
  file is imported with its master password or key file as a new group
  (`TomSecretsSession.importKdbxAsGroup`) or, a copy of the same vault, merged
  entry by entry (`importKdbxMerged`; another vault refused).
- `tomSecretsShowExportDialog` (a vault's or group's menu › Export…): KDBX
  under a new master password, CSV or Bitwarden JSON
  (`tomSecretsExport`), the plaintext warning before a CSV or JSON, what the
  format does not carry after; saved through `TomSecretsFiles.save`.
- `TomSecretsKeysView`: Every key with a date (`keys`), soonest first: the
  GitHub tokens, the vaults' key files and repository keys, the approver and
  approval-link key pairs; its use, date, time left, reminding or expired; a
  vault's keys get a due date (the primary's `tsm.keys-due`, else the vault's
  entry Expires in the primary); the DP-85 rotation ages and reminder starts
  (device settings); every vault the primary lists with Rotate…, a banner that
  finishes a rotation whose re-keyed save failed, Renew… on each GitHub token,
  and Rotate… on this device's own approver and approval-link key pairs
  (`keys.rotate`: both together, the result naming the hosts reached over the
  approval link and those that take the key change from the vault), the
  member key's row (Rotate… starts its rotation) and a shared vault's key row
  (Rotate… rotates it with a migration period); under "Rotate a vault's
  keys" each own vault's Guided rotation… (a new key file and/or repository
  key prepared beside the old one) and, while one runs, its step, the
  devices still without the new key and Switch / Cancel, then Finish /
  Finish now with the result and the emergency sheet; at the top
  "GitHub sign-in (this machine)" (`TomSecretsGitHubSignInSection`): the GitHub
  App named once, the device flow's code, signed in or a pasted token
  instead; for a `.tsmx` vault "Use per-device keys" (format 2: a slot per
  device and a recovery key, written on a new emergency sheet) or "Back to
  the shared key" (`tomSecretsShowDeviceKeysDialog`)
- `TomSecretsSharingView`: The Sharing screen (part-sharing, phase C; desktop
  only): the member key made into the primary vault's `tsm.sharing` group the
  first time the screen opens (`TomSecretsSession.createMemberKey`, a hybrid
  `age` v1.3 key), shown as its fingerprint, the `age1pq1…` text and a QR code,
  copied or saved as an `age` recipients file with the user's name; the members
  (`TomSecretsSession.members`, `addMember`, `markMemberChecked`,
  `removeMember`): a key pasted, opened from a file (several keys at once) or
  scanned, its fingerprint compared, a classical `age1…` key marked for exports
  only, a duplicate or the own key refused; and the shared vaults
  (`TomSecretsSharedVaultsSection`): a new shared vault for chosen members
  (`TomSecretsSession.createSharedVault`, a key file alone, the recipients file
  beside it), another person's vault opened by its location (`joinSharedVault`),
  per vault its mailbox relay (`TomSecretsSession.setVaultMailboxRelay`,
  `tsm.mailbox-relay` in the vault's metadata), the relay settings
  (`TomSecretsRelaysSection` over `TomSecretsRelaySettings`: the relays in order
  with their services, the default for pairing, a relay server's instance token
  kept in the keychain through the service, `tomSecretsKeepRelayToken` /
  `tomSecretsRelayTokensKept`), and per vault its members from the recipients
  file (`readSharedVault`), a member added (`addSharedVaultMember`) or removed
  (`removeSharedVaultMember`: new keys listed in the primary, the vault re-keyed
  with its recipients file in one commit) with the offer to rotate its entries
  (`markForRotation`: the tag `rotate`, expiring today); a vault another member
  re-keyed takes up its new keys at the next load (`refreshSharedVaultKeys`);
  the rotations with a migration period: the member key ("Rotate my member
  key…": a new key beside the old one, the recipients files written for both,
  Finish or Finish now dropping the old one) and a shared vault's key ("Rotate
  the vault's key…": new keys for the same members, the record in the vault,
  Finish compacting its history); the Shares section (`TomSecretsSharesSection`,
  single-entry exports): "Import a share…" and the packages of the user's inbox
  folders (`TomSecretsSession.inbox`, read at each load by `checkInbox`, which
  also deletes every package older than 30 days); a shared vault whose mailbox
  is a relay server is read on the relay instead (`TomSecretsServerRelay` list,
  fetch and delete with each member key's proof, the relay built by
  `TomSecretsHost.mailboxRelayFor`; the package's
  `TomSecretsInboxPackage.relay`). A store whose key changed on another device
  is served read-only from its old copy (`TomSecretsStoreState.keyChanged`).
- `TomSecretsGrantsView`, `TomSecretsStaleGrantsReminder`: grant
  maintenance (protocol.md 7.3). The grants of every host (Clients ›
  Grants) or of one device (Pairing › a device › Grants), selected by
  `TomSecretsGrantFilter` as chips and a search, grouped
  (`TomSecretsGrantGrouping`), several picked and revoked
  (`TomSecretsClientsApi.revokeMany`), turned into confirm or renewed or
  shortened (`updateGrants`), exported as JSON; the reminder of grants
  unused for six months (`tomSecretsStaleGrantFilter`) with Review. A
  device's labels (`setDeviceLabels`, `tomSecretsAskText`).
- `TomSecretsDevelopmentChecks`, `tomSecretsShowDevelopmentChecksDialog`,
  `tomSecretsDevelopmentLine`: the checks a development vault relaxes
  (`TomSecretsDevelopmentRelaxation`), switched in the New vault dialog and
  the vault's "Development checks…" (`TomSecretsSession.relaxationsOf`,
  `setDevelopmentRelaxations`), and the approval prompt's line for a
  request of development secrets (`TomSecretsApprovalPrompt.development`),
  whose answer starts from them (no pin, "Always for this folder").
- `tomSecretsShowShareDialog`, `tomSecretsShowImportShareDialog`:
  Single-entry exports (part-sharing, BP-34). Share (from the marked
  entries' bar and the entry editor, where the host `sendsShares`; a phone
  only receives): the entries written as one `age` package for chosen
  members' hybrid keys, under a passphrase, or for one classical key
  (`TomSecretsSession.writeShare`, signed with the member signing key),
  shown as armoured text to copy, a QR code (unsigned, said in the dialog:
  a signature does not fit one; `tomSecretsShareFitsQr`, level L), a
  `.tsmshare` file,
  or put into the inbox of a shared vault every recipient is a member of
  (`inboxVaultsFor`, `putIntoInbox`: `inbox.put`, or `relay.put` into the
  members' mailboxes on the vault's mailbox relay server, with the instance
  token the service keeps). Import a share: pasted,
  opened, scanned or from the inbox (`TomSecretsInboxPackage`), the
  passphrase asked when it has one (`readShare`), its sender said from its
  signature checked against the member's recorded signing key
  (`shareTrust`, `TomSecretsInboxPackage.trust`; a forged share's import
  refused, by the dialog and by `importShare`), its entries imported as new
  entries into a picked group (`importShare`, `tomSecretsPickGroup`), an
  inbox
  package deleted after (`acceptInboxPackage`) or declined
  (`declineInboxPackage`), on the relay for a relay's package.
- `TomSecretsPairingView`: The giving side of a pairing (part-sharing), over
  `TomSecretsPairingModel`: "Pair a device" opens a `TomSecretsPairingWindow` on
  this machine's LAN and VPN addresses (`tomSecretsPairingAddresses`, or the
  host's `pairingAddresses`) for five minutes and shows the code, the addresses
  and port, the window as a QR code for a phone to scan
  (`TomSecretsPairingInvitation`, drawn by `TomSecretsQrCode`; with a relay it
  names it), the window also waiting on the relay chosen above the button
  (part-relay: `TomSecretsPairingModel.pairingRelay`, a relay server or a
  magic-wormhole mailbox server (`TomSecretsWormholeRelay`) reached
  directly or a GitHub repository reached through the service's `relay.*`
  requests, by `tomSecretsAppRelay` and `TomSecretsAdminRelayFolder`; the
  code's number is the relay's nameplate; a
  relay that cannot host or fails is said, `relayProblem`), the countdown
  and that macOS and Windows Defender Firewall ask once whether the app may
  accept connections; with the host's `pairingDiscovery` it announces the window
  on the LAN as `_tsm-pair._tcp` with the code's number and addresses, until the
  window closes. Once the other device proved the code: its name, the vaults the
  primary lists (the primary included or not) each with its key file and
  repository key from `vaultKeys`, the shared configuration, a GitHub token
  pasted for that device per repository (never this machine's own); Confirm
  sends the bundle with this device's public keys (`pair.identity`), Decline
  sends nothing. Then `pair.record` (the device as a host with its link key and
  address, as an approver when it sent an approver key, the key ids handed over)
  and the result; a wrong code, a window closed without a device and a decline
  each get their message. The paired devices (`pair.list`): name, platform,
  paired date, the key ids received, the key-pair dates, revoked or not, and
  Revoke (`device.change`: approved by another trusted device, which shows
  it as a prompt on top, or by the master password where there is none; the
  confirmation naming the keys to rotate); a device's settings read and
  changed over its approval link (`tomSecretsHostSettingsDialog`,
  `link.settings.get` / `link.settings.set`). Leaving
  the screen or locking the app closes the window.
- `TomSecretsReminders`: The keys the service reports due, the snooze per key
  until its next step, the once-a-day notification.
- `TomSecretsEmergencySheet`: The emergency sheet of a primary vault (BP-37):
  every vault it lists with its locator, repository, format (`.kdbx` or
  `.kdbx.tsmx`) and outer cipher; a blank line for the master password; every
  key file and repository key once, with its key id (the `.keyx` Hash, the
  repository key's id) and a QR code holding the `.keyx` file's text or the key
  in base64; for a vault with per-device keys (`.tsmx` format 2) its
  recovery key, whose secret only the sheet holds. It is made from locators
  and keys only, never from a password;
  `toPdf` renders it to an A4 PDF (`pdf`). `TomSecretsSession.emergencySheet`
  makes it as the keys are now, `TomSecretsFirstRunModel.emergencySheet` for the
  primary being created.
- `TomSecretsSaveProgressLine`: How far a large save has been sent
  (`TomSecretsSession.saveProgress`, from 1 MiB on: the bytes the admin
  connection has written, then "the service is writing"), below the Import
  screen's "Import" and the entry editor's "Save". A save the service wrote
  as it was sent reads nothing back (`ok`'s `revision`, protocol.md 6.4).
- `TomSecretsEmergencySheetOffer`: "Print the emergency sheet…" (the host's
  `TomSecretsPrinter`) and "Save it as a PDF…" (`TomSecretsFiles.save`), in the
  First run wizard's protection step and the rotation's result.
- `tomSecretsShowRenewTokenDialog`: Renewing a vault repository's GitHub token
  (part-key-rotation §3): GitHub's new-token page opened filled in
  (`tomSecretsNewTokenUrl`: name, description, owner, expiry, Contents read and
  write and Metadata read, within GitHub's template limits; the repository is
  selected by hand, GitHub cannot preselect it), the pasted token sent to the
  service (`token.set`, which checks it and keeps it where the old one was), the
  result with its expiry, and GitHub's token list to delete the old one.
- `tomSecretsShowNewVaultDialog`: Creating a further vault beside the primary
  (`TomSecretsSession.createVault`, the service's `vault.create`), from the
  vault browser ("New vault…" under the vaults), the Environments screen (its
  header, and a configured file the primary lists no keys for, created as a
  system vault in its environment) and the Import screen ("Into a new vault…"):
  the name, the kind (personal or system) and a system vault's environment (its
  file binding `env=<environment>`; none: every environment), the place
  (`TomSecretsNewVaultPlace`: beside the primary, another GitHub repository with
  its token, a file; `tomSecretsNewVaultLocation`), the master password given or
  generated and kept in the primary, the key file (`TomSecretsNewKeyFile`: none,
  the primary's, a new one), the outer encryption under a new repository key or
  one the repository uses (`repositoryKeysAt`) with its cipher; then copies of
  the new key file and repository key and the new emergency sheet.
- `tomSecretsShowRotateDialog`: Rotating a vault's keys by hand
  (part-key-rotation): a new master password (typed or generated), the key file
  kept, replaced or added, or removed, and for a `.tsmx` vault a new repository
  key (every vault of the repository under the same key re-encrypted with one
  slot for it) and the outer cipher (XChaCha20-Poly1305, AES-256-GCM); the outer
  encryption added (under a new repository key or the key the repository's other
  vaults use) or removed, which moves the vault to `.kdbx.tsmx` or `.kdbx`
  through the service (`vault.move`) and cuts the repository's history; for the
  primary, the note that other devices get its new key file, repository key or
  place by pairing or by hand; then what was written, the history cut, copies of
  the new key file and repository key to save with the recovery codes, and the
  new emergency sheet. `TomSecretsSession.moveOuter` and `repositoryKeysFor`
  carry out the move.
- `tomSecretsShowRewrittenQuestion`: The force-push question: a vault whose
  branch on GitHub was rewritten without a compaction (the service refused the
  save and reports `rewritten`; its header and the Status screen say so) — take
  the file on GitHub (the refused change dropped) or merge this copy over it,
  sent as `history.resolve`; the vault is read again.
- `TomSecretsOsUnlock`: The OS unlock (part-os-unlock): the primary's composite
  key and repository key (from `vaultKeys`, never the password) kept in the
  host's gated store (`TomSecretsHost.osUnlock`, `tom_core_storage`'s
  `TomGatedSecretStore`) as a session item in lock mode (c) or a saved one when
  the user opts in (BP-37); the service unlocked with it (`unlock {vault,
  bundle}`); a re-keyed vault, a changed enrolment or a session item of an older
  service start forgotten; "Lock completely" and a service stop forget the
  session.
- `TomSecretsHostBridge`: The tray icon and menu (with "Lock completely" while a
  session unlock is kept), the screen lock locking the service in lock mode (c)
  and sleep with `lockOnSleep` (`TomSecretsHost.sessionEvents`), the
  notifications for an unlock request and an approval prompt while the window is
  closed (DP-31; a click opens the window, where the prompt waits), the key
  reminder once a day while a key is due and the app runs, keeping the window
  out of screen capture (on by default, DP-33), start at login switched on at
  the first start (DP-30).
- `TomSecretsStatusView`: The service, its stores with state, source and last
  fetch, the approval links with their state and way (**[C]** through a
  relay server; `tomSecretsLinkStateText`), the hardening achieved.

## Ports

`TomSecretsHost` carries what the host provides: the service host
(`TomSecretsServiceHost`: attach, start, claim, the first run), the tray, the
window, notifications, the login item, the capture guard, the device's
preferences, the key-file picker, the file dialogs, the print path
(`TomSecretsPrinter`), opening a web page (`openUrl`), the pairing window's
addresses (`pairingAddresses`; `pairingAllowsLoopback` for tests), mDNS for
pairing on the LAN (`pairingDiscovery`, `TomSecretsPairingDiscovery`: advertise
an open window, browse for one; `TomSecretsBonsoirPairingDiscovery` over
`bonsoir` for both apps), the camera's QR reader (`scanner`,
`TomSecretsCodeScanner`: the entry editor's "Scan a QR code" for a TOTP secret,
the mobile app's pairing code), the desktop's QR sources (`qrSources`,
`TomSecretsQrSources`: the clipboard's picture and a capture of the screen), the
service install (`serviceInstaller`), the clipboard, whether an attachment's
save is a share (`attachmentsShare`), what stands below the unlock form
(`unlockFooter`), the unlocked screen in place of the main shell (`shell`),
system vaults read-only (`systemVaultsReadOnly`), the clipboard timeout
(`clipboardClearAfter`) and what the First run wizard's last step offers.
`tom_secrets_desktop` implements them on macOS, Windows and Linux,
`tom_secrets_mobile` on iOS and Android; a test uses fakes.

## Configuration

The package has no configuration of its own. What it keeps per device goes
through the host's preferences port (`TomSecretsPreferences`): the tree/list
and vault-aware/uniform switches, screen capture, start at login, the key
reminders' snoozes. The machine's settings are the service's
(`settings.get` / `settings.set`), the shared configuration is `tsm.config` in
the primary vault; the Settings screen edits both.

## Texts and authorization

Every screen takes its texts from Tom Core's text resources and checks its
elements against the UI authorization (the workspace guidelines `i18n.md`
and `ui_authorization.md`). The API is summarised in
`doc/api/api_summary_resources.md`.

- **Where they live:** the package's English texts are in
  `lib/resources/tom_secrets_ui_en.json`, its protectable elements in
  `lib/resources/tom_secrets_ui_auth.json`, the theme in
  `lib/resources/theme/tom_secrets_ui_theme.json` (below). The two
  resource files are a nested map under the package name: a section
  (`common`, a screen, a dialog), then the element, then its keys. Code
  names an element by its id relative to the package
  (`common.cancelButton`), never by its English text. A section's name
  never ends in a type suffix (`entry`, not `entryEditor`), so it is never
  read as an element.
- **Adding one:** give the widget the `tom_flutter_ui` component with a
  `tomId` (`TomTextButton(tomId: 'common.cancelButton', ...)`), and add the
  element to the texts file in the order of the screen, with the keys its
  type suffix asks for (`label` for a `Button`, `tooltip` for an
  `IconButton`, ...). A wrapper that reads no text (`TomSegmentedButton`,
  `TomCheckbox`, `TomSwitch`, `TomDialog`) needs no text entry. An element
  the user acts on (a button, a field, a select, a dialog, a tile, a chip,
  a section) is also declared in the authorization file, with a tag when it
  edits, deletes, exports, shows a secret or administers. Text used in
  several places goes into `common` once.
- **Texts outside widgets** (i18n.md § 5) are `TomSecretsTextRef`s
  (`lib/src/state/text_ref.dart`), made with `tomSecretsRef('<id>', params:
  {...})`: a `Message` element and its parameters, rendered with
  `tomSecretsText` where they are shown; a parameter that is a reference
  itself is rendered too, and a runtime text shown as it came (a message
  of the service or another package) is a literal (`tomSecretsLiteral`).
  So are the service's errors (`tomSecretsDescribeAdminError`,
  `adminErrors.*`), the session's refusals (`*.refusals.*`) and every text
  the state layer builds. Notices are resolved when they are shown, with a
  `TomTexts` of the screen's scope; the notifications and the tray menu
  with the `TomTexts` the app hands the host bridge, which checks the tray
  items' and the notification action's grades. The apps' own code renders
  a reference under the package's mount with `tomSecretsUiText`.
- **Ids answered for data** (a `switch` over an entry type, a setting key,
  a section) are wrapped in `tomSecretsId('<id>')`, so the coverage check
  finds them: `tomSecretsTypeNameId`, `tomSecretsHostSettingFieldId`,
  `tomSecretsSettingsSectionTitleId`, ...
- **The settings search index** is a list of references
  (`tomSecretsDesktopSettingsIndex`, `TomSecretsSettingRef`): each
  setting's title and search words are the elements
  `settingsIndex.<id>TitleMessage` and `settingsIndex.<id>KeywordsMessage`
  (the words comma-separated), each section's name
  `settingsIndex.sections.*`, resolved under the shell's scope
  (`tomSecretsDesktopSettingsEntries`, `tomSecretsResolveSettings`, which
  the phone shares), so the search finds settings in the shown language.
- **A screen's root** extends `TomStatelessWidget` or `TomStatefulWidget` and
  builds in `buildContent`, so the widgets it constructs read under its
  scope; a builder closure (a `LayoutBuilder`, a dialog's builder) captures
  the scope (`ScopeCapture`, `TomDialogs.showDialog`).
- **Buttons, menu items and shortcuts** run through `TomSecretsActions`
  (`lib/src/widgets/actions.dart`): `actions.trigger('<the element's id>',
  run)` registers a Tom action at the element's path, so its grade is checked
  when it is shown and again when it runs; rows of one list share an id,
  and each row runs its own callback. A plain Flutter widget no Tom
  component replaces (a text field without a label) is graded with
  `tomSecretsGraded('<id>', context, ...)`.
- **The apps** mount the package under the scope `ui`
  (`tomSecretsUiScope`), and the Tom UI modules whose components it
  constructs in their own scope (`tomSecretsInPackageScope`: the key fields,
  the merge view, the sync indicator) under their package names,
  `tom_credentials_ui` and `tom_sync_ui`; the modules ship English, which
  fills the other languages. Each app assembles its own files from the packages
  it mounts (`buildkit :tom-resources`, its `buildkit.yaml`) and installs
  them at start (`tomSecretsInstallAppResources`,
  `TomSecretsAppResourcesRoot`). Its `auth_policy.yaml` grants every
  element `full`; it is the place to narrow a role.
- **Tests** run with the package's English texts installed
  (`test/flutter_test_config.dart`, `test/support/texts.dart`) and construct
  the widgets in the scope `tom_secrets_ui` (`inPackage` in
  `test/support/scope.dart`; `inScopePath('a.b', ...)` for another mount).
  `test/support/auth.dart`'s `installPolicy` puts a narrowing policy over the
  package's own declarations, as an application would;
  `test/viewer_policy_test.dart` walks every screen as a `viewer`
  (`destructive: none`, `admin: read`). The coverage checks
  (`test/i18n_coverage_test.dart`, `test/auth_coverage_test.dart`, with
  `tom_resource_testing`; the carriers in `test/support/coverage_carriers.dart`)
  hold the code and the two files to each other: every id used exists,
  every entry and declaration is used, every element has its keys and
  parameters, and no user-visible literal is left in `lib/` beyond the
  allowances, each with its reason (i18n.md § 9: product, platform, key and
  font names, format markers, data written into vaults, developer text).

## The theme

Every colour, text style, radius and spacing of the screens comes from the
theme resource `lib/resources/theme/tom_secrets_ui_theme.json` (an asset of this
package), read through `tom_flutter_ui`'s `TomThemeResources`.

- **Its layout:** a section per brightness (`light`, `dark`, each with
  `colorScheme.seed`) and `shared`: the text roles (`textTheme`), the
  `monospace` style, the spacing scale (`spacing`, read by
  `TomSecretsSpacing`), the radii, the list tile, input, card, icon and chip
  sizes, the vault palette, the entry types' colours, the status colours and
  the read-only and disabled looks (`tomTheme`).
- **At start** the apps read it with `tomSecretsLoadTheme` (the desktop
  lays the user's overrides file over it, `tom_secrets_desktop`'s
  `tomSecretsReadThemeOverrides`) and install it with
  `tomSecretsInstallTheme`, before the first widget. `tomSecretsTheme`
  builds the `ThemeData`, `TomSecretsAppResourcesRoot` holds the
  `TomThemeScope`; the helpers (`TomSecretsSpacing`, `tomSecretsVaultColour`,
  `tomSecretsTypeColour`, `tomSecretsStatusColour`, `tomSecretsMonospace`)
  read it. A value the file lacks falls back to the one in
  `lib/src/widgets/style.dart`.
- **A screen** never writes a colour, a font or a spacing value of its own:
  it takes the scheme's roles, the text theme or one of these helpers.
- **Tests** run with the shipped resource installed; `test/theme_resource_test.dart`
  holds that it builds the same theme as the fallbacks.

## Limits

- No platform code: a host without a port (a `null` tray, no printer, no
  file dialogs) gets the screens without that capability.
- Linux cannot keep a window out of screen capture; the Settings screen says
  so.

## Testing

```text
flutter test
```

The tests run the screens and controllers against an in-memory stand-in for
the service holding real demo vaults (`test/support/fake_service.dart`), with
a fake GitHub for the First run's repository check. Demo data under demo keys
only.

The desktop app's screenshots for its user guide are tests too, tagged
`screenshots`, which run only when they write the images:

```text
flutter test --tags screenshots --update-goldens test/screenshots
```

They write `tom_secrets_app/doc/images/<screen>-<state>-<theme>.png` at
1440×900 in both themes, with the real fonts. `lib/screenshots.dart` holds
what the desktop and mobile screenshots share: the sizes (desktop, phone,
tablet), the file names, the fonts loaded from the Flutter SDK and the
system, and the gate that skips them in every other run.

## Dependencies

`tom_secrets_core` (the only way to KDBX, DP-29), `tom_secrets_client` (the
admin errors, the reference grammar), the Tom UI modules `tom_ui_support`
(notices, colours), `tom_host_ui` (the clipboard port), `tom_credentials_ui`
(key fields, the key-file picker, the token prompt) and `tom_sync_ui` (the
merge view, the sync indicator), `tom_basics` (the protected clipboard),
`tom_core_storage` (the token prompt's types), `tom_core_sync` (the sync
states), `pdf` (the emergency sheet), `qr` (the QR codes of the pairing
window, the member key and shares), `bonsoir` (the pairing window's mDNS
announcement), `zxing2` (a TOTP's QR code read from an image),
`cryptography` (the macOS AutoFill snapshot's sealing),
`tom_flutter_ui` and `tom_core_kernel` (the text resources, scopes and UI
authorization), `provider`; all from pub.dev.

## Further documentation

- [The desktop app's user guide](../tom_secrets_app/doc/user_guide.md): every
  screen as a user meets it.
- [`tom_secrets_desktop`](../tom_secrets_desktop/README.md): the desktop
  implementations of the ports.
- [The repository README](../README.md): installing, building, the packages.
- The protocol between the app and the service:
  [`al-the-bear/tom_secrets_clients`](https://github.com/al-the-bear/tom_secrets_clients)
  (`protocol/protocol.md`).

## Status

Version 0.1.0 (phase A of the product). The suite covers the First run wizard
(set up here and by pairing), the shell, the vault browser and entry editor,
overlays and their resolution, conflicts, clients and approvals, proposals,
keys, rotation (by hand and with a migration period), token renewal, the
import, pairing, sharing, shares and the inbox, and the force-push
question; it runs with `flutter test` and needs no service, network or
GitHub.

## Licence

BSD-3-Clause ([`LICENSE`](LICENSE)).
