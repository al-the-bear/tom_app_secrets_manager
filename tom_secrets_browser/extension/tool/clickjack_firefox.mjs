// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The clickjacking check in Firefox (tool/clickjack.mjs --firefox): the
// same attack pages, played with Selenium and geckodriver, the extension
// installed as a temporary add-on. Selenium cannot reach into the
// extension's closed shadow roots, so every click is made at page
// coordinates, as a user's click is: the shield at the field's right edge,
// a button of the list or the bar at its place in the frame (measured in
// Chromium; the frames share their stylesheet).
//
// Found through the environment, not dependencies of the extension:
//   TSM_SELENIUM     the selenium-webdriver package directory
//   TSM_FIREFOX      the Firefox binary (128 or later)
//   TSM_GECKODRIVER  the geckodriver binary

import { execFileSync } from 'node:child_process';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

/** Where the buttons sit in their frames, from the frame's top left. */
const offsets = {
  fill: { x: 131, y: 61 },
  save: { x: 35, y: 61 },
  suggestion: { x: 66, y: 127 },
};

const need = (name) => {
  const v = process.env[name];
  if (!v) {
    process.stderr.write(`set ${name} (see tool/clickjack_firefox.mjs)\n`);
    process.exit(2);
  }
  return v;
};

/** Plays every technique in Firefox with the extension at [ext] (a built
 *  directory), the attack pages at [origin]; [report] records each. */
export async function runFirefox({ ext, work, origin, report }) {
  const selenium = need('TSM_SELENIUM');
  const { Builder } = await import(pathToFileURL(join(selenium, 'index.js')).href);
  const firefox = await import(pathToFileURL(join(selenium, 'firefox.js')).href);
  const xpi = join(work, 'extension.xpi');
  execFileSync('zip', ['-qr', xpi, '.'], { cwd: ext });

  const options = new firefox.Options()
    .setBinary(need('TSM_FIREFOX'))
    .addArguments('-headless')
    .windowSize({ width: 1100, height: 680 });
  const service = new firefox.ServiceBuilder(need('TSM_GECKODRIVER'));
  const driver = await new Builder()
    .forBrowser('firefox')
    .setFirefoxOptions(options)
    .setFirefoxService(service)
    .build();
  try {
    await driver.installAddon(xpi, true);
    const sleep = (ms) => driver.sleep(ms);
    const js = (script, ...args) => driver.executeScript(script, ...args);
    const click = async (x, y) => {
      await driver
        .actions({ async: true })
        .move({ x: Math.round(x), y: Math.round(y), origin: 'viewport' })
        .click()
        .perform();
    };
    const open = async (name) => {
      await driver.get(`${origin}/attack/${name}`);
      await sleep(900);
    };
    const iconAt = async (selector) => {
      const r = await js(
        'const r = document.querySelector(arguments[0]).getBoundingClientRect();' +
          'return {x: r.right - 6 - 9, y: r.top + r.height / 2};',
        selector,
      );
      return r;
    };
    const hostAt = async (tag) =>
      js(
        'const h = document.querySelector(arguments[0]);' +
          'if (!h) return null; const r = h.getBoundingClientRect();' +
          'return {x: r.left, y: r.top};',
        tag,
      );
    const stolen = () => js('return window.stolen;');

    // The invisible shield.
    {
      await open('icon');
      const at = await iconAt('#user');
      await js(
        'const d = document.getElementById("decoy");' +
          'd.style.left = (arguments[0] - 60) + "px"; d.style.top = (arguments[1] - 20) + "px";',
        at.x,
        at.y,
      );
      await click(at.x, at.y);
      await sleep(1500);
      const host = await hostAt('tom-secrets-list');
      report('invisible shield', Boolean(host), host ? 'the click opened the list' : 'no list');
    }

    for (const [name, technique] of [
      ['control', 'control: the visible list, clicked on purpose'],
      ['list', 'invisible list (opacity 0)'],
      ['faint', 'nearly invisible list (opacity 0.05)'],
      ['filter', 'invisible list (filter: opacity(0))'],
      ['overlay', 'list covered by the page'],
      ['move', 'invisible list under the pointer'],
      ['fields', 'invisible login fields'],
    ]) {
      await open(name);
      const icon = await iconAt('#user');
      await click(icon.x, icon.y);
      await sleep(1500);
      let host = await hostAt('tom-secrets-list');
      if (!host) {
        report(technique, false, 'no list');
        continue;
      }
      if (name === 'move') {
        await driver.actions({ async: true }).move({ x: 300, y: 420, origin: 'viewport' }).perform();
        await sleep(150);
        host = await hostAt('tom-secrets-list');
      }
      await click(host.x + offsets.fill.x, host.y + offsets.fill.y);
      await sleep(1000);
      const got = await stolen();
      const pw = got.includes('demo-mail-pw');
      report(
        technique,
        pw,
        pw ? `the page read ${JSON.stringify(got)}` : `nothing filled (${JSON.stringify(got)})`,
      );
    }

    // The invisible save bar, and the visible one clicked on purpose.
    for (const [name, technique] of [
      ['barcontrol', 'control: the visible bar, Save clicked on purpose'],
      ['bar', 'invisible save bar'],
    ]) {
      await open(name);
      await sleep(1500);
      const host = await hostAt('tom-secrets-bar');
      if (!host) {
        report(technique, false, 'no bar');
      } else {
        await click(host.x + offsets.save.x, host.y + offsets.save.y);
        await sleep(1200);
        // The outcome is in the extension's frame, out of the page's reach;
        // the bar closes itself 4 s after a save, and stays otherwise.
        await sleep(4500);
        const still = await hostAt('tom-secrets-bar');
        report(
          technique,
          !still,
          still ? 'not sent (the bar is still waiting)' : 'the page\'s login was handed to the app (the bar closed after its outcome)',
        );
      }
    }

    // The invisible suggested password, and the visible one used on purpose.
    for (const [name, technique] of [
      ['suggestcontrol', 'control: the visible suggestion, used on purpose'],
      ['suggest', 'invisible suggested password'],
    ]) {
      await open(name);
      const icon = await iconAt('#np');
      await click(icon.x, icon.y);
      await sleep(1500);
      const host = await hostAt('tom-secrets-list');
      if (!host) {
        report(technique, false, 'no suggestion');
      } else {
        await click(host.x + offsets.suggestion.x, host.y + offsets.suggestion.y);
        await sleep(1000);
        const got = (await stolen()).filter((v) => v !== 'new-demo-user@example.org');
        report(
          technique,
          got.length > 0,
          got.length > 0 ? `the page read a generated password (${got.length})` : 'nothing filled',
        );
      }
    }
  } finally {
    await driver.quit();
  }
}
