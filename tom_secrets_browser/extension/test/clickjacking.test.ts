// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The checks against DOM-based clickjacking (visibility.ts): a page that
// hides, fades, filters, covers or moves the extension's shield, list or
// bar, or hides the fields, gets nothing done; the content script refuses
// and says why; the background passes the refusal back and keeps the list
// and the bar for another try; a fill from the toolbar popup checks only
// the fields. The pages' layouts are given by fake probes (jsdom draws
// nothing); tool/clickjack.mjs plays the same attacks in Chromium and
// Firefox. Demo data only.

import './messages_shim';

import { strict as assert } from 'node:assert';
import { test } from 'node:test';
import { JSDOM } from 'jsdom';

import { Background } from '../src/background';
import { ContentScript } from '../src/content';
import {
  armDelayMs,
  clickProblem,
  coverProblem,
  drawnProblem,
  fieldProblem,
  filterProblem,
  type Probe,
  transformProblem,
} from '../src/visibility';
import { contentSender, FakeHost, fakeApi, pageSender } from './fakes';

/** A computed style with the normal values, [overrides] on top. */
function styleOf(overrides: Record<string, string> = {}): CSSStyleDeclaration {
  return {
    display: 'block',
    visibility: 'visible',
    opacity: '1',
    filter: 'none',
    clipPath: 'none',
    maskImage: 'none',
    mixBlendMode: 'normal',
    transform: 'none',
    position: 'static',
    zIndex: 'auto',
    ...overrides,
  } as unknown as CSSStyleDeclaration;
}

type Box = { left: number; top: number; width: number; height: number };
const rectOf = (b: Box): DOMRectReadOnly =>
  ({
    ...b,
    x: b.left,
    y: b.top,
    right: b.left + b.width,
    bottom: b.top + b.height,
    toJSON: () => b,
  }) as DOMRectReadOnly;

/** A fake probe: styles and boxes per element, the topmost element at a
 *  point from [top], a 1000 × 700 viewport, the time [now]. */
function probeOf(
  styles: Map<Element, Record<string, string>>,
  boxes: Map<Element, Box>,
  top: (x: number, y: number) => Element[],
  now = 10_000,
): Probe {
  return {
    style: (el) => styleOf(styles.get(el)),
    rect: (el) => rectOf(boxes.get(el) ?? { left: 0, top: 0, width: 0, height: 0 }),
    at: top,
    viewport: () => ({ width: 1000, height: 700 }),
    now: () => now,
  };
}

function page(body: string): Document {
  return new JSDOM(`<!doctype html><body>${body}</body>`).window.document;
}

test('filters and transforms: the ones that hide or shrink are refused; a '
  + 'dark mode\'s colour filters and a translation are not', () => {
  assert.equal(filterProblem('none'), undefined);
  assert.equal(filterProblem('invert(0.9) hue-rotate(180deg)'), undefined);
  assert.equal(filterProblem('brightness(1.1) contrast(0.9)'), undefined);
  assert.ok(filterProblem('opacity(0)'));
  assert.ok(filterProblem('opacity(50%)'));
  assert.ok(filterProblem('brightness(0)'));
  assert.ok(filterProblem('blur(4px)'));
  assert.ok(filterProblem('url(#hide)'));
  assert.equal(transformProblem('none'), undefined);
  assert.equal(transformProblem('matrix(1, 0, 0, 1, 40, 12)'), undefined);
  assert.ok(transformProblem('matrix(0.01, 0, 0, 0.01, 0, 0)'));
  assert.ok(transformProblem('matrix(0.7, 0.7, -0.7, 0.7, 0, 0)'), 'turned');
  assert.ok(transformProblem('matrix3d(1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)'));
});

test('drawn normally: an ancestor\'s opacity counts, multiplied; the host '
  + 'of a closed shadow root counts for what is inside', () => {
  const d = page('<div id="outer"><div id="inner"></div></div>');
  const outer = d.getElementById('outer')!;
  const inner = d.getElementById('inner')!;
  const styles = new Map<Element, Record<string, string>>();
  const probe = probeOf(styles, new Map(), () => []);
  assert.equal(drawnProblem(inner, probe), undefined);
  styles.set(outer, { opacity: '0.97' });
  styles.set(inner, { opacity: '0.97' });
  assert.match(drawnProblem(inner, probe) ?? '', /opacity 0\.94/);
  styles.set(outer, { filter: 'opacity(0)' });
  styles.set(inner, {});
  assert.match(drawnProblem(inner, probe) ?? '', /filter/);

  const host = d.createElement('tom-secrets-list');
  const frame = d.createElement('iframe');
  host.attachShadow({ mode: 'closed' }).appendChild(frame);
  d.body.appendChild(host);
  styles.set(outer, {});
  styles.set(host, { mixBlendMode: 'multiply' });
  assert.match(drawnProblem(frame, probe) ?? '', /mix-blend-mode/);
});

