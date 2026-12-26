// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The page side (part-browser): form detection (user name by autocomplete,
// type, name and position; a split login; one-time-code fields; open shadow
// roots; hidden and read-only fields left), the fill with the events
// frameworks listen to and the one retry, the content script's list and its
// fill only for its own token, and the list view. Demo data only.

import './messages_shim';

import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';

import {
  barMaxHeight,
  ContentScript,
  frameHeight,
  listMaxHeight,
  listMinHeight,
} from '../src/content';
import { loginFields } from '../src/detect';
import { fillLogin } from '../src/fill';
import { msg } from '../src/i18n';
import type { Candidate } from '../src/messages';
import { reportSize } from '../src/size';
import {
  describeError,
  matchesFilter,
  noHostText,
  noSafariAppText,
  renderBar,
  renderBarOutcome,
  renderList,
  renderSuggestion,
} from '../src/view';
import { fakeApi } from './fakes';

function dom(body: string): Document {
  return new JSDOM(`<!doctype html><body>${body}</body>`, { pretendToBeVisual: true }).window
    .document;
}

test('a login form: the user name before the password', () => {
  const d = dom(`<form>
      <input name="q" type="text">
      <input id="u" name="login" type="text">
      <input id="p" type="password">
    </form>`);
  const f = loginFields(d);
  assert.equal(f.userName?.id, 'u');
  assert.equal(f.password?.id, 'p');
  assert.equal(f.otp, undefined);
});

test('autocomplete wins; a change form fills the current password', () => {
  const d = dom(`<input id="e" autocomplete="username" type="text">
    <input id="new" type="password" autocomplete="new-password">
    <input id="cur" type="password" autocomplete="current-password">`);
  const f = loginFields(d);
  assert.equal(f.userName?.id, 'e');
  assert.equal(f.password?.id, 'cur');
  const signUp = loginFields(
    dom(`<input id="e" autocomplete="username"><input id="n" type="password" autocomplete="new-password">`),
  );
  assert.equal(signUp.password, undefined);
});

test('a split login (user name first), a one-time-code field, hidden fields left', () => {
  const split = loginFields(dom(`<input id="mail" type="email"><input type="hidden" name="x">`));
  assert.equal(split.userName?.id, 'mail');
  assert.equal(split.password, undefined);
  const otp = loginFields(
    dom(`<input id="code" autocomplete="one-time-code">
      <input id="gone" type="password" style="display:none">
      <input id="ro" type="password" readonly>`),
  );
  assert.equal(otp.otp?.id, 'code');
  assert.equal(otp.password, undefined);
});

test('fields inside an open shadow root are found', () => {
  const d = dom('<login-box></login-box>');
  const root = d.querySelector('login-box')!.attachShadow({ mode: 'open' });
  root.innerHTML = '<input id="u" autocomplete="username"><input id="p" type="password">';
  const f = loginFields(d);
  assert.equal(f.userName?.id, 'u');
  assert.equal(f.password?.id, 'p');
});

test('the fill sets the values with input and change events, and types again once when the page cleared a field', async () => {
  const d = dom('<input id="u" autocomplete="username"><input id="p" type="password">');
  const f = loginFields(d);
  const events: string[] = [];
  f.userName!.addEventListener('input', () => events.push('u:input'));
  f.userName!.addEventListener('change', () => events.push('u:change'));
  // A framework that clears a value it did not set itself, once.
  let cleared = false;
  f.password!.addEventListener('change', () => {
    if (!cleared) {
      cleared = true;
      setTimeout(() => (f.password!.value = ''), 0);
    }
  });
  const outcome = await fillLogin(f, { userName: 'demo-user', password: 'demo-pw' }, 30);
  assert.deepEqual(outcome, { userName: true, password: true, totp: false });
  assert.equal(f.userName!.value, 'demo-user');
  assert.equal(f.password!.value, 'demo-pw');
  assert.deepEqual(events.slice(0, 2), ['u:input', 'u:change']);
});

