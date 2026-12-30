// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

/// The screens and state of the Tom Secrets Manager's manager app (part-app),
/// shared by the desktop and (phase B) the mobile app. A host implements the
/// ports ([TomSecretsHost]) and runs [TomSecretsApp].
library;

export 'src/app.dart';
export 'src/app_resources.dart';
export 'src/language.dart';
export 'src/widgets/control_location_dialog.dart';
export 'src/screens/server_token_dialog.dart';
export 'src/screens/setup_assistant.dart';
export 'src/widgets/language_picker.dart';
export 'src/screens/attachment_viewer.dart'
    show
        TomSecretsAttachmentKind,
        showTomSecretsAttachment,
        tomSecretsAttachmentKindOf,
        tomSecretsAttachmentTextLimit;
export 'src/host_bridge.dart';
export 'src/ports/desktop_ports.dart';
export 'src/ports/bonsoir_pairing_discovery.dart';
export 'src/ports/pairing_discovery.dart';
export 'src/ports/service_host.dart';
export 'src/screens/approval_prompt.dart';
export 'src/screens/clients_view.dart';
export 'src/screens/grants_view.dart';
export 'src/screens/conflicts_view.dart';
export 'src/screens/entry_editor.dart';
export 'src/screens/environments_view.dart';
export 'src/screens/export_dialog.dart';
export 'src/screens/first_run_wizard.dart';
export 'src/screens/pairing_view.dart';
export 'src/screens/realms_view.dart';
export 'src/screens/serve_realm_dialog.dart';
export 'src/screens/invite_link_opener.dart';
export 'src/state/invite_links.dart';
export 'src/screens/proposals_view.dart';
export 'src/screens/quick_access.dart';
export 'src/screens/renew_token_dialog.dart';
export 'src/screens/rotate_dialog.dart';
export 'src/screens/gate_screens.dart';
export 'src/screens/service_choice_screen.dart';
export 'src/screens/pin_fields.dart';
export 'src/screens/health_view.dart';
export 'src/screens/import_view.dart';
export 'src/screens/keys_view.dart';
export 'src/screens/main_shell.dart';
export 'src/screens/other_builds.dart';
export 'src/screens/new_vault_dialog.dart';
export 'src/screens/overlay_editor.dart';
export 'src/screens/owner_dialogs.dart';
export 'src/screens/owner_view.dart';
export 'src/screens/rewritten_question.dart';
export 'src/screens/settings_view.dart';
export 'src/screens/share_dialogs.dart';
export 'src/screens/relays_section.dart';
export 'src/screens/shared_vaults_view.dart';
export 'src/screens/sharing_view.dart';
export 'src/screens/status_view.dart';
export 'src/screens/vault_browser.dart';
export 'src/state/approval_watch.dart';
export 'src/state/owner_console.dart';
export 'src/state/tenant_keys.dart';
export 'src/state/control_location.dart';
export 'src/state/server_token.dart';
export 'src/state/relay_failure_text.dart';
export 'src/state/text_ref.dart';
export 'src/state/usage_alerts.dart';
export 'src/state/auto_type.dart';
export 'src/state/all_realms.dart';
export 'src/state/autofill.dart';
export 'src/state/clients.dart';
export 'src/state/env_profile_draft.dart';
export 'src/state/conflicts.dart';
export 'src/state/emergency_sheet.dart';
export 'src/state/demo_vault.dart';
export 'src/state/entry_requests.dart';
export 'src/state/qr_reader.dart';
export 'src/state/first_run_model.dart';
export 'src/state/health.dart';
export 'src/state/import_model.dart';
export 'src/state/integrations.dart';
export 'src/state/new_vault.dart';
export 'src/state/os_unlock.dart';
export 'src/state/overlays.dart';
export 'src/state/passkey_vault.dart';
export 'src/state/settings_search.dart';
export 'src/state/scenario_catalogue.dart';
export 'src/state/setup_handoff.dart';
export 'src/state/setup_progress.dart';
export 'src/screens/settings_index.dart';
export 'src/widgets/password_input.dart';
export 'src/widgets/selectable.dart';
export 'src/widgets/set_up_again.dart';
export 'src/widgets/setting_anchor.dart';
export 'src/widgets/split_pane.dart';
export 'src/widgets/settings_search_header.dart';
export 'src/widgets/passkey_vault_dialog.dart';
export 'src/state/pairing_invitation.dart';
export 'src/state/pairing_model.dart';
export 'src/state/proposals.dart';
export 'src/state/refresher.dart';
export 'src/state/relay_settings.dart';
export 'src/state/reminders.dart';
export 'src/state/rotation.dart';
export 'src/state/shares.dart';
export 'src/state/service_choice.dart';
export 'src/state/service_connection.dart';
export 'src/state/session_state.dart';
export 'src/state/stale_login_items.dart';
export 'src/state/token_renewal.dart';
export 'src/state/windows_passkeys.dart';
export 'src/widgets/demo_banner.dart';
export 'src/widgets/device_key_tile.dart';
export 'src/widgets/emergency_sheet_offer.dart';
export 'src/widgets/generator_dialog.dart';
export 'src/widgets/protected_field.dart';
export 'src/widgets/qr_code.dart';
export 'src/widgets/save_progress.dart';
export 'src/widgets/actions.dart';
export 'src/widgets/style.dart';
export 'src/widgets/totp_view.dart';
export 'src/widgets/waiting_save.dart';
