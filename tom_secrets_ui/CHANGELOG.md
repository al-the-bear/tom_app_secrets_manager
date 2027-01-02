# Changelog

## 0.1.0

- **[D]** Requested entries (protocol.md 5.11): `TomSecretsSession.requestedEntries`,
  the Proposals screen's cards (who asked, why, each field; "Fill it"),
  the rail badge counting them, the entry editor's banner with "Attach…"
  for a file field; `tomSecretsEntryRefOf` reads a `tsm-entry:` link.
- **[D]** The approval prompt of a generated entry (protocol.md 5.10,
  `approval_needed.generate`, `TomSecretsApprovalPrompt.generate`): the
  entry, its kind, dimensions and purpose, a replacement's warning;
  answered once ("Create it" / "Replace it") or never.
- A server group's security profile (`TomSecretsServerGroups.setProfile`,
  `group.profile`; `TomSecretsServerGroupRow.profile`): the group's
  "Security profile…" with `TomSecretsSecurityProfileDialog`, now its own
  widget shared with a device's; the setup assistant's handoff of a step
  running `tsm groups profile` opens it with the setup's profile chosen.
- The setup assistant hands a step's values to the screen it opens
  (`TomSecretsSetupHandoff`, `tomSecretsSetupHandoffOf`, kept by the
  shell's `TomSecretsSetupHandoffs` and taken once): Pairing names the
  device to pair or opens "Security profile…" with the setup's profile
  chosen, its server groups open "New server group…" (name, vaults) and
  "Enrollment policy…" (rule, member limit) filled in, Servers "New
  invitation…" for the client or "New client…" with its id, Keys the
  emergency sheet. A catalogue step may be only for some refinement
  answers (`when`, `tomSecretsScenarioStepsFor`); the `cloud` refinement
  (AWS, Google Cloud, Azure) also refines the company cloud, the server
  groups and the serverless setups.
- The setup assistant (`showTomSecretsSetupAssistant`,
  `TomSecretsSetupAssistant`): the scenario catalogue bundled as
  `scenario_catalogue.g.dart` (written by tom_secrets_build's
  `bin/scenario_bundle.dart`), read by
  `TomSecretsScenarioCatalogue` (the question flow, the refinements, the
  alternatives, the templates rendered with the user's values), the
  progress kept in the preference `setup.assistant`
  (`TomSecretsSetupStore`, a value that looks like a secret refused);
  offered by the shell's Help menu, the First run's last page and an
  empty Pairing screen.
- Removing a member of a shared vault on a tsm server, or rotating its
  keys, lists the vault's new key there in the primary (core 0.6.30), which
  replaces the old one as the vault is saved; a member whose old key the
  server refuses takes the new one up from the recipients file.
- The entry editor's type "Environment profile" edits the profile through
  its own fields: the variables (name, a reference picked from the open
  vaults, delivery env / file / pipe or the device's choice) with the note
  why `env` is for non-sensitive values, the dimensions (required, allowed
  values, default), the includes and the description; written through
  core's `TomSecretsEnvProfile`, a bad row marked at its field. "New
  environment profile" in the New entry menu. **Check** resolves the saved
  profile under chosen dimension values with core's resolver and shows
  each variable's delivery, reference, winning overlay and include, never
  a value, or what would fail. A `tsm-env` grant reads "tsm env *profile*
  (*dimensions*) in *folder*: *command*"; the approval prompt names the
  profile, its dimensions and its variables. Under a narrow pane the
  entry's type list takes the pane's width.
- The entry type "Environment profile" (`env-profile`) has its label,
  colour and icon; Clients › Grants groups a `tsm-env` grant as the run it
  is, its arguments naming the profile.
- The admin-breach warning of a server at `confidential` (a confidential
  VM) is the reduced one, and its line names the released slot key.
- The admin-breach warning of a server at `measured` (a Nitro enclave) is
  the reduced one, and its line names the measured key release.
- The entry editor's save keeps what another part of the app changed in
  the entry while it was open (a field set from the overlay editor, a tag,
  a session call): a field the form left as it was loaded keeps that change;
  a field the form changed is the form's.
- Saves of one vault go one after the other, each on the revision the one
  before answered: two quick saves (an overlay made, then edited) no longer
  refuse each other. A save refused as `stale_base` merges the change into
  the file as it is now and is saved once more; refused again (or for
  another reason), the change stays held, the vault browser lists it ("your
  change is not saved", Save again), and a change from another device is
  merged into it, not read over it (`TomSecretsSession.unsaved`).
- The Unlock screen no longer clears its fields after an unlock that
  replaced it (the master password's, the repository key's, the PIN's):
  a debug build reported a `TextEditingController` used after dispose.
- "Set this machine up again…" says it as it is now: paired again under
  the same name, the new record replaces the old one (service 0.112.0).
- **[D]** Invitations on the phone: "Add a realm › I have an invitation"
  (the link pasted or its QR code scanned, the server's words, the code,
  the first realm, the emergency sheet; no invitation files). "Make a
  token on GitHub…" for a first realm in GitHub (and a realm made on a
  server) opens GitHub's new-token page filled in.
- **[D]** `tsm-invite:` links opened by the OS (`TomSecretsInviteLinks`,
  `TomSecretsHost.inviteLinks`, `TomSecretsInviteLinkOpener`): "Add a
  realm" opens at the invitation with the link filled in once the app is
  unlocked.
- Fixed: "Add a realm" and the realm menu's dialogs are built in this
  package's scope, so they speak in words when the phone's realm sheet or a
  link opens them (they showed text ids on the phone).
- **[D]** "Serve through a tsm server…" in a realm's menu (desktop,
  `TomSecretsServeRealmDialog`): the realm's GitHub repositories adopted
  by a tsm server this device is a client admin of
  (`serverRealm.adopted`), each device's state (through the server,
  directly, not reported yet), "parallel access" while a device writes
  directly, this device through the server and back, server only with the
  devices whose GitHub access to revoke, and the move to another storage
  kind with what is left behind stated first; a repository adopted with a
  token for the server.
- **[D]** "Add a realm › On *server*": a chip per tsm server and client
  of the realms held; the client's policy read first ("1 of 3 realms
  used", its storage kinds; at the limit nothing to fill), a further realm
  made there (`realm.create` with `server`, on the server or in a GitHub
  repository, the token sealed), the emergency sheet offered, a refusal of
  the policy said with the server's words; on a phone too.
- **[D]** Server realms in the app: the Add a realm invitation checks the
  server's words first (`invite.server`), asks the code only after "The
  words are the same", sends the first realm's storage (`create`, the
  GitHub token sealed), offers the emergency sheet and names an ended
  invitation's reason; the Servers screen's `TomSecretsOwnerPolicyDialog`,
  `TomSecretsNewInvitationDialog` and `TomSecretsInvitationHandOverDialog`
  (`owner_dialogs.dart`), invitation revoke, client usage with devices, the
  owner key kept in and read from a personal vault entry
  (`tsm.ownerKey`); Settings' "Servers I own…" (`onShowServers`).

- **[D]** The All realms view of Keys, Clients and Pairing:
  `TomSecretsAllRealmsTab`, the view's `tab`, `onTab` and `onShowKeys`
  (`all_realms_tabs.dart`: `TomSecretsAllRealmsKeys`,
  `TomSecretsAllRealmsClients`, `TomSecretsAllRealmsPairing`), each action
  in its row's realm; `TomSecretsClientsApi(realm:)`,
  `tomSecretsRenewToken(realm:)` and the renewal dialog's `realm`,
  `TomSecretsAlsoInRealmsDialog(also: false)` (one realm's revocation);
  `TomSecretsUsageAlerts` watches every unlocked realm (`realmOf`, a further
  realm's state `alerts.<realm>.json`), Clients › Alerts names the realm;
  the rail's Keys, Clients and Pairing keep the All realms view.

- **[D]** Fills across realms (protocol.md 6.15): `TomSecretsAllRealms`
  moved into the state (`skip` leaves the realm worked in out);
  `TomSecretsAutofill` and `TomSecretsWindowsPasskeys` take `otherRealms`;
  the snapshot (`tomSecretsAutofillRealmsDocument`) names each login's and
  passkey's `realm`, a further realm's ids prefixed `<realm>:`
  (`tomSecretsUnlockedRealms`); a realm locked alone drops its logins, the
  snapshot removed only when the service holds no realm open; Windows'
  titles name the realm once more than one is unlocked.

- **[D]** Realms on a handheld: `TomSecretsRealmButton` and
  `tomSecretsShowRealmSheet` (the realms with their lock state, All realms,
  Add a realm), Add a realm by pairing only and a realm's menu without
  rename and default on a handheld, the notice that an approver revokes a
  phone that left; the All realms view's header fits a phone's width and is
  read under its package's scope.

- **[D]** Realms (protocol.md 6.15): `TomSecretsServiceConnection` works in
  a realm (`realms`, `selectRealm`, `realm` named on every request and
  sealed request, `allRealms`, lock state per realm from the events,
  `realms_changed`; approvals and device changes answered in the realm that
  asked); `TomSecretsSession.pinnedRealm` and its vaults reopened when the
  realm changes; the OS unlock's items per realm; `realms_view.dart` (the
  switcher, the Unlock screen's realm strip, Add a realm, the realm's menu,
  the All realms view, "Also in your other realms"); the realm in the
  approval and device-change prompts, the notifications and the Clients,
  Settings and Pairing screens.

- **[D]** The Pairing model gives from one realm (`TomSecretsPairingModel.realm`,
  protocol.md 6.15, 9.8): every request of the pairing names it, so the
  bundle carries that realm's vaults and keys only; a device paired into a
  realm on a tsm server goes to `pair.record` with its own store keys, into
  the client's admin list only as chosen (`storeAdmin`, off by default).
- **[D]** The pairing invitation (QR code) names the realm a window gives
  and, for a realm on a tsm server, its server and client (`realm`,
  `server`, `client`).
- **[D]** On `tom_secrets_client` 0.4.1 and `tom_secrets_core` 0.6.14
  (protocol.md 6.15): the Pairing screen's bundle keeps the giver's realm
  uid (`giverKeys.realm`); the demo vault of the user's own carries a
  realm uid, as a First run's primary does.
- Vaults on a tsm server (tsm_next3, protocol.md 6.4, 6.16): the New
  vault dialog's "On a tsm server" (the address, the client and realm, the
  server's words computed here from its key and confirmed by the user, a
  pasted key through a tunnel), `vault.create` with the server key; "Move to
  another backend…" in a vault's menu moves it between GitHub, a file and a
  tsm server (`vault.relocate`) and removes the old copy once confirmed
  (`vault.dropCopy`); the Keys screen and the Environments columns name
  each vault's backend (`TomSecretsSession.backendOf`).

- A server's own token (tsm_next0d, protocol.md 6.14): the guide dialog
  (`showTomSecretsServerTokenDialog`) names the token `tsm-<host>`, the
  repositories, the permissions and the expiry, opens GitHub's prefilled
  new-token page and has the pasted token checked and kept
  (`host.token.set`), with "Use it anyway" for a writing token on a
  read-only server; the Pairing screen, a server's "Renew its token…" and
  the Keys screen open it, and the reminders name the server's token.
- Read-only servers (tsm_next0c, protocol.md 6.14): Pairing › a server ›
  "Read-only…" switches it and ticks the relays it sends its waiting
  requests and audit through (the tsm: relays this device keeps an
  instance token for, `host.keys.set {readOnly, relays}`); a server's line
  says "read-only, through …"; a server moved off the primary's repository
  is offered "Make it read-only…".
- A server's control location (tsm_next0b, protocol.md 6.14): the
  control-location dialog (`showTomSecretsControlLocationDialog`: L1–L4
  with their trade-offs, L1 recommended, L2 for several instances; a vault
  repository, another one, or one created on GitHub with a pasted token,
  private and Actions off; a folder in it), asked for when a server pairs
  ("Choose its control location…", the pairing waits for it), in "Make it
  a server…", and on a server's line ("Control location…", which moves its
  files with `host.control.move` and offers to cut the primary's history).
  A server's line says where its control files are, L0 named with what to
  do, a move not finished as moving. The approvers' token for a control
  repository goes to the primary (`token.set` with `control`).
- Why a relay failed is worded from the texts (tsm_i18n14):
  `tomSecretsRelayFailureText` over tom_secrets_core 0.2.80's
  `TomSecretsRelayFailure` (`relayFailures.*`, every value in the four
  languages), shown by pairing, the First run, the phone's setup and the
  relay mailbox; the relay settings' own refusal names
  `noServedVault`. A malformed PIN reads `adminErrors.pinMalformedMessage`.
  A port's refusal is `TomSecretsPortRefused` (its text shown as it is): a
  hotkey another program holds, a pending passkeys file that keeps changing,
  without Dart's "Bad state: " in front.

- On `tom_flutter_ui` 1.20.0, whose dropdowns give their items Flutter's
  default height: the explicit `itemHeight: kMinInteractiveDimension` is
  gone from every `TomDropdownButton` (tsm_i18n13); the screens look the
  same.

- German, French and Spanish (tsm_i18n12): `lib/resources/tom_secrets_ui_de.json`,
  `_fr.json`, `_es.json` with every entry of the English file, made through
  the XLIFF round trip (`buildkit :tom-resource-export` /
  `:tom-resource-import`), counts with each language's plural forms, terms
  from `lib/resources/glossary.md`. `TomSecretsLanguage` (the four
  languages, the system's as default, `choose` installs and keeps one),
  `TomSecretsLanguagePicker` on the First run's first page and in Settings ›
  This app (index entry `language`), `tomSecretsLocale` and
  `tomSecretsLocalizationsDelegates` for the apps' `MaterialApp`s;
  `TomSecretsAppResourcesRoot` rebuilds every element on a language change,
  so open dialogs read the new texts and keep what was typed; the tray
  follows. The layout review runs in all four languages.
  German, French and Spanish are machine-made translations (glossary
  `tom_secrets_ui/lib/resources/glossary.md`), for the user's review.

- The text move checked over the whole package (tsm_i18n11): the coverage
  checks of the texts and the authorization (`test/i18n_coverage_test.dart`,
  `test/auth_coverage_test.dart`, `tom_resource_testing` 0.8.1) pass with
  allowances only for what i18n.md § 9 leaves untranslated; a viewer
  (`destructive: none`, `admin: read`) walks every screen
  (`test/viewer_policy_test.dart`). Text references are made with
  `tomSecretsRef`, ids answered for data marked with `tomSecretsId`;
  `tomSecretsGraded` takes the id first; sections whose names ended in a
  type suffix are renamed (`entry`, `demo`, `protectedValue`, `totp`,
  `deviceKey`, `shell.top`, `sharing.rotate`, `sharing.finishNow`,
  `sharedVaults.rotate`, `saving`); the settings index's elements are
  `settingsIndex.<id>TitleMessage` / `KeywordsMessage`
  (`TomSecretsSettingRef(id, title, keywords, section)`); every
  section, tile and chip a screen names is declared; dead entries are
  removed; the new GitHub token's name and description come from the
  resources; the theme resource moved to
  `lib/resources/theme/tom_secrets_ui_theme.json`.
  `doc/api/api_summary_resources.md` summarises the API.
- The settings index's resolver is shared with the phone
  (`tomSecretsResolveSettings`); `tomSecretsNewPasskeyRule` is gone, the
  phone's Settings read their own text (tsm_i18n10).
- Texts outside widgets (tsm_i18n9): the service's errors
  (`tomSecretsDescribeAdminError`, `adminErrors.*`), every notice, the
  notifications and the tray menu (`notifications.*`, `tray.*`, with the
  tray items' and the breach action's grades checked), the setting names
  and the texts the state layer builds come from the resources. They are
  text references resolved where shown; `TomSecretsTextRef` gains literals
  (`tomSecretsLiteral`) and renders nested references; `tomSecretsUiText`
  renders one under the mount for app code. API: the functions and getters
  that built English now answer `TomSecretsTextRef` (among them
  `tomSecretsDescribeAdminError`, `tomSecretsSettingName`,
  `TomSecretsKeyInfo.title`, `TomSecretsInboxPackage.title`,
  `TomSecretsBreachRun.title` / `body` / `summary`, `TomSecretsOsUnlock`'s
  `label` / `message`, the First run's `error` / `blocker`, the read-only
  reasons, `TomSecretsVaultFailure.message`, `offlineReason`);
  `tomSecretsCopyAction(message, texts)`; `TomSecretsWatchedRequest.program`
  became `executable`, `command` and `programText`; the session's refusals
  are `TomSecretsStateRefused`, `TomSecretsInputRefused`,
  `TomSecretsNewVaultRefused` (subtypes of the errors they were).
- Texts from resources, Settings, Status, Import (tsm_i18n8): Settings and
  its search, Status, Import, Export, the New vault and Remove vault dialogs
  read every text from the resources; every interactive element is
  declared, buttons run as Tom actions. The settings search index is
  resources (`settingsIndex.<id>Setting` with `title` and `keywords`),
  resolved under the shell's scope, so the search finds settings in the
  shown language. API: `tomSecretsDesktopSettingsIndex` is a list of
  `TomSecretsSettingRef`s, resolved by `tomSecretsDesktopSettingsEntries`;
  `TomSecretsSettingsSections` are section keys; `TomSecretsSettingEntry`
  has `sectionTitle` (`.titled`); `tomSecretsUnknownSettingIds` takes ids;
  the index check finds the Tom wrappers; `tomSecretsAge` and
  `tomSecretsLinkStateText` answer `TomSecretsTextRef`s;
  `tomSecretsSettingsApplyNote`, `tomSecretsUnlockPinSetting`,
  `tomSecretsRefreshOpenSetting`, `tomSecretsRememberWarning`,
  `tomSecretsPinSurvives`, `tomSecretsImportOutcomeLabels`,
  `TomSecretsExportFormat.label` and `TomSecretsRefreshWhileOpenField.label`
  are gone; the Settings, Status, Import, New vault, search header and
  search field widgets are no longer `const`. Counts of one read in the
  singular ("1 vault, 1 item", "1 entry in 1 group", "1 day ago").
- Every `TomDropdownButton` passes `itemHeight: kMinInteractiveDimension`,
  Flutter's own default, which tom_flutter_ui's wrapper leaves null (the
  items then grew in a tight slot); the host settings' lock modes are Tom
  dropdowns again (tsm_i18n13 removes the explicit height once the wrapper
  defaults to it).
- Texts from resources, Keys, Pairing and Sharing (tsm_i18n7): Keys and its
  rotation, token-renewal and device-key dialogs, Pairing and a paired
  host's settings, Sharing, the shared vaults, the share dialogs, the relays
  and the emergency sheet (text and PDF) read every text from the
  resources; every interactive element is declared, buttons and menu items
  run as Tom actions. A paired host's settings show one element per setting
  key (`hostSettings.<key>Field`, `tomSecretsHostSettingFieldId`). API:
  `tomSecretsHostStateText`, `tomSecretsHardeningWarningText`,
  `tomSecretsLostDeviceGitHubAdvice` answer `TomSecretsTextRef`s,
  `tomSecretsDeclareCompromised`'s `pending` is a text reference;
  `TomSecretsEmergencySheet` keeps the scope it was made in (`scope`,
  `keyTitle`, `keyRestore`, `vaultCipher`), `TomSecretsSheetKey.title` /
  `restore` became `titleIn` / `restoreIn`, `TomSecretsSheetVault.cipherName`
  became `cipherNameIn`; the Keys, Pairing, Sharing, shared-vaults, shares and
  relays widgets are no longer `const`.
- Texts from resources, approvals and Clients (tsm_i18n6): the approval and
  device-change prompts, Clients, Grants, Alerts, Proposals, Health and the
  development checks read every text from the resources; every interactive
  element is declared, buttons and chips run as Tom actions. A grant's
  group and secret and the `tsm get` chain are text references
  (`TomSecretsTextRef`, `tomSecretsText`; `TomSecretsGrant.groupText`,
  `secretTextRef` replace `group`, `secretText`). API: `tomSecretsAskText`
  takes element ids, `TomSecretsGrantGrouping` has no `label`,
  `tomSecretsOldAfterChoices` is a list of durations,
  `tomSecretsRelaxationLabel` / `Short` became `...CheckboxId` / `...ShortId`;
  the moved widgets are no longer `const`.
- Texts from resources, the vaults and entries (tsm_i18n5): the vault
  browser, the entry editor, the certificate and PGP sections, the
  attachment viewer, the protected field, the password generator, the
  overlay editor, Environments, Conflicts and quick access read every text
  from the resources, every interactive element is declared, their buttons,
  menu items and shortcuts run as Tom actions. Shared `common.entryTypes`
  and `common.fields`; `tomSecretsTypeNameId`; `tomSecretsGraded` grades a
  plain widget; `TomSecretsActions.trigger` runs each row's own callback
  where rows share an id (it ran the last row's). API:
  `tomSecretsPickGroup(context, tomId:)`, `TomSecretsProtectedField` takes
  `tomId` or `label`, `tomSecretsSshAgentReason` became
  `tomSecretsSshAgentStateId`; the moved widgets are no longer `const`.
- Texts from resources, first screens (tsm_i18n4): the gate screens, the
  First run, the service choice, the PIN fields, the GitHub sign-in, the
  rewritten-branch questions, the other builds, the main shell and its
  banners, the password field and the emergency-sheet offer read every text
  from `lib/resources/tom_secrets_ui_en.json` through Tom components, and
  every interactive element is declared in `tom_secrets_ui_auth.json`;
  buttons and shortcuts run as Tom actions (`TomSecretsActions`);
  `TomSecretsApp` and the screens are Tom widgets that carry their scope;
  `tomSecretsInScopeOf` for the screens not moved yet. API: `TomSecretsGateCard`
  takes `titleId`, `TomSecretsDemoBanner` `hintId`, `TomSecretsReminderBanner`
  `openButtonId`, `TomSecretsPinFields` `again`, `tomSecretsPinProblem`
  answers `TomSecretsPinProblem`, `TomSecretsPasswordInput` an optional
  `tomId`; the moved widgets' constructors are no longer `const`;
  `tomSecretsBuildName` became `tomSecretsBuildParams`;
  `tomSecretsSetUpAgainRecordNote` is gone (its text is in the resources).
- The theme as a resource (tsm_i18n3): `lib/resources/tom_secrets_ui_theme.json`
  (an asset), read with `tomSecretsLoadTheme`, installed with
  `tomSecretsInstallTheme`; `tomSecretsTheme`, `TomSecretsSpacing` (now
  `xxs` to `xxl`), the vault and type colours, `tomSecretsStatusColour`,
  `tomSecretsMonospace` and `tomSecretsTomTheme` read it, each falling back
  to today's value; `TomSecretsAppResourcesRoot` holds the `TomThemeScope`;
  the screens' own colours, monospace fonts and spacing literals go through
  them. Needs tom_flutter_ui 1.19.0 (`TomThemeResources`).

- Tom Core's text resources and UI authorization (tsm_i18n2): depends on
  tom_flutter_ui and tom_core_kernel; `lib/resources/tom_secrets_ui_en.json`
  and `tom_secrets_ui_auth.json` (a first `common` section);
  `tomSecretsUiScope` (the mount `ui`), `tomSecretsInstallAppResources`
  and `TomSecretsAppResourcesRoot` for the apps' start; every test runs
  with the English texts installed (`test/flutter_test_config.dart`).

- The narrow layout (tsm_ux18): `tomSecretsVaultsNarrowWidth` (two panes,
  their left pane width under `TomSecretsLayoutPreferences.vaultsNarrow`),
  `tomSecretsNarrowWindowWidth` for the top bar,
  `TomSecretsRefreshButton(showTime:)`; the Environments header wraps; the
  layout review runs at 960 x 600 too.

- A save that waits for GitHub (tsm_ux17): `TomSecretsSession.save` and
  `updateEntry` answer a `TomSecretsSaveOutcome` (`waiting` for the
  service's `pending`), `waitingSince` and the `written` stream;
  `TomSecretsWaitingSaveBanner` (the bar, and the notice of the write),
  `tomSecretsWaitingSaveMessage` in the entry editor, Status names the time
  of the save; `TomSecretsRefresher.problemKind` for the Refresh button's
  label; `tomSecretsChecksWhileOpen` (a desktop window also when hidden).

- "Set this machine up again…" (`tomSecretsSetUpAgain`, the port
  `TomSecretsHost.setUpAgain`): in Settings › This machine (setting
  `set-up-again`) and on the Unlock screen after `needs_key` or a key file
  it does not hold; `tomSecretsMoveSetupAside` shared with "Leave the demo
  vault".

- `tomSecretsSelectableApp` (a `MaterialApp` builder: every route in one
  `SelectionArea`), `TomSecretsNoSelect` (the mask guard, value cells, the
  one-time code, the generated password, the read-only conflict value),
  `TomSecretsCopyBlock` / `TomSecretsCopyButton` ("Copy details"),
  `TomSecretsErrorText` (every `_error` text) and `tomSecretsCopyAction`
  (error notices); `TomSecretsSection(copyable:)`.
- `TomSecretsPasswordInput` (widgets/password_input.dart): every secret the
  user types, masked with a reveal button, masked again when the window
  loses the focus, paste only while masked; `TomSecretsMaskGuard` and
  `tomSecretsMaskedContextMenu` (shared with `TomSecretsProtectedField`)
  guard the editable value cells too. A source test finds any obscured
  field left elsewhere.
- `TomSecretsSplitPane` and `TomSecretsDividerHandle` (widgets/split_pane.dart):
  panes with draggable dividers (8 px hit area, resize cursor, double-click
  resets, arrow keys and Home while focused, an adjustable value for screen
  readers), minimum widths, widths kept per layout in the preferences
  (`TomSecretsLayoutPreferences`) and clamped on a smaller window. The vault
  browser's tree or filters (min 180), list (min 240) and editor (min 360)
  use it; the Environments key column drags the same way.
- Pairing's device line shows the host's key file and store states
  (`hosts.state`, followed on `host_state`; `TomSecretsHostState`,
  `tomSecretsHostStateText`).
- The host settings dialog shows each setting's label, its choices' labels
  and what it does (with its range for numbers and lists); a value is
  checked before it is sent and refused by its label. `tomSecretsSettingName`
  (state/clients.dart) names a setting the service reports in a sentence,
  shared by Settings and the dialog, and never answers a dotted key.
- The Environments toolbar's key filter gives way on a narrow window (up
  to 220 px), so the toolbar no longer overflows at the window's minimum
  width. A test walks the rail at 960 x 600 and 1280 x 718: no overflow,
  every destination reachable.
- "Take over the service" unlocks a locked service with the same master
  password (claim, then unlock, then the OS unlock's token and the PIN
  step as after the Unlock screen); the field is cleared and the password
  lives only in the call.
- The approval prompt's title names the secret, and a request of another
  machine (answered over the approval link, `TomSecretsApprovalPrompt.linked`)
  names that machine first ("bigbeast asks for telegram.bot_token"). A
  `tsm` prompt that offers only Once and Never says why (the caller cannot
  be read, as over SSH) and what allows a lasting answer (a script, `tsm
  run`); `tsm get` shows its chain (`tomSecretsTsmGetChain`), and Clients ›
  Grants groups `tsm-get` and `tsm-run` grants by their chain and command.
  The approval timeout's default in Settings is 180 seconds.
- Overlay groups: a group created or renamed to an overlay name gets a
  notice (`tomSecretsOverlayGroupNotice`) offering "Show overlay groups";
  `TomSecretsSession.showOverlayGroups` (in memory, off after a lock) shows
  them in the tree with Rename and Delete only; `isOverlayGroup`. The name
  dialog owns its controller, so it is not used after being disposed.
- The overlay editor's title row: the title takes the free width and the
  close button ends the row in the corner (a `Flexible` beside a `Spacer`
  had left it mid-row); the field picker is on the reference row.
- The spacing scale `TomSecretsSpacing` (4, 8, 12, 16, 24) on every
  screen; `TomSecretsSection` takes a `description` and spaces its rows
  evenly (a row a settings search hides takes no gap); the theme lets
  helper and error texts wrap; the rail scrolls on a short window; the top
  bar's switches go icon-only below 1500 px; the entry editor's header
  wraps on a narrow pane. `package:tom_secrets_ui/layout_check.dart`
  (crowded controls, cut labels) and `test/layout_review_test.dart` guard
  it.
- `TomSecretsOsUnlock.note` (`worksAgainNote`): after a switch of service
  or a service started anew, and for a connection that cannot carry sealed
  fields (`unsupported`), the Unlock screen says the OS unlock works again
  after one master-password unlock (`tsm-unlock-os-note`); a saved item
  stays, keeping on such a connection is silent.
- The settings search: `TomSecretsSettingsSearch` over an index of
  `TomSecretsSettingEntry` (`tomSecretsDesktopSettingsIndex`, sections
  `TomSecretsSettingsSections`), `TomSecretsSetting` around every setting
  (hidden, highlighted, scrolled to and focused), `TomSecretsSettingsScope`,
  `TomSecretsSettingsSectionGate`, `TomSecretsSettingsSearchHeader`,
  `TomSecretsSettingsSearchField`; the top bar searches the settings on
  Settings. `package:tom_secrets_ui/settings_index_check.dart` holds the
  index test both apps run.
- `TomSecretsServiceBackActions` on the start-up gates (connection, claim,
  unlock, PIN): `TomSecretsServiceChoice.back` (the connection closed, the
  choice shown) and `useOwn({forgetRemembered})`; `nameOf`, `ownKind`,
  `usingRemembered`.
- `TomSecretsProtectedField`: a masked field allows selection again, so
  paste works (shortcut, context menu, long-press); its context menu holds
  Paste and Select all only (`tomSecretsMaskedMenuItems`) and the copy and
  cut shortcuts do nothing while masked.
- Settings apply as they change (`tomSecretsSettingsApplyNote`): the
  device settings written as they change (coalesced for 500 ms, text fields
  on Enter or leaving them), "Applying…" / "What this section shows is in
  effect" and the change said with Undo; a refused write shows what is in
  effect again. Hotkeys and ssh hosts apply on Enter or leaving the field,
  with Undo for the hotkeys; the shared configuration says whether it is
  saved.
- The vault of a new passkey (`tomSecretsPasskeyTarget`,
  `TomSecretsPasskeyVaultNeeded`, `tomSecretsChoosePasskeyVault`,
  `tomSecretsNewPasskeyRule`): the vault holding the site, else the user's
  choice, else the only vault. The approval prompt's "Save a passkey" lists
  the vaults (`passkeyCreate.vaults` / `home`, `approve {store}`);
  `TomSecretsSession.keepPasskey {store}`; `TomSecretsAutofill.waitingPasskeys`
  and `keepWaitingPasskey`, shown on the Proposals screen and counted in its
  badge; the rule in Settings › Password AutoFill.
- "Leave the demo vault" (`tomSecretsLeaveDemo`, `tomSecretsMayLeaveDemo`,
  the host's `leaveDemo`): in the demo banner and in Settings › This
  machine where the primary is a demo vault and the service this
  machine's; confirmed, the service stops, the host moves the setup aside
  and the connection attaches again: the First run. The banner's hint names
  the button.
- `TomSecretsStaleLoginItems` (the host's port) with
  `TomSecretsStaleLoginItemsModel` and `TomSecretsStaleLoginItemsBanner`:
  the other builds' login items in a banner ("Remove them", "Keep them",
  then "Open Login Items" for what the app cannot remove); kept ones in
  `loginItems.keptOthers`. `TomSecretsOtherInstanceScreen`: a launch that
  found another build running names it, "Quit it and start this one" or
  "Keep it running".
- An edit shows at once: `TomSecretsSession.save` lists the change in the
  held copy before the save goes out, a new entry opens at once, and
  `saving` names the stores whose save is on its way (a GitHub commit takes
  seconds); the shells show `TomSecretsSavingIndicator` ("Saving…")
  meanwhile.
- `TomSecretsRefresher`: the Refresh action (the service's `reload`) with
  the last fetch and its failure, and the check while the app is open and
  in front, every 30 seconds unless changed (Settings › "While this app is
  open, check for changes every", `TomSecretsRefreshWhileOpenField`; 0
  turns it off). The desktop shell's top bar has `TomSecretsRefreshButton`
  ("fetched HH:MM:SS") and Cmd/Ctrl+R.
- Settings' "Programs may be started with" says the variables named are let
  through only for development secrets on a development device, and are
  ignored on `production` (protocol.md decision 83).
- The maximum age of system secrets (tsm_vuln28): Health's "Past their
  age", the Keys screen's `secret_age` rows ("Open the entry") and the
  device setting "Maximum age of a system secret on this machine", the
  entry editor's "Maximum age", the vault menu's "Maximum age of its
  secrets…", a notification once a week (`TomSecretsSession.secretAges`,
  `setVaultMaxAgeDays`, `refreshAgeSettings`).
- Grants pinned to the systemd unit (protocol.md 7.3): the approval prompt
  shows the program's unit and preselects "Only when started by `<unit>`";
  Clients › Waiting on a server the same.
- A server's hardening warnings beside it on the Pairing screen
  (`TomSecretsPairingModel.hardeningWarnings`,
  `tomSecretsHardeningWarningText`).
- Alerts on unusual use (protocol.md 7.8): `TomSecretsUsageAlerts` polls
  the shipped audit while unlocked and tells new alerts; Clients › Alerts
  (`alerts_view.dart`) lists them with their records and the answers
  "Revoke this grant", "This device was compromised…"
  (`tomSecretsDeclareCompromised`, shared with the Pairing screen) and
  "Expected"; `TomSecretsHost.alertState` (null: no alerts, the phone);
  the Settings screen's `security.alerts.*`.
- The audit of other devices (protocol.md 7.7): Clients › Audit log
  chooses "This device" or a host this device approves for, whose shipped
  records it shows with how far they are held and signed, "Verify the audit
  of …" and "Export as JSON"; a host whose audit is behind, changed or
  unsigned shows red on the Pairing screen with the reason, and an
  `audit_alert` is a notification. The app's own audit-line class is
  `TomSecretsAuditLine` (core's `TomSecretsAuditEntry` is the chain's).
- Derived credentials (protocol.md 5.2): the entry editor's "Derive
  short-lived credentials" makes an API token an AWS source (role ARN,
  external id, lifetime, STS region) or a GitHub App source (App id,
  installation id, the App's private key from a file, repositories and
  permissions), a login names the source its password comes from, and
  "Test" has the service make one credential (`derive.test`) and says how
  long it holds or why it failed, never the credential.
- Settings › This machine: "Serve the primary vault's own entries" (the
  device setting `servePrimary`, applied at the next unlock); the
  primary's chip follows it.
- The approval watch (protocol.md 7.5): Clients › "Waiting on a server"
  lists the requests the paired servers publish beside the primary vault
  while they wait with an approval code, polled every 15 seconds while
  "Watch my servers" is on (`TomSecretsApprovalWatch`, the switch kept in
  the preferences), grouped by program; a new one adds to the Clients
  badge and is notified while the window is closed; "Answer…" sends once,
  always, confirm, folder or never (`approvals.watch.answer`), pinned and
  this secret unless chosen otherwise.
- The approval prompt (tsm_vuln6): "Always, confirm each use" (decision
  `confirm`) for a pick and a program's prompt, a confirmation of a use
  answered "Allow this use" or "Refuse it", "Which was started by" (the
  tool's launcher) and, for a helper (`helper`), that a lasting answer
  holds only for the tool as its launcher started it. The Clients screen
  shows a grant that confirms each use and a helper's chain
  (`exe-from-chain`), and pre-approves with "Allow, confirm each use". A
  KDBX file imported is read with `tomSecretsReadForeignKdbx` (the
  ceiling).

- A pairing window that also waits on a relay shows three words, and on a
  relay server the relay's join ticket after the number
  (`TomSecretsPairingCode.relayed`, `7kqfm-guitar-orbit-maple`; tsm_vuln5).

- Auto-type is bound to the window it was matched for (tsm_vuln4):
  `TomSecretsWindow` (id, process, program) replaces the window title in
  `TomSecretsKeyboard.activeWindow`; `type` checks the window before every
  key and stops on another one (a same title included); a window that
  cannot be identified gets nothing; the quick-access popup names the
  program. The AutoFill snapshot, its key and the identities are deleted
  at the lock (`TomSecretsAutofill`).

- The First run hands the secrets it made to the service before the
  unlock (`keychain.take`) when its keychain is a
  `TomSecretsStagedSecretStore` (tsm_vuln3).

- The browser extensions (tsm_vuln3, protocol.md 5.5): the manifests allow
  the development extension only in a development build
  (`tomSecretsDevelopmentBuild`), which also offers "Trust the development
  extension" in Settings › Integrations › Browsers (the device setting
  `browserDevelopmentExtension`) and says in red while it is on; the
  browser prompt names the extension and holds for that browser and
  extension; the allow list shows a browser grant by its browser and
  extension (`exe-from-extension`).

- Rolled-back stores (protocol.md 6.8): `TomSecretsStoreState.rolledBack`
  with `rollbackKnown` / `rollbackFound`,
  `TomSecretsServiceConnection.resolveRollback`,
  `tomSecretsShowRolledBackQuestion`; the vault header, Status, the tray's
  attention and a notification; the pairing bundle carries the versions
  `pair.identity` names.
- Which service the desktop app uses: the start-up choice
  (`TomSecretsServiceChoice`, `TomSecretsServiceChoiceScreen`) of the
  app's own service (the default) or this machine's running service, the
  services used before listed first, "Remember my choice", asked again
  when the remembered one fails or the host asks at the start; Settings ›
  This machine › "The service this app uses"; `TomSecretsServiceKind`,
  `TomSecretsServiceHosts`, `TomSecretsSwitchingServiceHost`; the tray's
  Quit names whether the service ends with the app.
- Pairing: "Set its device key…" on a device with none (`device.change`
  `slot`, the revocation's approval flow); a row with a key shows its id.
  `TomSecretsDeviceKeyTile` (Status, the phone's Settings) shows this
  device's key by its id and copies it; `TomSecretsServiceConnection`
  `deviceKey` / `deviceKeyId`.
- `tom_secrets_service` 0.27.0: the service's identity key in the macOS
  keychain (its signature alone), with DPAPI on Windows, or a Linux system
  install's directory.
- The service's identity key (protocol.md 6.1): the gate screens show a
  service the app has not met with its identity words and "The words are
  the same: trust it" (no password field), and a service whose key changed
  with the pinned and the presented words and no way on but "I set this
  service up anew: compare the new identity"
  (`TomSecretsConnectionPhase.keyChanged`, `TomSecretsServiceKeyChanged`,
  `TomSecretsServiceIdentityHost`). Status shows the service's words with
  "New key…" (`keys.rotate {identity}`); the Pairing screen's device list
  shows each device's service identity; an unlock pins the other devices'
  service keys; a pairing records the new device's service key, and the
  First run names this machine's.
- Attachments are shown in the editor from memory: a picture (PNG, JPEG,
  GIF, WebP, BMP, told by its bytes) in a zoomable viewer, UTF-8 text as
  selectable monospace text (the first 2 MiB); nothing is written to a
  file (`showTomSecretsAttachment`, `tomSecretsAttachmentKindOf`).
- The approval prompt asks for a site's passkeys (a browser prompt with
  `passkey`) and confirms a new passkey ("Save a passkey for …?",
  `passkeyCreate`: "Save in Tom Secrets Manager" or "Not now"; protocol.md
  5.8, DP-120).
- Passkeys in the macOS AutoFill provider (DP-120): the snapshot carries
  the passkeys of the personal and shared vaults and their identities;
  each sync saves the passkeys the provider made
  (`TomSecretsAutofillPending`, `TomSecretsSession.keepPasskey`) and then
  clears them from the pending file.
- Relays (part-relay): the relay settings on the Sharing screen (the relays
  in order with their services, the default for pairing,
  `TomSecretsRelaySettings`, `TomSecretsRelaysSection`); a shared vault's
  mailbox relay in its metadata; the Pairing screen's window also waiting on
  a GitHub repository through the service's `relay.*` requests
  (`tomSecretsAppRelay`, `TomSecretsAdminRelayFolder`), its code built from
  the nameplate, the QR code naming the relay, a relay that cannot host said;
  the First run receiving through the relay with this machine's own token,
  after the LAN.
- Typed certificates and PGP keys (BP-33, DP-179): the entry editor's
  "Certificate" and "PGP key" types and sections — what the key says,
  generating one (ECDSA P-384, RSA 4096 where a tool needs RSA; a
  certificate's CSR to copy), taking a PEM, PKCS#12 or armoured file,
  copying the public part; the form takes over the passphrase and expiry
  the key wrote. The Keys screen lists their expiry with "Open the entry".
- The guided rotation of the own vaults (part-key-rotation): prepare (a
  new key file and/or repository key beside the old one in the primary,
  the record started), switch (the vaults re-keyed, a repository key
  rotated alone with two slots), finish (the old key gone, the history
  cut, the devices that never took the new key listed, the emergency sheet
  offered), cancel; on the Keys screen's vault rows. A vault's open copy
  keeps the previous repository key (`TomSecretsOpenVault.previousOuterKey`)
  and every save writes both slots; a store under a newer repository key is
  read-only. The rotation by hand is refused while a guided one runs.
- Single-entry exports and the inbox folders (part-sharing, BP-34): the
  Share dialog (`tomSecretsShowShareDialog`: members' keys, a passphrase or
  a classical key; text, QR code, `.tsmshare` file, a shared vault's
  inbox), the Import a share dialog (`tomSecretsShowImportShareDialog`),
  `TomSecretsSharesSection` on the Sharing screen with the inbox and the
  rail's badge; the session's `writeShare`, `readShare`, `importShare`,
  `inboxVaultsFor`, `putIntoInbox`, `checkInbox` (at each load, expired
  packages deleted), `acceptInboxPackage`, `declineInboxPackage`;
  `TomSecretsHost.sendsShares`; `tomSecretsPickGroup`; `TomSecretsQrCode`'s
  `lowErrorCorrection` (level L).
- Rotations with a migration period (part-key-rotation, phase C): the
  member key rotated (`startMemberKeyRotation`: a new key beside the old
  one, the shared vaults' recipients files written for both;
  `finishMemberKeyRotation`: the old key dropped and deleted) and a shared
  vault's key rotated for the same members (`rotateSharedVaultKeys`, the
  record in the vault; `finishSharedVaultRotation` compacting its history),
  on the Sharing screen and from the Keys screen's rows; the member key's
  reminder row and its rotation age; a store whose key changed on another
  device shown read-only (`TomSecretsStoreState.keyChanged`). The by-hand
  rotation spec is renamed `TomSecretsKeyChanges` (the core's
  `TomSecretsRotation` is the rotation record).
- Shared vaults (part-sharing, phase C): created for chosen members,
  opened by their location, members added and removed (the vault re-keyed
  with its recipients file), the rotation offer, new keys taken up after
  another member re-keyed a vault (`TomSecretsSharedVaultsSection`, the
  session's shared-vault operations).
- The Sharing screen (part-sharing, phase C): the member key, a hybrid
  `age` v1.3 key made into the primary vault the first time the screen
  opens, shown as fingerprint, text and QR code, copied or saved as an
  `age` recipients file; the directory of members, added from a pasted
  key, a file or a QR code, fingerprints compared, classical keys kept
  for exports only (`TomSecretsSharingView`, the session's member-key
  operations). The entry types `member-key` and `member` in the vault
  browser.
- Quick access and auto-type (part-app, part-password-manager, DP-41):
  `TomSecretsQuickAccess` (the popup from a global hotkey or the tray, the
  global auto-type hotkey), `TomSecretsQuickAccessDialog`,
  `TomSecretsAutoTyper` over the host's `TomSecretsKeyboard`, the
  `TomSecretsHotkeys` port and `TomSecretsHotkey`; the entry editor's
  Auto-type section; Settings › Auto-type and quick access; the tray's
  Quick access; `TomSecretsHost.keyboard`, `.hotkeys`, `.macOS`.
- The other imports and the exports (part-password-manager, DP-40): the
  Import screen reads Bitwarden JSON (asking a protected export's
  password), the browsers' CSVs and KeePass files (as a group or merged,
  `TomSecretsSession.importKdbxAsGroup` / `importKdbxMerged`), telling a
  JSON or CSV apart by its content (`tomSecretsGuessImportFormat`);
  `tomSecretsReadExport` is asynchronous. The Export dialog
  (`tomSecretsShowExportDialog`, `tomSecretsExport`) from a vault's or
  group's menu: KDBX under a new password, CSV, Bitwarden JSON, with the
  plaintext warning.
- The Health screen and the breach check (part-password-manager, DP-39,
  DP-179): `TomSecretsHealthView` in the rail, `TomSecretsHealth` (the report
  over the open vaults, the breach check on by default: new and changed
  passwords at once, all once a week, each run on `runs`), the host bridge's
  notification with "Turn off breach check", the switch in Settings › This
  app and the entry editor's "Check the password against known breaches";
  `TomSecretsNotifier.notify` takes `actions`
  (`TomSecretsNotificationAction`); `TomSecretsHost.breachCheck`;
  `TomSecretsSession.indexRevision`.
- Password AutoFill on macOS (DP-50, DP-51): `TomSecretsAutofill` writes the
  sealed snapshot (`TomSecretsAutofillSnapshot`: AES-256-GCM, a key per
  unlock) of the personal and shared vaults' logins after every unlock,
  edit and sync while the provider is on, and the QuickType identities;
  Settings › Password AutoFill (the provider's state, the way to System
  Settings, the app's switch, QuickType); `TomSecretsHost.autofill`.
- The Proposals screen (BP-28, DP-43, DP-52).
- The browser integration (part-browser): Settings › Integrations ›
  Browsers switches each browser found for the user on and off (its
  native-messaging manifest naming the browser host,
  `tom_secrets_client`'s `TomSecretsBrowserHosts`); the start check repairs
  a manifest naming another host and says so. `TomSecretsHost.integrationPaths`
  carries `browserHostExecutable`. `TomSecretsEntryRequests`
  (`TomSecretsHost.entryRequests`, `--show-entry`): an entry asked for from
  outside is shown in the vault browser once its vault is open.
- For the mobile app (part-mobile): `TomSecretsStoreState.fetchedBytes` (the
  size of the last fetch, when the host reports it);
  `TomSecretsReminderBanner` (the keys-due banner, public, its open button
  named by the host); `TomSecretsHost.unlockFooter` (below the unlock form)
  and `attachmentsShare` (an attachment's save is a share); the unlock
  screen shows a refusal with reason `no_copy` as its host wrote it.
- Pairing by QR code (DP-56, DP-61): `TomSecretsPairingInvitation` (the
  window's addresses, port and code as `tsm-pair:<address>,…:<port>?code=…`,
  and the address nearest the scanning device), shown by the Pairing screen
  as a QR code (`TomSecretsQrCode`, over `qr`); `tomSecretsFindPairingWindow`
  (the window found on the LAN by the code's number, shared by the First run
  wizard and the mobile app); `TomSecretsBonsoirPairingDiscovery` moved here
  from `tom_secrets_desktop`. `TomSecretsCodeScanner` (`TomSecretsHost.scanner`):
  the entry editor's "Scan a QR code" for a TOTP secret.
- The hooks the mobile app fills (part-mobile): `TomSecretsHost.shell`
  (the unlocked screen, default the desktop's main shell),
  `systemVaultsReadOnly` (a system vault is read-only on this device, BP-40;
  `TomSecretsSession.readOnlyReason` says so), `clipboardClearAfter` (the
  clipboard timeout), and `TomSecretsOsUnlockHost.keepSaved` (while it
  answers true, every unlock with the master password keeps a saved item).
- The OS unlock (part-os-unlock, DP-68–DP-71, DP-181): `TomSecretsOsUnlock`
  keeps the primary's composite key and repository key in the host's gated
  store (`TomSecretsHost.osUnlock`) — a session item in lock mode (c), a
  saved one with "Remember the master password with Touch ID" (BP-37) — and
  unlocks the service with it (`unlockWithBundle`); the unlock screen tries
  it at once and offers the button; a re-keyed vault, a changed enrolment
  and a session item of an older start are forgotten, the password asked;
  "Lock completely" (tray) and a service stop forget the session. Settings:
  lock mode (c), the saved master password, the gate-only form named the
  weaker one, no OS unlock on Linux, "Lock when the system sleeps". The
  bridge locks the service at the screen lock in mode (c) and at sleep with
  `lockOnSleep` (`TomSecretsHost.sessionEvents`). The editing path opens and
  saves the primary with the composite key the service holds after an OS
  unlock. On `tom_secrets_core` ^0.2.8, `tom_secrets_client` ^0.2.9,
  `tom_core_storage` ^0.1.3.
- "Sign in with GitHub" on the Keys screen (`TomSecretsGitHubSignInSection`,
  part-key-rotation §3, DP-83): naming the GitHub App once (its client id
  into the primary), the device code shown and its page opened, the state
  (signed in as …, until when unused, sign in again), "Use a personal
  access token instead"; the Pairing screen shows how each device reaches
  GitHub and the revoke says what cuts it off there. The metadata writers
  keep the App's client id. On `tom_secrets_core` ^0.2.7.
- git's credential helper and the integrations (part-os-integration): the
  pick prompt ("A tool asks for a login": the host's logins, this time,
  always this login, none; `approve` with `pick`), Settings › Integrations
  (ssh using the agent with its host patterns, git asking the helper;
  `TomSecretsHost.integrationPaths`) and the check at every start that
  repairs a block naming another agent or helper. On `tom_secrets_client`
  ^0.2.8.
- The ssh-agent (protocol.md 7.6): the approval prompt of an SSH signature
  (the key, the destination host by its `known_hosts` names, the purpose;
  "Only for this host"; a confirmation answered for one signature), "Only
  when started by …" (`withParent`) for any lasting answer; the allow list
  and the audit log say agent grants and signatures in words; pre-approving
  an agent grant with its keys, hosts and forwarding, and an executable
  started by a parent; the entry editor says whether the agent serves a key
  and switches KeeAgent's confirmation; a vault's menu sets
  `tsm.ssh-confirm`. On `tom_secrets_core` ^0.2.6.
- The typed SSH key: the entry editor's "SSH key" type with its section
  (type and bits, fingerprint, the public key with Copy; "Generate an
  Ed25519 key", "RSA 4096" for a tool that needs RSA, "Choose a key file…",
  replacing after a confirmation), the type in the New entry menu and the
  type filter; `TomSecretsSession.generateSshKey` and `setSshKeyFile`; at
  every load the notes holding a private key in a writable vault become
  `ssh-key` entries and the vault is saved (`migratedSshKeys`).
- The First run wizard by pairing takes "This machine's approval link"
  (optional, checked: `host:port`, never every interface): the giving
  machine is told it with the pairing and opens the link, and the machine
  is set up with it as its device setting `approvalLink`.
- New vault (`tomSecretsShowNewVaultDialog`, `TomSecretsSession.createVault`,
  `TomSecretsNewVaultSpec`): a further vault beside the primary, from the
  vault browser, the Environments screen (a configured file without keys
  created as a system vault in its environment) and the Import screen ("Into
  a new vault…"); its kind and environment, its place (beside the primary,
  another GitHub repository, a file), its keys (a password given or
  generated and kept in the primary, no key file, the primary's or a new one)
  and its outer encryption (a new repository key or one the repository
  uses), created through the service's `vault.create`.
- A paired host's prompts (passed on by this machine's service, their ids
  qualified `<host>/<approvalId>`) sit in the same prompt list beside this
  host's and are answered the same way.
- Pairing on the LAN: the `TomSecretsPairingDiscovery` port
  (`TomSecretsHost.pairingDiscovery`); the Pairing screen announces its open
  window as `_tsm-pair._tcp` with the code's number, and the First run
  wizard finds it by the code alone when the address is left empty (the
  address on this machine's network chosen; none or several found, or no
  mDNS: the address is asked for).
- The Tom UI modules from pub.dev (`tom_ui_support`, `tom_host_ui`,
  `tom_credentials_ui`, `tom_sync_ui`) in place of `tom_reusable_ui` by
  path; no `pubspec_overrides.yaml` any more.
- The shell, the Unlock and claim screens, the vault browser (tree and list
  views), the entry editor with the password generator and TOTP, the Status
  view, and the controllers `TomSecretsServiceConnection` and
  `TomSecretsSession` over the host's ports.
- Overlays and system secrets: the overlay editor (the matrix, overlays
  created, edited and removed in place, "which value does … get?" step by
  step), the vault-aware and uniform views, the Environments screen (the
  keys across the files, the vaults this machine does not serve opened for
  editing through the service) and the Conflicts screen over `TomMergeView`.
- The force-push question: a vault whose branch on GitHub was rewritten
  without a compaction is named on its header and the Status screen, and a
  dialog takes the file on GitHub or merges this copy over it.
- Import, keys and reminders: the Import screen (1Password 1PUX/CSV,
  Enpass JSON/CSV: mapping, preview, import, report, deleting the export),
  the Keys screen (every key with its date, a vault's keys' due date, the
  DP-85 rotation ages), the reminder banner with its snooze and the daily
  notification, and the warning when an offline copy is over a week old.
- Clients and settings: the approval prompt (shown on top, a notification
  while the window is closed), the Clients screen (approvals, the allow list
  with Revoke, pre-approval, the approval code, the audit log) and the
  Settings screen (the device settings through `settings.get` /
  `settings.set`, command-line approvals, screen capture, start at login,
  stopping the service, the shared `tsm.config`).
- Key rotation by hand: from the Keys screen, a vault's master password, its
  key file (new, added or removed) and for a `.tsmx` vault its repository
  key and outer cipher, across every vault of the repository under that
  key; the new keys go into the primary first, the vaults are saved
  re-keyed, the GitHub repositories' history is cut, and copies of the new
  key file and repository key are offered. A rotation whose re-keyed save
  failed is finished from a banner.
- The emergency sheet (BP-37): the vaults with their locators,
  repositories, formats and ciphers, a blank line for the master password,
  and every key file and repository key as a QR code with its key id;
  printed through the host's print path or saved as a PDF, offered in the
  First run wizard and after a key rotation.
- Renewing a GitHub token from the Keys screen: GitHub's new-token page
  opened filled in, the pasted token checked and kept by the service
  (`token.set`), the result, and the page where the old token is deleted.
- Adding or removing a vault's outer encryption from the rotate dialog: the
  vault moved to `.kdbx.tsmx` or `.kdbx` through the service (`vault.move`),
  under a new repository key or one its repository's other vaults use, the
  history cut, a copy of a new key and the emergency sheet offered.
- Rotating this device's approver and approval-link key pairs from the Keys
  screen (`keys.rotate`), with the hosts reached and not reached.
- The Pairing screen, giving side: the pairing window on this machine's LAN
  and VPN addresses for five minutes with its code, addresses, port and
  countdown; once the other device proved the code, the bundle chosen (the
  vaults the primary lists with their key files and repository keys, the
  shared configuration, a GitHub token pasted for that device), sent or
  declined; `pair.record` afterwards; the paired devices (`pair.list`) with
  Revoke (`pair.revoke`). Locking the app closes the window.
- Setting a new desktop up by pairing: the First run wizard's "Pair with
  another desktop" takes the other machine's address and code, receives
  the pairing (nothing stored), shows what it gave, takes the master
  password and sets the machine up from it (`TomSecretsFirstRun.runPaired`),
  the protection step left out; the last step's "Pair another desktop"
  opens the Pairing screen (`tomSecretsShowPairing`). The Pairing screen
  shows IPv6 addresses in brackets and tells a bundle the device refused.
- The First run wizard shows the errors it reports through `fail` (they
  were cleared at once).
- The First run wizard: the primary vault created or opened, local or in a
  GitHub repository, its key file and outer encryption, the machine's
  settings; then the service started and unlocked.