/** The list as the content script puts it: its frame in a closed shadow
 *  root at (100, 200), 340 × 120, and hit-testing answering its host. */
function listPage() {
  const d = page('<p>page</p>');
  const host = d.createElement('tom-secrets-list');
  const frame = d.createElement('iframe');
  host.attachShadow({ mode: 'closed' }).appendChild(frame);
  d.body.appendChild(host);
  const place = { left: 100, top: 200, width: 340, height: 120 };
  const styles = new Map<Element, Record<string, string>>([
    [host, { position: 'absolute', zIndex: '2147483647' }],
  ]);
  const boxes = new Map<Element, Box>([[frame, place]]);
  let hits: Element[] = [host];
  const probe = probeOf(styles, boxes, () => hits);
  return {
    d,
    host,
    frame,
    place,
    styles,
    boxes,
    probe,
    hit: (h: Element[]) => {
      hits = h;
    },
  };
}

test('a click in the list is taken only when it is shown where the '
  + 'extension put it, uncovered, and not just shown or moved', () => {
  const l = listPage();
  const at = 10_000 - armDelayMs - 1;
  const check = (changedAt = at, own: ReadonlySet<Element> = new Set()) =>
    clickProblem(l.frame, l.host, l.probe, l.d, l.place, changedAt, own);
  assert.equal(check(), undefined, 'shown as it should be');
  assert.match(check(10_000 - 100) ?? '', /just shown or moved/);
  l.styles.set(l.host, { position: 'absolute', zIndex: '2147483647', opacity: '0' });
  assert.match(check() ?? '', /opacity/);
  l.styles.set(l.host, { position: 'absolute', zIndex: '2147483647' });
  l.boxes.set(l.frame, { ...l.place, left: 400 });
  assert.match(check() ?? '', /moved or resized/);
  l.boxes.set(l.frame, { ...l.place, top: 680 });
  assert.match(check() ?? '', /moved/);

  // Mostly outside the window (half of it inside still counts as shown).
  const low = { ...l.place, top: 650 };
  l.boxes.set(l.frame, low);
  assert.match(
    clickProblem(l.frame, l.host, l.probe, l.d, low, at) ?? '',
    /outside the window/,
  );
  l.boxes.set(l.frame, l.place);

  // A cover that takes the clicks.
  const cover = l.d.createElement('div');
  l.d.body.appendChild(cover);
  l.hit([cover, l.host]);
  assert.match(check() ?? '', /covered by div/);
  l.hit([l.host]);

  // A cover that lets them through (pointer-events: none, which
  // hit-testing does not see), painted above the list.
  l.styles.set(cover, { position: 'absolute', zIndex: '2147483647' });
  l.boxes.set(cover, { left: 90, top: 190, width: 400, height: 400 });
  assert.match(check() ?? '', /covered by div/);
  // Below the list (a lower z-index, or earlier in the document) it is no
  // cover; nor is one of the extension's own elements, by identity: a page
  // element named like one still counts.
  l.styles.set(cover, { position: 'absolute', zIndex: '10' });
  assert.equal(check(), undefined);
  l.styles.set(cover, { position: 'absolute', zIndex: '2147483647' });
  assert.equal(check(at, new Set([cover])), undefined);
  const copied = l.d.createElement('tom-secrets-icon');
  l.d.body.appendChild(copied);
  l.styles.set(cover, {});
  l.styles.set(copied, { position: 'fixed', zIndex: '2147483647' });
  l.boxes.set(copied, { left: 0, top: 0, width: 1000, height: 700 });
  assert.match(check() ?? '', /covered by tom-secrets-icon/);
  // An invisible "cover" covers nothing.
  l.styles.set(copied, { position: 'fixed', zIndex: '2147483647', opacity: '0' });
  assert.equal(check(), undefined);
  assert.equal(coverProblem(l.host, l.probe.rect(l.frame), l.probe, l.d), undefined);
});