test('the content script opens a list at its field and fills only for its own token', async () => {
  const window = new JSDOM(
    '<!doctype html><body><input id="u" autocomplete="username"><input id="p" type="password"><input id="c" autocomplete="one-time-code"></body>',
    { pretendToBeVisual: true },
  ).window;
  const d = window.document;
  const sent: unknown[] = [];
  const api = fakeApi({
    onSend: (m) => {
      sent.push(m);
      return { token: 'tok', listUrl: 'chrome-extension://x/list.html#tok' };
    },
  });
  const script = new ContentScript(d, api, null);
  script.install();
  assert.equal(await script.openList(), true);
  assert.deepEqual(sent, [
    { op: 'tsm.barPending' },
    { op: 'tsm.openList', otpField: true, newPassword: false },
  ]);
  assert.equal(d.querySelectorAll('tom-secrets-list').length, 1);

  const listener = api.messageListeners[0];
  const ask = (message: unknown) =>
    new Promise((resolve) => listener(message, {}, resolve));
  // Another token fills nothing.
  assert.equal(
    await ask({ op: 'tsm.doFill', token: 'other', values: { userName: 'x', password: 'y' } }),
    null,
  );
  assert.equal((d.getElementById('p') as HTMLInputElement).value, '');
  const outcome = await ask({
    op: 'tsm.doFill',
    token: 'tok',
    values: { userName: 'demo-user', password: 'demo-pw', totp: '123456' },
  });
  assert.deepEqual(outcome, { userName: true, password: true, totp: true });
  assert.equal((d.getElementById('c') as HTMLInputElement).value, '123456');
  assert.equal(d.querySelectorAll('tom-secrets-list').length, 0, 'the list closes after the fill');
});

test('a frame without a login field opens no list', async () => {
  const d = dom('<p>no form</p>');
  const sent: unknown[] = [];
  const script = new ContentScript(d, fakeApi({ onSend: (m) => sent.push(m) }), null);
  assert.equal(await script.openList(), false);
  assert.deepEqual(sent, []);
});

const candidates: Candidate[] = [
  { entryId: 'a/~1', title: 'Mail', userName: 'demo', matchedUrl: 'https://mail.example.com', hasTotp: true },
  { entryId: 'a/~2', title: 'Mail (work)', userName: 'work', matchedUrl: 'https://mail.example.com', hasTotp: false },
  { entryId: 'acme:a/~3', title: 'Mail', userName: 'client', matchedUrl: 'https://mail.example.com', hasTotp: false, realm: 'acme' },
];

test('the view: the logins with Fill and Copy code; the states with what to do', () => {
  const d = dom('<main id="root"></main>');
  const root = d.getElementById('root')!;
  const did: string[] = [];
  const actions = {
    fill: (id: string) => did.push(`fill ${id}`),
    copyCode: (id: string) => did.push(`code ${id}`),
    unlock: () => did.push('unlock'),
    openApp: () => did.push('open'),
    frameSite: () => did.push('frame'),
  };
  renderList(root, { state: 'running', candidates, site: 'mail.example.com' }, actions);
  assert.equal(root.querySelectorAll('li.candidate').length, 3);
  // A further realm's login shows its realm after the title (protocol.md
  // 6.15); the others show none.
  const realms = [...root.querySelectorAll('li.candidate')].map(
    (li) => li.querySelector('.realm')?.textContent ?? null,
  );
  assert.deepEqual(realms, [null, null, 'acme']);
  (root.querySelector('#tsm-fill-a\\/\\~1') as HTMLButtonElement).click();
  (root.querySelector('#tsm-totp-a\\/\\~1') as HTMLButtonElement).click();
  assert.equal(root.querySelector('#tsm-totp-a\\/\\~2'), null);
  assert.deepEqual(did, ['fill a/~1', 'code a/~1']);

  renderList(root, { state: 'locked', candidates: [], site: 's' }, actions);
  (root.querySelector('#tsm-unlock') as HTMLButtonElement).click();
  renderList(root, { state: 'not_running', candidates: [], site: 's' }, actions);
  (root.querySelector('#tsm-open-app') as HTMLButtonElement).click();
  renderList(root, { state: 'running', candidates: [], site: 'shop.example.org', crossSite: 'mail.example.com' }, actions);
  assert.match(root.textContent ?? '', /frame of mail\.example\.com, inside shop\.example\.org/);
  (root.querySelector('#tsm-frame-site') as HTMLButtonElement).click();
  assert.deepEqual(did.slice(2), ['unlock', 'open', 'frame']);
  renderList(root, { state: 'running', candidates: [], site: 's' }, actions);
  assert.match(root.querySelector('#tsm-none')!.textContent ?? '', /approve the browser/);
});

