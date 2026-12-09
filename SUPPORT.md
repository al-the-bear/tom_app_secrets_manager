# Tom Secrets Manager — Support

Tom Secrets Manager is in development: the releases in the stores are test
releases. Help, questions and bug reports are welcome.

## Getting help

- **Questions and bug reports:** open an issue at
  <https://github.com/al-the-bear/tom_app_secrets_manager/issues>. Say which
  app (desktop, phone, `tsm`) and version, the system, and what you did.
  Never put a password, token or vault file into an issue.
- **E-mail:** <tsm@kyaw.de>.
- **Security problems:** write to <tsm@kyaw.de> rather than opening a public
  issue, so they can be fixed before they are known.

## Documentation

- [The desktop app's user guide](tom_secrets_app/doc/user_guide.md):
  installing, the First run, the vault browser, pairing, sharing, settings,
  troubleshooting.
- [The phone app's user guide](tom_secrets_mobile/doc/user_guide.md):
  setting a phone up, unlocking, autofill, settings.
- [The `tsm` user guide](https://github.com/al-the-bear/tom_secrets_clients/blob/main/clients/dart/tsm/doc/tsm_user_guide.md):
  the command line and the service on servers.
- [The overview](https://github.com/al-the-bear/tom_secrets_manager/blob/main/doc/overview.md):
  how it works and how it protects your secrets.

## Trying it

The first screen of the app offers **Try the demo vault**: a demo vault of
your own in a public repository, opened with one click or tap. Anything
stored there is public; use it to look around, never for real secrets.

## Common questions

- **I forgot my master password.** Nobody can open the vault without it: the
  publisher holds no copy and no key. If you saved the emergency sheet when
  you set the vault up, it holds your key file and repository key, not the
  password.
- **Where are my vaults?** In the GitHub repository (or the folder) you
  chose at the first start, as KDBX files any KeePass app can open with your
  master password.
- **Does the publisher see my data?** No. See the
  [privacy policy](PRIVACY.md).
