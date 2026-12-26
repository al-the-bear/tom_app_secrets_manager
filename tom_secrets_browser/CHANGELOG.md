# Changelog

## 0.1.0

- **[D]** Fills across realms (protocol.md 6.15): the host passes each
  login's and passkey's `realm` on (`tom_secrets_client` 0.4.5); the
  extension's list shows it as a chip after the title and its filter finds
  it; a further realm's login fills from its realm.

- The extension speaks English, German, French and Spanish, following the
  browser's language (`_locales/<lang>/messages.json`, `default_locale`
  `en`, the manifest's description, title and shortcut as `__MSG_*__`;
  tsm_i18n12). The refusal for a site without a login names Clients ›
  Grants.
  German, French and Spanish are machine-made translations (glossary
  `tom_secrets_ui/lib/resources/glossary.md`), for the user's review.

- The Safari extension is `de.kyaw.tomSecretsApp.safari`
  (`tom_secrets_client` ^0.2.53).
- Clickjacking (tsm_vuln12): a click on a shield, in the list or in the bar
  is acted on only when it is drawn normally, where the extension put it,
  uncovered and not just shown or moved (`src/visibility.ts`; in Chromium
  also IntersectionObserver v2, `src/seen.ts`); a fill goes only into
  visible fields of at least 60 × 16 px; a refusal says why and the list or
  bar stays. The toolbar popup's Fill fills again (its fill was sent with
  the popup's token, which no content script took). `npm run clickjack`
  plays the attacks (`tool/clickjack.mjs`, `--firefox`).

- The extensions served (tsm_vuln3, protocol.md 5.5): the published
  Chromium extension, the Firefox and the Safari extension; the development
  build's id, whose key is public, only by a host compiled with
  `-Dtsm.development=true`. The caller is read with `tom_secrets_client`'s
  `TomSecretsBrowserExtension`; `TomSecretsBrowserCaller.isProducts` takes
  the development switch.

- The in-page list and the bar are as tall as what they show (the list up
  to 300 px), their buttons are styled in light and dark, and the list of
  a browser that is not switched on in the app says "This browser is not
  connected to Tom Secrets Manager. In the app, open Settings ›
  Integrations › Browsers and turn this browser on."

- Safari (part-browser): the extension's Safari build (`dist/safari`,
  Safari 17), carried by the macOS app's Safari Web Extension; its
  background reaches the host through the app's Swift handler
  (`browser.runtime.sendNativeMessage`, one host process per session).
  The host serves the Safari extension's origin
  (`safari-web-extension://com.althebear.tomSecretsApp.safari/`).

- Passkeys (DP-120, protocol.md 5.8): the host's `passkeys`, `passkeyGet`
  and `passkeyCreate` over the service's; the extension takes over a page's
  WebAuthn calls in the page's world (`webauthn.js`, `world: "MAIN"`), lists
  the page's passkeys in its own list, makes the client data with the
  frame's origin from the browser and has the service sign; a new passkey
  is confirmed in the app; the browser's own WebAuthn answers whatever Tom
  Secrets Manager does not. Chrome 111 and Firefox 128 at least.
- The browser extension (`extension/`, part-browser): Manifest V3 for
  Chromium browsers and Firefox from one TypeScript source; the login
  fields found in every frame (open shadow roots too); the list of the
  page's logins in a closed shadow root at the field, opened by the
  shortcut, the context menu or the popup; the fill into the list's own
  frame only, with the events frameworks listen to; a form in a frame of
  another site offered on its own; locked, not running and no host each
  saying what to do. No runtime dependency.
- `match` takes the extension's `wait` (`false`: `locked` at once).
- The browser is approved at its first lookup (the service's browser
  prompt): the list says it is asking meanwhile, and its empty text points
  to the approval.
- Proposals (DP-43): a submitted login the vaults do not hold, or a changed
  password, brings the bar "Save in Tom Secrets Manager?" (Save, Not now,
  Never for this site; also on the page the form led to); the host's new
  `check` tells new, changed and known without answering a value. The
  in-field icons, a suggested password in new-password fields, the
  extension's icons, and the store packages in `dist/packages/`.

- `tsm-browser-host`, the native-messaging host of the Tom Secrets Manager
  browser extension (part-browser): native messaging's framing (32-bit
  length in the machine's byte order, UTF-8 JSON, 1 MB to the browser), the
  caller's origin checked against the product's extensions, and the
  extension's requests `status`, `match`, `fill` (only an entry the page
  matches), `propose` and `openApp` turned into client requests to the
  service; the app started at an entry with `--show-entry`.