test('a field is filled only when it can be seen: drawn normally, at least '
  + 'the shield\'s 60 × 16 px, in the window, the topmost element at its '
  + 'centre (the extension\'s own list looked through)', () => {
  const d = page('<input id="f" type="password"><div id="over"></div>');
  const field = d.getElementById('f') as HTMLInputElement;
  const over = d.getElementById('over')!;
  const list = d.createElement('tom-secrets-list');
  d.body.appendChild(list);
  const styles = new Map<Element, Record<string, string>>();
  const boxes = new Map<Element, Box>([[field, { left: 20, top: 30, width: 200, height: 32 }]]);
  let hits: Element[] = [field];
  const probe = probeOf(styles, boxes, () => hits);
  assert.equal(fieldProblem(field, probe), undefined);
  boxes.set(field, { left: 20, top: 30, width: 59, height: 32 });
  assert.match(fieldProblem(field, probe) ?? '', /59 × 32/);
  boxes.set(field, { left: 20, top: 30, width: 60, height: 16 });
  assert.equal(fieldProblem(field, probe), undefined);
  boxes.set(field, { left: 20, top: -200, width: 200, height: 32 });
  assert.match(fieldProblem(field, probe) ?? '', /outside the window/);
  boxes.set(field, { left: 20, top: 30, width: 200, height: 32 });
  styles.set(field, { opacity: '0' });
  assert.match(fieldProblem(field, probe) ?? '', /opacity/);
  styles.set(field, {});
  hits = [over, field];
  assert.match(fieldProblem(field, probe) ?? '', /covered by div/);
  hits = [list, field];
  assert.match(fieldProblem(field, probe) ?? '', /covered by tom-secrets-list/);
  assert.equal(fieldProblem(field, probe, new Set([list])), undefined);
});

/** A content script whose probe says the page made everything transparent. */
function fadedScript(body: string) {
  const window = new JSDOM(`<!doctype html><body>${body}</body>`, { pretendToBeVisual: true })
    .window;
  const d = window.document;
  const api = fakeApi({
    onSend: () => ({ token: 'tok', listUrl: 'chrome-extension://x/list.html#tok' }),
  });
  let clock = 10_000;
  const probe: Probe = {
    style: () => styleOf({ opacity: '0' }),
    rect: () => rectOf({ left: 0, top: 0, width: 300, height: 40 }),
    at: () => [],
    viewport: () => ({ width: 1000, height: 700 }),
    now: () => clock,
  };
  const script = new ContentScript(d, api, probe);
  script.install();
  const listener = api.messageListeners[0];
  // Each answer a second later: past the arming delay.
  const ask = (message: unknown) => {
    clock += 1000;
    return new Promise((resolve) => listener(message, {}, resolve));
  };
  return { d, script, ask };
}

