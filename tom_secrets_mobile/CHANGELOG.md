# Changelog

## 0.1.0

- **[D]** Settings › "Set up Tom Secrets Manager": the setup assistant,
  read-only (commands and files copied, not saved).
- **[D]** Environment profiles are created and edited through the entry
  editor's own fields and checked with Check.
- On service 0.112.0 and core 0.6.18.
- **[D]** Invitations of a tsm server redeemed on the phone (protocol.md
  6.19): `invite.server` and `invite.redeem` answered by the realms'
  router itself (core's `tomSecretsInvitationServer`,
  `tomSecretsAdmitByInvitation`, `tomSecretsWriteInvitedPrimary`), the new
  realm set up under its own names with its server realm record and,
  where one was named, the server's address (`mobile.serverReach`); on
  service 0.111.0.
- **[D]** `tsm-invite:` links: Android's intent filter, iOS's URL type,
  the `links` channel (`tomSecretsMobileListenToLinks`).
- On service 0.110.0 and core 0.6.17.
- **[D]** A further realm made on a tsm server from the phone (protocol.md
  6.15, 6.18): `serverRealm.list` and `realm.create` with `server`
  answered by the engine holding a client-admin key of that client (no
  approver key needed), the new realm set up under its own names and
  unlocked; a pairing into a server realm keeps the phone's own record of
  it (`tsm.own-server-realms`), so its primary opens with the phone's
  store keys.

- **[D]** Fills across realms (protocol.md 6.15): the Android Autofill
  service and the credential provider answer from every unlocked realm
  (`TomSecretsFillStores`); each dataset and passkey names its realm once
  more than one realm is unlocked, a further realm's ids prefixed
  `<realm>:`; a new passkey is kept in the phone's own realm.

- **[D]** Realms on the phone (protocol.md 6.15): `TomSecretsMobileRealms`
  routes the app's requests to an engine per realm (the default realm the
  phone's own; further realms added by pairing, `realm.pair`, under their
  own preferences and keychain names; `realm.list`, `realm.remove`,
  `realm.leave`; a lock locks every realm; events name their realm); the
  shell's realm button and sheet, the rail's switcher on a tablet, the All
  realms view in every layout; the background lock and refresh cover every
  realm.
- `unlockWithBundle` takes the realm of the port.

- On `tom_secrets_service` 0.106.0, `tom_secrets_core` 0.6.16 and
  `tom_secrets_client` 0.4.2.
- **[D]** On `tom_secrets_service` 0.105.0, `tom_secrets_core` 0.6.14 and
  `tom_secrets_client` 0.4.1: a revocation counts only as signed in the
  primary's realm (`tomSecretsSlotDeviceSet` with the primary's realm uid,
  protocol.md 6.15), so a device revoked in a realm with a uid loses its
  slot in the vaults the phone writes.
- A repository adopted by a tsm server and made server-only is reached
  through the server (protocol.md 6.20): the primary's record routes its
  vaults, and the record kept in the keychain routes the primary itself at
  the next unlock.

- The engine opens, refreshes and saves `tsm:` vaults (protocol.md 6.16)
  with the realm key the primary keeps, like `github:` ones, in memory
  only; a vault on a tsm server is created from a desktop.

- The setup screen words a relay's failure from tom_secrets_ui's texts
  (`tomSecretsRelayFailureText`, tsm_i18n14).

- On `tom_flutter_ui` 1.20.0: Settings' dropdown passes no item height of
  its own (tsm_i18n13).

- German, French and Spanish (tsm_i18n12): the package's language files,
  the app's assembled `assets/resources/tom_secrets_mobile_{de,fr,es}.json`;
  the language on the setup screen's top and in Settings (This app), kept
  as `mobile.language`, applied at once. The Android texts outside Flutter
  (the Autofill dataset's "Unlock Tom Secrets Manager", the biometric and
  passkey prompts, the Credential Manager entries) are `strings.xml` in
  the four languages; the iOS permission texts are `InfoPlist.strings`.
  Both follow the phone's language. The layout check runs in each language.
  German, French and Spanish are machine-made translations (glossary
  `tom_secrets_ui/lib/resources/glossary.md`), for the user's review.

