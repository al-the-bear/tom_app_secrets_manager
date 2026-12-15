// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// An updated extension in a page that was open before the update: the old
// build's content script stays in the page with its extension gone (its
// shield does nothing). The new one starts beside it; the old one, finding
// its extension gone, takes its icons and its watching away. A page firing
// the same event does not switch a live content script off.

import './messages_shim';

import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';

import { ContentScript, contentStartedEvent } from '../src/content';
import { fakeApi } from './fakes';

function page(): JSDOM {
  return new JSDOM(
    '<form><input id="u" autocomplete="username"><input id="p" type="password"></form>',
    { url: 'https://login.example.com/' },
  );
}

test('an orphaned older content script gives way to the new one', async () => {
  const w = page().window;
  const d = w.document;
  const oldApi = fakeApi();
  const old = new ContentScript(d, oldApi, null);
  old.install();
  assert.equal(d.querySelectorAll('tom-secrets-icon').length, 2);
  // The extension was updated: the old build's runtime is gone.
  (oldApi.runtime as { id: string | undefined }).id = undefined;
  const fresh = new ContentScript(d, fakeApi(), null);
  fresh.install();
  assert.equal(old.retired, true);
  assert.equal(fresh.retired, false);
  // Only the new build's icons are in the page.
  assert.equal(d.querySelectorAll('tom-secrets-icon').length, 2);
  // The old one does not put its icons back when the page changes.
  d.body.appendChild(d.createElement('div'));
  await new Promise((r) => setTimeout(r, 250));
  assert.equal(d.querySelectorAll('tom-secrets-icon').length, 2);
});

test('the page firing the event does not switch a live content script off', () => {
  const w = page().window;
  const d = w.document;
  const live = new ContentScript(d, fakeApi(), null);
  live.install();
  d.dispatchEvent(new w.CustomEvent(contentStartedEvent));
  assert.equal(live.retired, false);
  assert.equal(d.querySelectorAll('tom-secrets-icon').length, 2);
});
