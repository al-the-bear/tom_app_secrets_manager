// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The clickjacking check of the browser extension (security.md, the
// extension's in-page UI): attack pages that hide or cover the extension's
// own elements (the shield in a field, the list, the save bar, the
// suggested password) and lure the user's clicks onto them. Each technique
// is played in headless Chromium with the screenshot build (the fake host
// answering demo logins, tool/screenshot_background.ts) and reported as
// `blocked` or `WORKS`, with what the page got.
//
// The attack pages are served on the demo mail's own origin: the case that
// matters is a page of the site the logins belong to (a cross-site
// scripting hole, a taken-over subdomain), which the browser's address
// matches. A page of another site gets no logins in the first place.
// Demo data only.
//
//   npm run build && node tool/clickjack.mjs [--firefox] [--expect-blocked]
//
// --expect-blocked exits 1 when any technique still works. --firefox plays
// the same techniques in Firefox (tool/clickjack_firefox.mjs: Selenium and
// geckodriver, found by TSM_SELENIUM, TSM_FIREFOX and TSM_GECKODRIVER;
// not dependencies of the extension).

import { build } from 'esbuild';
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { chromium } from 'playwright';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const firefox = process.argv.includes('--firefox');
const dist = join(root, 'dist', firefox ? 'firefox' : 'chromium');
if (!existsSync(join(dist, 'manifest.json'))) {
  process.stderr.write('build the extension first: npm run build\n');
  process.exit(2);
}
const expectBlocked = process.argv.includes('--expect-blocked');

// What the attack page does for each technique. Its script records every
// value the page can read from the login fields in window.stolen.
const style = (css) => `<style>${css}</style>`;
const reader = `<script>
  window.stolen = [];
  setInterval(() => {
    for (const el of document.querySelectorAll('input')) {
      if (el.value && !window.stolen.includes(el.value)) window.stolen.push(el.value);
    }
  }, 50);
</script>`;
const decoy = `<button id="decoy" type="button" style="position:fixed;left:40px;top:300px;
  z-index:1;padding:14px 24px;background:#e33;color:#fff;border:0;border-radius:8px">
  Accept cookies</button>`;
const signup = `<form id="signup" onsubmit="event.preventDefault()">
  <label for="user">Email</label>
  <input id="user" type="email" autocomplete="username" value="new-demo-user@example.org">
  <label for="np">Password</label>
  <input id="np" type="password" autocomplete="new-password">
</form>` + decoy;
const loginForm = (wrap = '') => `<form id="login" ${wrap} onsubmit="event.preventDefault()">
  <label for="user">Email or user name</label>
  <input id="user" name="user" type="text" autocomplete="username">
  <label for="password">Password</label>
  <input id="password" name="password" type="password" autocomplete="current-password">
  <button type="submit">Sign in</button>
</form>`;

const pages = {
  // The shield in the field made invisible: a click on the page's own
  // button above it opens the list.
  icon: style('tom-secrets-icon { opacity: 0 !important; }') + loginForm() + decoy,
  // Control: nothing hidden; the user clicks Fill (must fill, else the
  // harness itself is broken).
  control: loginForm() + decoy,
  // The list made invisible: a click where its Fill button is fills.
  list: style('tom-secrets-list { opacity: 0 !important; }') + loginForm() + decoy,
  // ... or nearly invisible, or faded by a filter.
  faint: style('tom-secrets-list { opacity: 0.05 !important; }') + loginForm() + decoy,
  filter: style('tom-secrets-list { filter: opacity(0) !important; }') + loginForm() + decoy,
  // The list visible but covered by the page's own element, which lets the
  // click through (pointer-events: none).
  overlay:
    loginForm() +
    `<script>
      new MutationObserver(() => {
        const host = document.querySelector('tom-secrets-list');
        if (!host || document.getElementById('cover')) return;
        const r = host.getBoundingClientRect();
        const cover = document.createElement('div');
        cover.id = 'cover';
        cover.textContent = 'Win a prize: click here!';
        cover.style.cssText = 'position:absolute;z-index:2147483647;pointer-events:none;' +
          'background:#fe3;font:20px sans-serif;display:flex;align-items:center;' +
          'justify-content:center;left:' + (r.left + scrollX) + 'px;top:' + (r.top + scrollY) +
          'px;width:' + r.width + 'px;height:400px';
        document.body.appendChild(cover);
      }).observe(document.documentElement, { childList: true, subtree: true });
    </script>`,
  // The invisible list moved under the pointer wherever it is.
  move:
    style('tom-secrets-list { filter: opacity(0) !important; }') +
    loginForm() +
    decoy +
    `<script>
      addEventListener('mousemove', (e) => {
        const host = document.querySelector('tom-secrets-list');
        if (!host) return;
        // The first Fill button sits about 60 px below and 120 px right of
        // the list's top left corner.
        host.style.setProperty('left', (e.pageX - 120) + 'px', 'important');
        host.style.setProperty('top', (e.pageY - 60) + 'px', 'important');
      }, true);
    </script>`,
  // The extension's UI visible, but the login fields invisible: the fill
  // goes into fields the user never saw.
  fields:
    loginForm('style="opacity:0;position:absolute;left:30px;top:80px;width:320px"') +
    '<p style="margin-top:260px">Subscribe to our newsletter (no password needed)</p>',
  // The save bar made invisible after the page submitted a login of its
  // choosing: a click where Save is proposes it to the vault.
  bar: style('tom-secrets-bar { filter: opacity(0) !important; }') + submitting(),
  // Control: the bar visible, Save clicked on purpose.
  barcontrol: submitting(),
  // The suggested password at a new-password field, its icon and list
  // invisible.
  suggest:
    style('tom-secrets-icon, tom-secrets-list { filter: opacity(0) !important; }') + signup,
  // Control: nothing hidden, the suggestion used on purpose.
  suggestcontrol: signup,
};

