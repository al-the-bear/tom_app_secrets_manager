// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The browser's `i18n.getMessage` for the tests, over the extension's own
// `_locales/<lang>/messages.json`: importing this file sets the `en`
// messages as the lookup of src/i18n.ts, so the code under test shows the
// texts the browser would show with an English UI.

import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';

import { type MessageLookup, setMessageLookup } from '../src/i18n';

/** One message of a messages.json. */
export interface MessageEntry {
  message: string;
  description?: string;
  placeholders?: Record<string, { content: string; example?: string }>;
}

/** The extension's folder (the tests run from build/test/). */
export const extensionRoot = join(__dirname, '..', '..');

/** The locales the extension has (`_locales/<lang>/`). */
export function locales(): string[] {
  return readdirSync(join(extensionRoot, '_locales')).sort();
}

/** The messages of [locale]. */
export function loadMessages(locale: string): Record<string, MessageEntry> {
  return JSON.parse(
    readFileSync(join(extensionRoot, '_locales', locale, 'messages.json'), 'utf8'),
  ) as Record<string, MessageEntry>;
}

/** `i18n.getMessage` over [messages], as the browsers answer it: names and
 *  placeholder names in any case, a placeholder's content with `$1` … `$9`
 *  put in, `$$` a dollar sign; '' for an unknown name. */
export function getMessageFrom(messages: Record<string, MessageEntry>): MessageLookup {
  const byName = new Map(Object.entries(messages).map(([k, v]) => [k.toLowerCase(), v]));
  return (name, substitutions = []) => {
    const entry = byName.get(name.toLowerCase());
    if (!entry) return '';
    const placeholders = new Map(
      Object.entries(entry.placeholders ?? {}).map(([k, v]) => [k.toLowerCase(), v.content]),
    );
    const withPlaceholders = entry.message.replace(
      /\$([A-Za-z0-9_@]+)\$/g,
      (whole, p: string) => placeholders.get(p.toLowerCase()) ?? whole,
    );
    return withPlaceholders.replace(/\$(\$|[1-9])/g, (_, c: string) =>
      c === '$' ? '$' : (substitutions[Number(c) - 1] ?? ''),
    );
  };
}

/** Sets [locale]'s messages as the lookup of src/i18n.ts. */
export function installMessages(locale = 'en'): MessageLookup {
  const lookup = getMessageFrom(loadMessages(locale));
  setMessageLookup(lookup);
  return lookup;
}

installMessages('en');