- The coverage checks of the texts and the authorization pass and a viewer
  walks the phone (`test/viewer_policy_test.dart`) (tsm_i18n11); the
  engine's refusals the screens show word for word (no copy of the vaults,
  the primary not written, a vault too big for the memory) come from the
  resources; the unused `common` entries are gone.
- Texts from resources (tsm_i18n10): the shell (bottom bar, two and three
  panes, banners, snack bars), the setup screen, Settings with its search
  index (`settingsIndex.<id>Setting`, `tomSecretsMobileSettingsEntries`),
  the Autofill and passkey screens and their refusals read every text from
  `tom_secrets_mobile_en.json`, mounted under `mobile`; every interactive
  element is declared, buttons run as Tom actions. API:
  `TomSecretsMobileApp`, `TomSecretsMobileShell`,
  `TomSecretsMobileSetupScreen`, `TomSecretsMobileSettingsView` and
  `TomSecretsMobileCodeScanner` are Tom widgets (no longer `const`,
  constructed in `tomSecretsMobileScope`); `biometricLabel` is optional;
  `tomSecretsMobileSettingsIndex` is a list of `TomSecretsSettingRef`s;
  `TomSecretsAutofillMessage.message`, `TomSecretsPasskeyRefusal.text`,
  `TomSecretsDocumentException.text`, `TomSecretsVaultTooHeavyException.text`
  and the new `TomSecretsMobileSetupException.text` are text references.
- tom_secrets_ui's text references (the OS unlock's name and message, the
  inbox title, the breach run, vault failures, read-only reasons, pairing
  and demo problems) are rendered under its mount (`tomSecretsUiText`);
  the device key tile and the passkey vault dialog are constructed there
  (tsm_i18n9).
- The settings search header and field, the refresh field and the unlock
  settings are constructed in tom_secrets_ui's mount; the PIN's index entry
  is the phone's own (tsm_i18n8).
- The shares section is constructed in tom_secrets_ui's mount
  (tsm_i18n7).
- Health and Proposals are constructed in tom_secrets_ui's mount
  (tsm_i18n6).
- The vault browser, the entry editor and Conflicts are constructed in
  tom_secrets_ui's mount (tsm_i18n5).
- tom_secrets_ui's moved screens and banners are constructed in its mount
  (`tomSecretsUiScope`), and the tests install the app's assembled texts
  (tsm_i18n4).

- The theme resource (tsm_i18n3): installed at start
  (`tomSecretsLoadTheme`), and in every test (`test/flutter_test_config.dart`).

- Tom Core's text resources and UI authorization (tsm_i18n2): depends on
  tom_flutter_ui and tom_core_kernel; `lib/resources/tom_secrets_mobile_en.json`
  and `tom_secrets_mobile_auth.json`; `buildkit :tom-resources` assembles
  `assets/resources/tom_secrets_mobile_en.json` and `..._auth.json` (mounts
  `ui` and `mobile`, `auth_policy.yaml` allowing everything), installed at
  start under `TomSecretsAppResourcesRoot` (`tomSecretsMobileScope`).

- `TomSecretsWaitingSaveBanner` in the shell: a save kept in memory is
  shown with the time of the save until written, then when it was written.

- Every screen's text can be selected and copied (a long press), secrets
  never; the setup's error has a Copy button.
- The setup's and Settings' password and token fields have the reveal
  button (`TomSecretsPasswordInput`).
- The tablet's three-pane vault browser has the draggable dividers.
- tom_secrets_service 0.64.0 (`hosts.state`).
- tom_secrets_client 0.2.57 (labels of the device settings).
- tom_secrets_core 0.2.79 and tom_secrets_service 0.63.1: the approval
  timeout's default is 3 minutes; the approval prompt names a remote host.
- (from tom_secrets_ui) overlay groups can be shown in the vault browser.
- Settings' choice rows stand the spacing scale apart; the layout is
  checked at a phone's and a tablet's size (no crowded controls, no cut
  label, no overflow).