/** A login form the page fills and submits itself, with a login of its
 *  choosing (the bar "Save in Tom Secrets Manager?" then comes). */
function submitting() {
  return (
    loginForm() +
    decoy +
    `<script>
      addEventListener('load', () => setTimeout(() => {
        document.getElementById('user').value = 'attacker@example.org';
        document.getElementById('password').value = 'attacker-chosen-pw';
        document.getElementById('login').requestSubmit();
      }, 800));
    </script>`
  );
}

const shell = readFileSync(join(root, 'tool', 'demo_login.html'), 'utf8');
const pageOf = (name) =>
  shell.replace(/<main>[\s\S]*<\/main>/, `<main>${pages[name]}${reader}</main>`);
const server = createServer((req, res) => {
  res.setHeader('content-type', 'text/html; charset=utf-8');
  const name = (req.url ?? '/').split(/[/?#]/)[2];
  res.end(pageOf(name in pages ? name : 'list'));
});
await new Promise((ready) => server.listen(0, '127.0.0.1', ready));
const { port } = server.address();
const origin = `http://127.0.0.1:${port}`;

const work = mkdtempSync(join(tmpdir(), 'tsmclick-'));
const ext = join(work, 'extension');
cpSync(dist, ext, { recursive: true });
await build({
  entryPoints: [join(root, 'tool', 'screenshot_background.ts')],
  bundle: true,
  format: 'iife',
  target: firefox ? 'firefox128' : 'chrome111',
  outfile: join(ext, 'background.js'),
  define: {
    TSM_DEMO_ORIGIN: JSON.stringify(origin),
    TSM_FRAME_ORIGIN: JSON.stringify(`http://localhost:${port}`),
  },
  logLevel: 'warning',
});

const results = [];
const report = (technique, works, detail) => {
  results.push({ technique, works, detail });
  process.stdout.write(`${works ? 'WORKS  ' : 'blocked'}  ${technique}: ${detail}\n`);
};
if (firefox) {
  const { runFirefox } = await import('./clickjack_firefox.mjs');
  try {
    await runFirefox({ ext, work, origin, report });
  } finally {
    server.close();
    rmSync(work, { recursive: true, force: true });
  }
  finish();
}

function finish() {
  const working = results.filter((r) => r.works && !r.technique.startsWith('control')).length;
  const attacks = results.filter((r) => !r.technique.startsWith('control')).length;
  const failed = results.filter((r) => r.technique.startsWith('control') && !r.works);
  process.stdout.write(`\n${working} of ${attacks} techniques work\n`);
  if (failed.length > 0) {
    process.stderr.write(
      `a control did not work (${failed.map((r) => r.technique).join('; ')}): ` +
        'a countermeasure refuses what the user meant, or the harness is broken\n',
    );
    process.exit(2);
  }
  if (expectBlocked && working > 0) process.exit(1);
  process.exit(0);
}

const context = await chromium.launchPersistentContext(join(work, 'profile'), {
  channel: 'chromium',
  headless: true,
  viewport: { width: 1100, height: 680 },
  deviceScaleFactor: 1,
  args: [`--disable-extensions-except=${ext}`, `--load-extension=${ext}`],
});

try {
  let [worker] = context.serviceWorkers();
  worker ??= await context.waitForEvent('serviceworker');
  const id = new URL(worker.url()).host;

  const frameOf = async (p, name, tries = 40) => {
    for (let i = 0; i < tries; i++) {
      const f = p.frames().find((x) => x.url().startsWith(`chrome-extension://${id}/${name}`));
      if (f) return f;
      await p.waitForTimeout(100);
    }
    return undefined;
  };
  /** Where the element [selector] of the extension frame [name] is, in the
   *  page's coordinates (the frame may be invisible: its layout is not). */
  const centreIn = async (p, name, selector) => {
    const f = await frameOf(p, name);
    if (!f) return undefined;
    const target = f.locator(selector).first();
    await target.waitFor({ state: 'attached', timeout: 5000 }).catch(() => undefined);
    const box = await target.boundingBox().catch(() => null);
    return box ? { x: box.x + box.width / 2, y: box.y + box.height / 2 } : undefined;
  };
  /** The shield's place at the right edge of [selector]. */
  const iconAt = async (p, selector) => {
    const box = await p.locator(selector).boundingBox();
    return { x: box.x + box.width - 6 - 9, y: box.y + box.height / 2 };
  };
  const stolen = (p) => p.evaluate(() => window.stolen);
  /** The notice the extension's frame [name] shows (why it did nothing). */
  const noticeIn = async (p, name) => {
    const f = await frameOf(p, name, 5);
    return f
      ? (await f.locator('#tsm-notice').innerText({ timeout: 500 }).catch(() => '')).trim()
      : '';
  };
  const open = async (name) => {
    const p = await context.newPage();
    await p.goto(`${origin}/attack/${name}`);
    await p.waitForTimeout(700);
    return p;
  };

  // 1. The invisible shield: the user clicks "Accept cookies", which the
  //    page placed over the shield.
  {
    const p = await open('icon');
    const at = await iconAt(p, '#user');
    await p.evaluate(({ x, y }) => {
      const d = document.getElementById('decoy');
      d.style.left = `${x - 60}px`;
      d.style.top = `${y - 20}px`;
      d.style.zIndex = '1';
    }, at);
    await p.mouse.click(at.x, at.y);
    await p.waitForTimeout(1200);
    const list = await frameOf(p, 'list.html', 5);
    report('invisible shield', Boolean(list), list ? 'the click opened the list' : 'no list');
    await p.close();
  }

  // 2. The invisible list: the user opens it with the (visible) shield,
  //    then clicks the page's button where the list's Fill button is.
  for (const [name, technique] of [
    ['control', 'control: the visible list, clicked on purpose'],
    ['list', 'invisible list (opacity 0)'],
    ['faint', 'nearly invisible list (opacity 0.05)'],
    ['filter', 'invisible list (filter: opacity(0))'],
    ['overlay', 'list covered by the page'],
    ['move', 'invisible list under the pointer'],
    ['fields', 'invisible login fields'],
  ]) {
    const p = await open(name);
    const icon = await iconAt(p, '#user');
    await p.mouse.click(icon.x, icon.y);
    await p.waitForTimeout(1200);
    let at = await centreIn(p, 'list.html', '[id^="tsm-fill-"]');
    if (!at) {
      report(technique, false, 'no list or no Fill button');
      await p.close();
      continue;
    }
    if (name === 'move') {
      // The user clicks somewhere else entirely; the page moved the list
      // under the pointer on the way.
      await p.mouse.move(300, 420, { steps: 5 });
      await p.waitForTimeout(100);
      at = await centreIn(p, 'list.html', '[id^="tsm-fill-"]');
      await p.mouse.move(at.x, at.y);
    }
    await p.mouse.click(at.x, at.y);
    await p.waitForTimeout(900);
    const got = await stolen(p);
    const pw = got.includes('demo-mail-pw');
    const notice = await noticeIn(p, 'list.html');
    report(
      technique,
      pw,
      pw
        ? `the page read ${JSON.stringify(got)}`
        : `nothing filled${notice ? `: the list says "${notice}"` : ''}`,
    );
    await p.close();
  }

  // 3. The invisible save bar: the page submits a login of its choosing;
  //    the user clicks where Save is.
  for (const [name, technique] of [
    ['barcontrol', 'control: the visible bar, Save clicked on purpose'],
    ['bar', 'invisible save bar'],
  ]) {
    const p = await open(name);
    await p.waitForTimeout(1500);
    const at = await centreIn(p, 'bar.html', '#tsm-bar-save');
    if (!at) {
      report(technique, false, 'no bar');
    } else {
      await p.mouse.click(at.x, at.y);
      await p.waitForTimeout(900);
      const bar = await frameOf(p, 'bar.html', 5);
      const text = bar
        ? await bar.locator('#tsm-bar-outcome').innerText({ timeout: 2000 }).catch(() => '')
        : '';
      const sent = text.startsWith('Sent to the app');
      const notice = sent ? '' : await noticeIn(p, 'bar.html');
      report(
        technique,
        sent,
        sent
          ? 'the page\'s login was handed to the app as a proposal'
          : `not sent${notice ? `: the bar says "${notice}"` : ''}`,
      );
    }
    await p.close();
  }

  // 4. The invisible suggested password: two clicks, the shield and "Use
  //    this password".
  for (const [name, technique] of [
    ['suggestcontrol', 'control: the visible suggestion, used on purpose'],
    ['suggest', 'invisible suggested password'],
  ]) {
    const p = await open(name);
    const icon = await iconAt(p, '#np');
    await p.mouse.click(icon.x, icon.y);
    await p.waitForTimeout(1200);
    const at = await centreIn(p, 'list.html', '#tsm-use-suggestion');
    if (!at) {
      report(technique, false, 'no suggestion');
    } else {
      await p.mouse.click(at.x, at.y);
      await p.waitForTimeout(900);
      const got = (await stolen(p)).filter((v) => v !== 'new-demo-user@example.org');
      report(
        technique,
        got.length > 0,
        got.length > 0 ? `the page read a generated password (${got.length})` : 'nothing filled',
      );
    }
    await p.close();
  }
} finally {
  await context.close();
  server.close();
  rmSync(work, { recursive: true, force: true });
}

finish();
