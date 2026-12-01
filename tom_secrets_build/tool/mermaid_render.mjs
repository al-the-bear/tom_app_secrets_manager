// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// Rendering through one headless browser (puppeteer, as
// @mermaid-js/mermaid-cli renders): a Mermaid source to SVG in the export's
// theme, and an SVG to PNG at twice its size.

import { renderMermaid } from '@mermaid-js/mermaid-cli';
import puppeteer from 'puppeteer';

import { mermaidConfig, withClassDefs } from './docs_lib.mjs';

/** Runs [work] with a browser, closed afterwards. */
export async function withBrowser(work) {
  const browser = await puppeteer.launch({ headless: true });
  try {
    return await work(browser);
  } finally {
    await browser.close();
  }
}

/** [source] rendered to SVG text in the export's theme; throws on a source
 *  Mermaid cannot render. The renderer first loads its own page from disk
 *  within puppeteer's 30 s; on a loaded Windows machine (the CI's long run)
 *  that load has taken longer, so a load that times out is tried once more,
 *  and only that. [render] is mermaid-cli's renderMermaid (a test's stand-in
 *  otherwise). */
export async function renderSvg(browser, source, { render = renderMermaid } = {}) {
  const once = () =>
    render(browser, withClassDefs(source), 'svg', {
      backgroundColor: 'transparent',
      mermaidConfig,
      fontEmbed: false,
    });
  let result;
  try {
    result = await once();
  } catch (e) {
    if (e?.name !== 'TimeoutError') throw e;
    result = await once();
  }
  const { data } = result;
  const svg = Buffer.from(data).toString('utf8');
  // Mermaid answers a syntax error with an SVG that says so.
  if (/class="error-icon"|Syntax error in text/.test(svg)) {
    throw new Error('Mermaid reports a syntax error');
  }
  return svg;
}

/** [svg] as PNG at twice its size, its rounded panel's corners transparent. */
export async function svgToPng(browser, svg) {
  const page = await browser.newPage();
  try {
    await page.setViewport({ width: 800, height: 600, deviceScaleFactor: 2 });
    await page.setContent(
      `<!doctype html><html><body style="margin:0;background:transparent">${svg}</body></html>`,
    );
    const element = await page.$('svg');
    return Buffer.from(await element.screenshot({ omitBackground: true }));
  } finally {
    await page.close();
  }
}