- Settings has a search field (`tomSecretsMobileSettingsIndex`): the
  matching settings stay, the first is a Search key away.
- A hidden password field in the entry editor takes a paste from the
  long-press menu (Paste, no Copy or Cut).
- A new passkey of a site no vault holds, with more than one vault, asks
  "Save the passkey for …" (`TomSecretsMobileEngine.keepPasskey {choose}`);
  Settings › "New passkeys" says the rule (service 0.63.0, core 0.2.78).
- Build 3: while the app is open it checks for changes every 30 seconds
  (Settings › "While this app is open, check for changes every"; the
  minutes setting is now "In the background, look for changes every"); the
  sync button shows a spinner and the last fetch; an entry saved or added
  shows at once, with "Saving…" in the top bar while it goes to GitHub.
- Build 2: a phone without a desktop makes its primary. "By hand" checks
  the place on GitHub first (`tom_secrets_core`'s
  `TomSecretsGitHubPrimaryLocation`): a vault there is set up as before; a
  free place offers "Create a new vault here" (the master password twice,
  at least 10 characters), writes the new primary to GitHub with the
  phone's token and the phone's device record (its new slot public key in
  it; `tom_secrets_core` 0.2.76), keeps the slot secret in the keychain and
  unlocks at once; every other place is refused with its reason (no
  repository the token can see, a refused token, a repository without a
  commit, a file that is not a vault, no network).
- The App Store build (build 1): the Release configuration signs with team
  76GL2352WM and the App Store profile "TSM iOS AppStore"
  (`ios/ExportOptions.plist`), uploaded for TestFlight by
  `tom_secrets_build`'s `:ios-store`; `flutter run --profile` builds onto a
  device. The reinstall banner stays a development build's: a store build
  has no embedded provisioning profile.
- The app icon: the Tom bear with TSM (`design/tsm-icon.svg`), on iOS and
  Android.
- The Android package name is `de.kyaw.tomSecretsApp` (applicationId,
  namespace and the Kotlin package), as registered in the Google Play
  Console; the iOS app is `de.kyaw.tomSecretsApp.mobile`.
- On `tom_secrets_service` 0.43.0 and `tom_secrets_core` 0.2.54: every
  vault read checks its key derivation (tsm_vuln6).

- Android Autofill (tsm_vuln4): a web domain counts only from a browser
  on the privileged-browser allow-list (package and signing certificate);
  the fields filled are the focused field's frame's; an app's request is
  matched by its package and served only when the site's Digital Asset
  Links verify it (no "unverified app" logins).

- The phone keeps the highest version it has seen of each vault
  (`mobile.vaultVersions`, also from the pairing bundle); a rolled-back
  vault (protocol.md 6.8) is flagged on the vault list and answered with
  `history.resolve`.
- The engine's `status` names the phone's device key (`slotKey`,
  `slotKeyId`) once its slot secret is in the keychain; Settings shows it
  (Device key, "Copy").
- Screens: text fields on the setup screen and in "Add a vault from a
  file" stand clear of each other; no debug banner on the setup screen; on
  a tablet the list marks the open entry; the memory guard's message
  without its code; the unlock's texts say "device" and Face ID has a face
  icon; no Auto-type in the entry editor; Proposals names the Autofill
  service and gives the title a line of its own; Health's breach card no
  longer says "Open Health".
- The app's own groups (`.tom-secrets`, `tsm.grants`, `tsm.sharing`) and
  each vault's `.tom-secrets` entry are in no list and no search; Settings
  › "Show the app's own groups" shows them with a lock, read-only.
- The read-only refresh in the background (DP-131, DP-151): while the
  process lives and the vaults are held, until the background lock, the
  copies in memory follow other devices; nothing is written to GitHub or
  the device until the return (`TomSecretsMobileEngine.refresh`'s
  `background`).
- The Credential Manager provider (Android 14+, DP-120): passkeys of the
  personal and shared vaults listed from their identities, signed and made
  after BiometricPrompt or the app's own unlock (`passkeyMain`), kept in
  the vault of the site's login (`TomSecretsMobileEngine.keepPasskey`); the
  caller checked (a privileged browser's origin, an app by the site's
  Digital Asset Links).
