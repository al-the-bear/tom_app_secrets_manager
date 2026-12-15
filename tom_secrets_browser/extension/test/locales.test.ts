// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The extension's texts per language (`_locales/`, the WebExtension i18n
// API): every locale has exactly the `en` messages with the same
// placeholders; every message the code, the static pages and the manifests
// name exists, and every message is named somewhere; the product's name is
// never translated; the manifest's default locale; a page in another
// language.

import './messages_shim';

import { strict as assert } from 'node:assert';
import { readdirSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';

import { localizePage, msg } from '../src/i18n';
import { manifest } from '../src/manifest';
import { renderBar } from '../src/view';
import {
  extensionRoot,
  getMessageFrom,
  installMessages,
  loadMessages,
  locales,
  type MessageEntry,
} from './messages_shim';

const en = loadMessages('en');
const families = ['chromium', 'firefox', 'safari'] as const;

/** The `$NAME$` placeholders [message] uses, lower case, sorted. */
function usedPlaceholders(message: string): string[] {
  return [...message.matchAll(/\$([A-Za-z0-9_@]+)\$/g)].map((m) => m[1].toLowerCase()).sort();
}

/** The placeholders [entry] declares: name (lower case) → content. */
function declared(entry: MessageEntry): Record<string, string> {
  return Object.fromEntries(
    Object.entries(entry.placeholders ?? {}).map(([k, v]) => [k.toLowerCase(), v.content]),
  );
}

/** The message names the sources name: `msg('<name>'` in src/, `data-i18n`
 *  in static/, `__MSG_<name>__` in every family's manifest. */
function namedMessages(): Set<string> {
  const names = new Set<string>();
  const src = join(extensionRoot, 'src');
  for (const file of readdirSync(src).filter((f) => f.endsWith('.ts'))) {
    const text = readFileSync(join(src, file), 'utf8');
    for (const m of text.matchAll(/\bmsg\(\s*'([A-Za-z0-9_]+)'/g)) names.add(m[1]);
  }
  const statics = join(extensionRoot, 'static');
  for (const file of readdirSync(statics).filter((f) => f.endsWith('.html'))) {
    const text = readFileSync(join(statics, file), 'utf8');
    for (const m of text.matchAll(/data-i18n="([A-Za-z0-9_]+)"/g)) names.add(m[1]);
  }
  for (const family of families) {
    const text = JSON.stringify(manifest(family, '0.1.0'));
    for (const m of text.matchAll(/__MSG_([A-Za-z0-9_]+)__/g)) names.add(m[1]);
  }
  return names;
}

test('the locales: en (the default), de, fr, es', () => {
  assert.deepEqual(locales(), ['de', 'en', 'es', 'fr']);
  for (const family of families) {
    assert.equal(manifest(family, '0.1.0').default_locale, 'en', family);
  }
});

test('every locale has exactly the en messages, with the same placeholders', () => {
  const names = Object.keys(en).sort();
  for (const name of names) {
    assert.match(name, /^[A-Za-z0-9_]+$/, `a name the i18n API takes: ${name}`);
    assert.ok(en[name].description, `en ${name} says what it is for`);
  }
  for (const locale of locales()) {
    const messages = loadMessages(locale);
    assert.deepEqual(Object.keys(messages).sort(), names, `${locale}: the en names`);
    for (const name of names) {
      const entry = messages[name];
      assert.equal(typeof entry.message, 'string', `${locale} ${name}`);
      assert.ok(entry.message.trim().length > 0, `${locale} ${name}: not empty`);
      assert.deepEqual(declared(entry), declared(en[name]), `${locale} ${name}: the placeholders`);
      const placeholders = Object.keys(declared(entry)).sort();
      assert.deepEqual(
        [...new Set(usedPlaceholders(entry.message))],
        placeholders,
        `${locale} ${name}: every placeholder used, none undeclared`,
      );
    }
  }
});

test('the product\'s name is never translated; the description fits the stores', () => {
  for (const locale of locales()) {
    const messages = loadMessages(locale);
    for (const [name, entry] of Object.entries(en)) {
      if (entry.message.includes('Tom Secrets Manager')) {
        assert.ok(
          messages[name].message.includes('Tom Secrets Manager'),
          `${locale} ${name} names Tom Secrets Manager`,
        );
      }
    }
    assert.ok(
      messages.extensionDescription.message.length <= 132,
      `${locale}: the description in at most 132 characters`,
    );
  }
});

test('every message named in the code, the pages and the manifests exists, and every message is named', () => {
  const named = namedMessages();
  for (const name of named) assert.ok(name in en, `en has ${name}`);
  for (const name of Object.keys(en)) assert.ok(named.has(name), `${name} is used`);
});

test('the lookup puts the substitutions in; an unknown name shows as its name', () => {
  assert.equal(msg('crossSiteText', 'a.example', 'b.example'), 'The login form is in a frame of a.example, inside b.example.');
  assert.equal(msg('noSuchMessage'), 'noSuchMessage');
  const lookup = getMessageFrom({
    m: { message: 'Pay $$5 to $WHO$', placeholders: { who: { content: '$1' } } },
  });
  assert.equal(lookup('M', ['$1 Bob']), 'Pay $5 to $1 Bob');
});

test('another language: the bar and a static page in German', () => {
  try {
    installMessages('de');
    const d = new JSDOM('<!doctype html><body><main id="root"></main></body>').window.document;
    const root = d.getElementById('root')!;
    renderBar(root, { site: 'shop.example.org', userName: 'demo', state: 'new' }, {
      save() {},
      notNow() {},
      never() {},
    });
    assert.equal(root.querySelector('#tsm-bar-title')!.textContent, 'In Tom Secrets Manager speichern?');
    assert.equal(root.querySelector('#tsm-bar-what')!.textContent, 'Den Login demo für shop.example.org speichern?');
    assert.equal(root.querySelector('#tsm-bar-save')!.textContent, 'Speichern');
    assert.equal(root.querySelector('#tsm-bar-not-now')!.textContent, 'Nicht jetzt');
    assert.equal(root.querySelector('#tsm-bar-never')!.textContent, 'Nie für diese Website');

    const html = readFileSync(join(extensionRoot, 'static', 'list.html'), 'utf8');
    const page = new JSDOM(html).window.document;
    localizePage(page);
    assert.match(page.getElementById('tsm-asking')!.textContent ?? '', /^Tom Secrets Manager wird gefragt/);
  } finally {
    installMessages('en');
  }
});