test('the filter matches title, user name and URL', () => {
  assert.equal(matchesFilter(candidates[1], 'work'), true);
  assert.equal(matchesFilter(candidates[0], 'MAIL'), true);
  assert.equal(matchesFilter(candidates[0], 'shop'), false);
  assert.equal(matchesFilter(candidates[0], ''), true);
  assert.equal(matchesFilter(candidates[2], 'ACME'), true);
});

test('the view\'s text: the no-host state is a sentence with where to turn the browser on', () => {
  const noHost = describeError({
    kind: 'unreachable',
    message: 'the browser host is not installed for this browser: turn it on in …',
  });
  assert.equal(noHost, noHostText());
  assert.equal(
    noHost,
    'This browser is not connected to Tom Secrets Manager. In the app, open ' +
      'Settings › Integrations › Browsers and turn this browser on.',
  );
  // Whatever the host's own message says, the list does not show it.
  assert.equal(describeError({ kind: 'unreachable', message: 'the host has ended' }), noHostText());
  assert.equal(
    describeError({ kind: 'unreachable', message: 'x', reason: 'safari_app' }),
    noSafariAppText(),
  );
  for (const text of [noHostText(), noSafariAppText()]) {
    assert.match(text, /^[A-Z]/, 'starts as a sentence');
    assert.match(text, /\.$/, 'ends as a sentence');
  }
  assert.equal(describeError({ kind: 'locked', message: 'x' }), msg('stateLocked'));
  assert.equal(
    describeError({ kind: 'not_running', message: 'x' }),
    msg('stateNotRunning'),
  );

  const d = dom('<main id="root"></main>');
  const root = d.getElementById('root')!;
  renderList(
    root,
    {
      state: 'unreachable',
      candidates: [],
      site: 'mail.example.com',
      error: { kind: 'unreachable', message: 'the browser host is not installed' },
    },
    { fill() {}, copyCode() {}, unlock() {}, openApp() {}, frameSite() {}, close() {} },
  );
  assert.equal(root.querySelector('#tsm-error')!.textContent, noHostText());
  assert.equal(
    root.querySelector('header strong')!.textContent,
    msg('listHeadingLogins', 'mail.example.com'),
  );
  assert.equal(msg('listHeadingLogins', 'mail.example.com'), 'Logins for mail.example.com');
});

test('the view\'s buttons carry their style: the one to choose, the others, the close', () => {
  const d = dom('<main id="root"></main>');
  const root = d.getElementById('root')!;
  const actions = { fill() {}, copyCode() {}, unlock() {}, openApp() {}, frameSite() {}, close() {} };
  const classOf = (id: string) => root.querySelector(`#${id}`)!.className;

  renderList(root, { state: 'locked', candidates: [], site: 's' }, actions);
  assert.equal(root.querySelector('#tsm-state')!.textContent, msg('stateLocked'));
  assert.equal(root.querySelector('#tsm-unlock')!.textContent, msg('buttonUnlock'));
  assert.equal(classOf('tsm-unlock'), 'primary');
  const close = root.querySelector('#tsm-close') as HTMLButtonElement;
  assert.equal(close.className, 'close');
  assert.equal(close.textContent, '×');
  assert.equal(close.getAttribute('aria-label'), msg('closeButton'));

  renderList(root, { state: 'not_running', candidates: [], site: 's' }, actions);
  assert.equal(root.querySelector('#tsm-open-app')!.textContent, msg('buttonOpenApp'));
  assert.equal(classOf('tsm-open-app'), 'primary');

  renderList(root, { state: 'running', candidates, site: 'mail.example.com' }, actions);
  assert.equal(classOf('tsm-fill-a\\/\\~1'), 'fill');
  assert.equal(classOf('tsm-totp-a\\/\\~1'), '', 'a plain, outlined button');

  renderSuggestion(root, 'shop.example.org', 'demo-suggested', { use() {}, another() {}, close() {} });
  assert.equal(classOf('tsm-use-suggestion'), 'primary');
  assert.equal(classOf('tsm-another'), '');
  assert.equal(classOf('tsm-close'), 'close');

  renderBar(root, { site: 'shop.example.org', userName: 'demo', state: 'new' }, {
    save() {},
    notNow() {},
    never() {},
  });
  assert.equal(
    root.querySelector('#tsm-bar-what')!.textContent,
    msg('barSaveUser', 'demo', 'shop.example.org'),
  );
  assert.equal(msg('barSaveUser', 'demo', 'shop.example.org'), 'Save the login demo for shop.example.org?');
  assert.equal(classOf('tsm-bar-save'), 'primary');
  assert.equal(classOf('tsm-bar-not-now'), '');
  assert.equal(classOf('tsm-bar-never'), '');

  renderBarOutcome(root, { kind: 'unreachable', message: 'x' });
  assert.equal(root.querySelector('#tsm-bar-outcome')!.textContent, noHostText());
});

