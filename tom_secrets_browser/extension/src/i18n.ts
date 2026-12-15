// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The extension's texts in the browser's UI language (the WebExtension
// i18n API): `_locales/<lang>/messages.json` (en, the default locale, de,
// fr, es), read through `i18n.getMessage` of the browser's API (the
// `browser ?? chrome` shim, api.ts). The extension runs outside the app and
// cannot read the app's language choice, so it follows the browser's. The
// background, the extension's pages and the content scripts have the API;
// the page-world script (webauthn-page.ts) has none and shows no text.

import { extensionApi } from './api';

/** Looks message [name] up with [substitutions] (`$1` … `$9`); '' when
 *  there is none (the API's own answer for an unknown name). */
export type MessageLookup = (name: string, substitutions?: string[]) => string;

/** The lookup set by [setMessageLookup] (the tests'), else the browser's. */
let installed: MessageLookup | undefined;

/** Sets the lookup [msg] uses instead of the browser's (the tests: the
 *  `en` messages); undefined goes back to the browser's. */
export function setMessageLookup(lookup: MessageLookup | undefined): void {
  installed = lookup;
}

function lookup(): MessageLookup | undefined {
  if (installed) return installed;
  try {
    const i18n = extensionApi().i18n;
    if (i18n) return (name, substitutions) => i18n.getMessage(name, substitutions);
  } catch {
    // No extension API here.
  }
  return undefined;
}

/** Message [name] in the browser's UI language, [substitutions] put in for
 *  its placeholders; the name itself when there is no such message (a
 *  missing text shows as its name, never as nothing). */
export function msg(name: string, ...substitutions: string[]): string {
  const text = lookup()?.(name, substitutions.length > 0 ? substitutions : undefined);
  return text || name;
}

/** The browser's UI language (`de`, `en-US`, ...), or undefined. */
export function uiLanguage(): string | undefined {
  try {
    return extensionApi().i18n?.getUILanguage?.();
  } catch {
    return undefined;
  }
}

/** Fills the texts of one of the extension's static pages: each element
 *  with `data-i18n="<name>"` gets message <name> as its text; the page's
 *  `lang` follows the browser's UI language. */
export function localizePage(doc: Document): void {
  const lang = uiLanguage();
  if (lang) doc.documentElement.lang = lang;
  for (const el of Array.from(doc.querySelectorAll<HTMLElement>('[data-i18n]'))) {
    const name = el.dataset.i18n;
    if (name) el.textContent = msg(name);
  }
}
