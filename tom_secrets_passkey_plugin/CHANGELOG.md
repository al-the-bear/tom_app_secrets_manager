# Changelog

## 0.1.3

- A failure names its code first (`tsm-passkey-plugin: [<code>] <detail>
  -- <English>`): the app words it in its own language (tsm_i18n12).

## 0.1.2

- Over the C client 0.3.1 (`clients/c/v0.3.1`): on Windows the account of
  the user's system-installed service (`tsm install --system`) answers for
  the user too.

## 0.1.1

- Over the C client 0.3.0 (`clients/c/v0.3.0`), which checks before it
  sends anything that the process answering on the service's port runs as
  this user (protocol.md 3.3); a process of another user there is refused
  (`TSM_ERR_SERVICE_UNTRUSTED`, reported like any other failure).

## 0.1.0

- The Windows 11 passkey plugin `tsm-passkey-plugin.exe`: the COM server
  Windows starts with `-PluginActivated` (`IPluginAuthenticator`:
  `MakeCredential`, `GetAssertion`, `CancelOperation`, `GetLockStatus`),
  every request's signature verified with the operation-signing key, CTAP2
  decoded and encoded by `webauthn.dll` (its functions loaded with
  `GetProcAddress`), the service asked with `passkeys`, `passkeyGet` and
  `passkeyCreate` (protocol.md 5.8) through the C client; never a key.
- The commands the app runs: `--register`, `--unregister`, `--state`,
  `--sync-credentials` (the passkeys' names Windows lists).