test('the content script: a list the page faded fills nothing and says why; '
  + 'the list stays; a fill from the toolbar popup checks only the fields', async () => {
  const { d, script, ask } = fadedScript(
    '<input id="u" autocomplete="username"><input id="p" type="password">',
  );
  assert.equal(await script.openList(), true);
  const refused = (await ask({
    op: 'tsm.doFill',
    token: 'tok',
    values: { userName: 'demo-user', password: 'demo-pw' },
  })) as { refused?: string };
  assert.match(refused.refused ?? '', /Nothing was done: this list was not shown as it should be/);
  assert.equal((d.getElementById('p') as HTMLInputElement).value, '');
  assert.equal(d.querySelectorAll('tom-secrets-list').length, 1, 'the list stays');
  assert.match(
    ((await ask({ op: 'tsm.checkList', token: 'tok' })) as { refused?: string }).refused ?? '',
    /opacity/,
  );
  // The popup is the browser's own: no list to check, but the fields are
  // still hidden here.
  const popup = (await ask({
    op: 'tsm.doFill',
    token: 'popup-token',
    popup: true,
    values: { userName: 'demo-user', password: 'demo-pw' },
  })) as { refused?: string };
  assert.match(popup.refused ?? '', /the page's user name field is hidden/);
  assert.equal((d.getElementById('u') as HTMLInputElement).value, '');
});

test('the content script: the new-password suggestion and the bar are '
  + 'checked the same way', async () => {
  const { d, script, ask } = fadedScript(
    '<input id="u" autocomplete="username"><input id="n" type="password" autocomplete="new-password">',
  );
  assert.equal(await script.openList(undefined, true), true);
  const refused = (await ask({ op: 'tsm.doFillNew', token: 'tok', password: 'Xx9!' })) as {
    refused?: string;
  };
  assert.match(refused.refused ?? '', /Nothing was done/);
  assert.equal((d.getElementById('n') as HTMLInputElement).value, '');
  await ask({ op: 'tsm.showBar', token: 'bar', barUrl: 'chrome-extension://x/bar.html#bar' });
  assert.match(
    ((await ask({ op: 'tsm.checkBar', token: 'bar' })) as { refused?: string }).refused ?? '',
    /the bar was not shown as it should be/,
  );
  assert.equal(await ask({ op: 'tsm.checkBar', token: 'other' }), null);
});

function background(toContent: (m: { op: string }) => unknown) {
  const host = new FakeHost((r) => {
    switch (r.op) {
      case 'status':
        return { state: 'running' };
      case 'match':
        return { candidates: [{ entryId: 'team/~01', title: 'Mail', userName: 'demo-user', matchedUrl: 'https://mail.example.com', hasTotp: true }] };
      case 'fill':
        return { userName: 'demo-user', password: 'demo-mail-pw', totp: '123456' };
      case 'check':
        return { state: 'new' };
      case 'propose':
        return { accepted: true, known: false };
      default:
        return { error: { kind: 'malformed', message: 'no' } };
    }
  });
  const api = fakeApi({
    activeTab: { id: 7, url: 'https://mail.example.com/login' },
    toContent: (m) => toContent(m as { op: string }),
  });
  let n = 0;
  const bg = new Background(api, host.connect, () => 1000, () => `token-${++n}`);
  bg.install();
  return { bg, api, host };
}

test('the background: a refused fill or code goes back to the list, which '
  + 'stays for another try; the popup\'s fill is marked as the popup\'s', async () => {
  let refuse = true;
  const { bg, api, host } = background((m) =>
    refuse
      ? { refused: `refused: ${m.op}` }
      : m.op === 'tsm.checkList'
        ? { ok: true }
        : { userName: true, password: true, totp: false },
  );
  const opened = (await bg.handle(
    { op: 'tsm.openList', otpField: false },
    contentSender('https://mail.example.com/login'),
  )) as { token: string };
  const fill = { op: 'tsm.fill' as const, token: opened.token, entryId: 'team/~01' };
  assert.deepEqual(await bg.handle(fill, pageSender('list.html')), {
    refused: 'refused: tsm.doFill',
  });
  const code = { op: 'tsm.totp' as const, token: opened.token, entryId: 'team/~01' };
  assert.deepEqual(await bg.handle(code, pageSender('list.html')), {
    refused: 'refused: tsm.checkList',
  });
  assert.equal(
    host.requests.filter((r) => r.op === 'fill').length,
    1,
    'the code is not even fetched for a list the page hid',
  );
  refuse = false;
  assert.deepEqual(await bg.handle(code, pageSender('list.html')), { totp: '123456' });
  const filled = (await bg.handle(fill, pageSender('list.html'))) as { filled?: boolean };
  assert.equal(filled.filled, true, 'the list stayed for another try');

  const popup = (await bg.handle({ op: 'tsm.popup' }, pageSender('popup.html'))) as {
    token: string;
  };
  await bg.handle({ op: 'tsm.fill', token: popup.token, entryId: 'team/~01' }, pageSender('popup.html'));
  const sent = api.sentToTabs.at(-1)!.message as { op: string; popup?: boolean };
  assert.equal(sent.op, 'tsm.doFill');
  assert.equal(sent.popup, true);
});

test('the background: Save in a bar the page hid proposes nothing and keeps '
  + 'the login for another try', async () => {
  let covered = true;
  const { bg, host } = background((m) =>
    m.op === 'tsm.checkBar'
      ? covered
        ? { refused: 'Nothing was done: the bar was not shown as it should be (opacity 0.00).' }
        : { ok: true }
      : { shown: true },
  );
  const page = 'https://mail.example.com/login';
  await bg.handle(
    { op: 'tsm.captured', userName: 'demo-user', password: 'demo-new-pw', change: false },
    contentSender(page, 0, page),
  );
  const save = { op: 'tsm.barAnswer' as const, token: 'token-1', answer: 'save' as const };
  const first = (await bg.handle(save, pageSender('bar.html'))) as {
    error?: { kind: string; message: string };
  };
  assert.equal(first.error?.kind, 'covered');
  assert.match(first.error?.message ?? '', /opacity/);
  assert.equal(host.requests.some((r) => r.op === 'propose'), false);
  covered = false;
  const second = (await bg.handle(save, pageSender('bar.html'))) as { proposed?: boolean };
  assert.equal(second.proposed, true);
});

test('the frame\'s own view (IntersectionObserver v2): what the browser '
  + 'reports, nothing where it reports nothing', async () => {
  const { watchSeen } = await import('../src/seen');
  const plain = new JSDOM('<!doctype html><body></body>').window.document;
  assert.equal(watchSeen(plain)(), undefined, 'no observer: undecided');

  const d = new JSDOM('<!doctype html><body></body>').window.document;
  let report: ((entries: unknown[]) => void) | undefined;
  let options: Record<string, unknown> | undefined;
  (d.defaultView as unknown as Record<string, unknown>).IntersectionObserver = class {
    constructor(cb: (entries: unknown[]) => void, o: Record<string, unknown>) {
      report = cb;
      options = o;
    }
    observe(): void {}
  };
  const seen = watchSeen(d);
  assert.equal(options?.trackVisibility, true);
  assert.equal(seen(), undefined, 'before the first report');
  report!([{ isVisible: false }]);
  assert.equal(seen(), false);
  report!([{ isVisible: true }]);
  assert.equal(seen(), true);
  report!([{}]);
  assert.equal(seen(), undefined, 'a browser without visibility tracking');
});