- The phone pairs through a GitHub relay (part-relay): the desktop's QR
  code fills the relay (or it is typed), the phone's own token for that
  repository is pasted, the address (when there is one) is tried first; the
  token is kept for the repository (`TomSecretsMobileSetup.applyPairing`'s
  `ownTokens`); a relay failure is said naming the relay.
- Guided rotations (part-key-rotation): the engine takes the next keys at
  each unlock, refresh and save of the primary (the primary's own into the
  keychain as `<handle>.next`, the key ids into the phone's device record),
  opens a primary another device switched with them at the refresh and the
  unlock, and takes a repository key rotated alone up from its two-slot
  file; tom_secrets_service 0.20.1.
- Shares (part-sharing): the phone receives them (no Share action,
  `sendsShares: false`): Settings › "Shares" with "Import a share…" and the
  inbox, a banner for the packages found; the engine answers `inbox.list`,
  `inbox.read` and `inbox.delete` (`inbox.put` refused).
- Shared vaults (part-sharing): the engine answers `vault.recipients` by
  store, so the session takes up a shared vault's new keys after another
  member re-keyed it (`refreshSharedVaultKeys`) and writes them into the
  primary on GitHub; by location, `vault.recipients.set` and member changes
  stay the desktop app's.
- Takes `tom_secrets_service` 0.17.0: the vault openers pass the
  recipients file beside a vault on (`readBeside`, `writeBeside`, the
  re-key's `beside`); a file vault in the phone's Files has none and writes
  none (shared vaults live in repositories, part-sharing).
- The health report and the breach check (DP-39): Settings › Health opens
  the Health screen, Settings has the breach check's switch, each run shows
  a snack bar with "Turn off breach check"; `TomSecretsMobileApp.breachCheck`.
- Android's Autofill service (part-os-integration, DP-175): the locked
  response at once (inline in the keyboard on Android 11+); BiometricPrompt
  and the running app's memory, or the app's own unlock on its own engine
  (`autofillMain`) fetching the vaults; a browser page by the browser's
  rules, an app by `androidapp://`, Digital Asset Links verifying a package
  match ("unverified app" otherwise), never a system vault; a submitted
  login handed to the app as a proposal (the Proposals screen); Settings ›
  Autofill service; device tests in `android/app/src/androidTest`.
- The mobile app on iOS, iPadOS and Android (part-mobile, DP-55–DP-59,
  DP-130): the vaults fetched from GitHub into memory at the unlock and
  dropped at the lock, synced while open (the refresh interval, 15 minutes by
  default and 5 at least; the foreground; pull-to-refresh), edits written to
  GitHub at once and merged with a branch another device moved; the
  biometric unlock after the first master password (the composite key under
  Face ID, Touch ID or the fingerprint); set up by pairing with the desktop
  app, or a primary by hand; system vaults read-only; phone and tablet
  layouts by width; the background lock, the clipboard timeout, the secure
  window (Android) and the privacy cover (iOS). A save GitHub cannot take
  stays in memory as a change not written and is written (merged) at the
  next refresh that reaches GitHub. The reinstall reminder two days before
  the iOS profile expires (DP-130). No iOS autofill (TD-4).
- Pairing by the desktop's QR code (DP-56) with the camera
  (`TomSecretsMobileCodeScanner` over `mobile_scanner`), or by the code
  alone on the same network (the desktop's `_tsm-pair._tcp` announcement);
  TOTP secrets scanned in the entry editor.
- `file:` vaults from the phone's Files (`TomSecretsDocumentOpener`): listed
  in the primary under `file:/tsm-document/<device>/<file name>`, read into
  memory, written back, merged when changed there; Settings lists every
  vault with its locator. Attachments from the document picker and to the
  share sheet. The GitHub token's reminder two weeks ahead and, on a refused
  token, "Set this device up again" on the unlock screen. The unlock retried
  by itself when the network returns. A vault whose Argon2 needs more than a
  quarter of the device's memory refused at the unlock
  (`TomSecretsKdfGuardedOpener`). The size of each fetch on the vault list.