test('the list\'s frame takes the height its content reports, within its limits, for its own token only', async () => {
  assert.equal(frameHeight(20, listMinHeight, listMaxHeight), listMinHeight);
  assert.equal(frameHeight(132.2, listMinHeight, listMaxHeight), 133);
  assert.equal(frameHeight(900, listMinHeight, listMaxHeight), listMaxHeight);
  assert.equal(frameHeight(Number.NaN, listMinHeight, listMaxHeight), listMinHeight);
  assert.equal(listMaxHeight, 300);

  const window = new JSDOM(
    '<!doctype html><body><input id="u" autocomplete="username"><input id="p" type="password"></body>',
    { pretendToBeVisual: true },
  ).window;
  const api = fakeApi({
    onSend: () => ({ token: 'tok', listUrl: 'chrome-extension://x/list.html#tok' }),
  });
  const script = new ContentScript(window.document, api, null);
  script.install();
  const listener = api.messageListeners[0];
  const ask = (message: unknown) => new Promise((resolve) => listener(message, {}, resolve));
  // No list open: nothing to size.
  assert.equal(await ask({ op: 'tsm.sizeList', token: 'tok', height: 90 }), null);
  assert.equal(await script.openList(), true);
  assert.equal(await ask({ op: 'tsm.sizeList', token: 'other', height: 90 }), null);
  assert.deepEqual(await ask({ op: 'tsm.sizeList', token: 'tok', height: 90.4 }), { height: 91 });
  assert.deepEqual(await ask({ op: 'tsm.sizeList', token: 'tok', height: 4000 }), {
    height: listMaxHeight,
  });
  assert.deepEqual(await ask({ op: 'tsm.sizeList', token: 'tok', height: 1 }), {
    height: listMinHeight,
  });
  // The bar is sized the same way, for its own token.
  await ask({ op: 'tsm.showBar', token: 'bar', barUrl: 'chrome-extension://x/bar.html#bar' });
  assert.equal(await ask({ op: 'tsm.sizeBar', token: 'tok', height: 80 }), null);
  assert.deepEqual(await ask({ op: 'tsm.sizeBar', token: 'bar', height: 80 }), { height: 80 });
  assert.deepEqual(await ask({ op: 'tsm.sizeBar', token: 'bar', height: 4000 }), {
    height: barMaxHeight,
  });
});

test('the list page reports its content\'s height once per change', () => {
  const d = dom('<main id="root"><p>x</p></main>');
  const root = d.getElementById('root')!;
  let height = 72.3;
  root.getBoundingClientRect = () => ({ height }) as DOMRect;
  const sent: unknown[] = [];
  let observed: (() => void) | undefined;
  (d.defaultView as unknown as { ResizeObserver: unknown }).ResizeObserver = class {
    constructor(callback: () => void) {
      observed = callback;
    }
    observe(): void {}
  };
  reportSize(fakeApi({ onSend: (m) => sent.push(m) }), 'tok', root);
  assert.deepEqual(sent, [{ op: 'tsm.size', token: 'tok', height: 73 }]);
  observed!();
  assert.equal(sent.length, 1, 'the same height is not sent again');
  height = 140;
  observed!();
  assert.deepEqual(sent[1], { op: 'tsm.size', token: 'tok', height: 140 });
});
