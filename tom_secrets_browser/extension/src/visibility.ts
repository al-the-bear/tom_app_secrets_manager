// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// Whether the user can see what a click acts on (security.md, the
// extension's in-page UI): a page of the site can hide the extension's
// shield, list or bar, cover them with its own elements, or move them under
// the pointer, and so steer the user's clicks onto them (DOM-based
// clickjacking). Before the content script acts on such a click it checks
// that the element is drawn as the user would see it, where the extension
// put it, uncovered, and was not just shown or moved; before it fills a
// field, that the field is visible. The page reads nothing of this: the
// checks read the computed style and the layout from the content script's
// own world.

import { msg } from './i18n';

/** What the checks read of the page: the browser's own, or a fake in tests. */
export interface Probe {
  /** The computed style of [el]. */
  style(el: Element): CSSStyleDeclaration;
  /** [el]'s box in the viewport. */
  rect(el: Element): DOMRectReadOnly;
  /** The elements at the viewport point, the topmost first (hit-testing:
   *  elements with `pointer-events: none` are left out). */
  at(x: number, y: number): Element[];
  /** The viewport's size. */
  viewport(): { width: number; height: number };
  /** The time now, in milliseconds. */
  now(): number;
}

/** The browser's probe for [doc]. */
export function browserProbe(doc: Document): Probe {
  const view = doc.defaultView;
  return {
    style: (el) => (view ?? window).getComputedStyle(el),
    rect: (el) => el.getBoundingClientRect(),
    at: (x, y) => (doc.elementsFromPoint ? doc.elementsFromPoint(x, y) : []),
    viewport: () => ({
      width: view?.innerWidth ?? doc.documentElement.clientWidth,
      height: view?.innerHeight ?? doc.documentElement.clientHeight,
    }),
    now: () => Date.now(),
  };
}

/** The lowest opacity of an element and its ancestors, multiplied, that
 *  counts as shown. */
export const minOpacity = 0.95;

/** How long after it appeared or moved a shield, list or bar takes no
 *  click. */
export const armDelayMs = 500;

/** The smallest field filled: the shield's own minimum (a field too small
 *  for the shield is not filled either). */
export const minFieldWidth = 60;
export const minFieldHeight = 16;

/** The parent of [el] for drawing: its parent element, else the host of the
 *  shadow root it is in. */
function parentOf(el: Element): Element | null {
  if (el.parentElement) return el.parentElement;
  const root = el.getRootNode();
  return root && 'host' in root ? ((root as ShadowRoot).host ?? null) : null;
}

const number = (s: string): number => {
  const n = Number.parseFloat(s);
  return Number.isFinite(n) ? n : Number.NaN;
};

/** Why the CSS [filter] can hide or fade what it applies to, or undefined:
 *  opacity, brightness, contrast and blur within limits, the colour filters
 *  (invert, hue-rotate, sepia, grayscale, saturate: a dark mode) and
 *  drop-shadow allowed. */
export function filterProblem(filter: string): string | undefined {
  if (!filter || filter === 'none') return undefined;
  for (const m of filter.matchAll(/([a-z-]+)\(([^)]*)\)/g)) {
    const [, name, raw] = m;
    const arg = raw.trim();
    const value = arg.endsWith('%') ? number(arg) / 100 : number(arg);
    switch (name) {
      case 'opacity':
        if (!(value >= minOpacity)) return `filter: opacity(${arg})`;
        break;
      case 'brightness':
      case 'contrast':
        if (!(value >= 0.5 && value <= 2)) return `filter: ${name}(${arg})`;
        break;
      case 'blur':
        if (!(number(arg) <= 1)) return `filter: blur(${arg})`;
        break;
      case 'invert':
      case 'hue-rotate':
      case 'sepia':
      case 'grayscale':
      case 'saturate':
      case 'drop-shadow':
        break;
      default:
        // `url(...)` and anything else: an SVG filter can do anything.
        return `filter: ${name}()`;
    }
  }
  return undefined;
}

/** Why the computed [transform] shrinks, stretches or turns what it applies
 *  to, or undefined (none, a translation, a scale within 0.9 to 1.1). */
export function transformProblem(transform: string): string | undefined {
  if (!transform || transform === 'none') return undefined;
  const m = /^matrix\(([^)]*)\)$/.exec(transform.trim());
  if (!m) return `transform: ${transform}`;
  const [a, b, c, d] = m[1].split(',').map((s) => number(s));
  const turned = Math.abs(b) > 0.01 || Math.abs(c) > 0.01;
  const scaled = !(a >= 0.9 && a <= 1.1 && d >= 0.9 && d <= 1.1);
  return turned || scaled ? `transform: ${transform}` : undefined;
}

/** Why [el] is not drawn as the user would see it, or undefined: it or an
 *  ancestor is not displayed, not visible, transparent (their opacities
 *  multiplied), filtered, clipped, masked, blended, shrunk or turned. */
export function drawnProblem(el: Element, probe: Probe): string | undefined {
  let opacity = 1;
  for (let e: Element | null = el; e; e = parentOf(e)) {
    const s = probe.style(e);
    if (s.display === 'none') return 'display: none';
    if (e === el && s.visibility !== 'visible') return `visibility: ${s.visibility}`;
    opacity *= Number.isFinite(number(s.opacity)) ? number(s.opacity) : 1;
    if (opacity < minOpacity) return `opacity ${opacity.toFixed(2)}`;
    const filter = filterProblem(s.filter);
    if (filter) return filter;
    if (s.clipPath && s.clipPath !== 'none') return `clip-path: ${s.clipPath}`;
    const mask =
      (s as unknown as Record<string, string | undefined>).maskImage ??
      (s as unknown as Record<string, string | undefined>).webkitMaskImage;
    if (mask && mask !== 'none') return 'mask';
    if (s.mixBlendMode && s.mixBlendMode !== 'normal') return `mix-blend-mode: ${s.mixBlendMode}`;
    const transform = transformProblem(s.transform);
    if (transform) return transform;
  }
  return undefined;
}

/** The share of [rect] inside the viewport, 0 to 1. */
export function shareInViewport(rect: DOMRectReadOnly, probe: Probe): number {
  const { width, height } = probe.viewport();
  const w = Math.max(0, Math.min(rect.right, width) - Math.max(rect.left, 0));
  const h = Math.max(0, Math.min(rect.bottom, height) - Math.max(rect.top, 0));
  const area = rect.width * rect.height;
  return area > 0 ? (w * h) / area : 0;
}

/** The points of [rect] tested for covers: its centre and four points
 *  [inset] pixels inside its corners. */
export function testPoints(rect: DOMRectReadOnly, inset = 8): Array<[number, number]> {
  const i = Math.min(inset, rect.width / 4, rect.height / 4);
  return [
    [rect.left + rect.width / 2, rect.top + rect.height / 2],
    [rect.left + i, rect.top + i],
    [rect.right - i, rect.top + i],
    [rect.left + i, rect.bottom - i],
    [rect.right - i, rect.bottom - i],
  ];
}

/** Whether [inner] is [outer] or inside it (across shadow roots). */
function within(inner: Element, outer: Element): boolean {
  for (let e: Element | null = inner; e; e = parentOf(e)) if (e === outer) return true;
  return false;
}

/** Why something takes the clicks meant for [el] (whose box is [rect]),
 *  or undefined: at one of its test points the topmost element is another.
 *  For an element in a closed shadow root hit-testing answers its host:
 *  [el] is then the host. */
export function hitProblem(el: Element, rect: DOMRectReadOnly, probe: Probe): string | undefined {
  for (const [x, y] of testPoints(rect)) {
    const top = probe.at(x, y)[0];
    if (!top || !within(top, el)) {
      const [px, py] = [String(Math.round(x)), String(Math.round(y))];
      return top
        ? msg('problemCoveredAt', top.tagName.toLowerCase(), px, py)
        : msg('problemNothingAt', px, py);
    }
  }
  return undefined;
}

/** The z-index [el] is painted at among the page's top level: the highest
 *  z-index of it and its positioned ancestors. */
function paintedZ(el: Element, probe: Probe): number {
  let z = 0;
  for (let e: Element | null = el; e; e = parentOf(e)) {
    const s = probe.style(e);
    if (s.position !== 'static') {
      const n = Number.parseInt(s.zIndex, 10);
      if (Number.isFinite(n)) z = Math.max(z, n);
    }
  }
  return z;
}

function intersects(a: DOMRectReadOnly, b: DOMRectReadOnly): boolean {
  return a.left < b.right && b.left < a.right && a.top < b.bottom && b.top < a.bottom;
}

/** Why one of the page's elements is painted over [host] (the extension's
 *  top-level element, at the highest z-index; its drawn box [rect]) while
 *  letting the clicks through (`pointer-events: none`, which hit-testing
 *  does not see), or undefined: an element in the browser's top layer (a
 *  modal dialog, a popover, a full-screen element), or one painted at
 *  [host]'s z-index or above and after it in the document, visible and
 *  overlapping it. The extension's own other elements ([own], the very
 *  elements it made: never by their names, which a page can copy) are
 *  left out. */
export function coverProblem(
  host: Element,
  rect: DOMRectReadOnly,
  probe: Probe,
  doc: Document,
  own: ReadonlySet<Element> = new Set(),
): string | undefined {
  const hostZ = paintedZ(host, probe);
  let after = false;
  for (const e of Array.from(doc.querySelectorAll('*'))) {
    if (e === host) {
      after = true;
      continue;
    }
    if (within(e, host) || within(host, e) || own.has(e)) continue;
    const top = matchesTopLayer(e);
    if (!top && !(after && paintedZ(e, probe) >= hostZ)) continue;
    const s = probe.style(e);
    if (s.display === 'none' || s.visibility !== 'visible') continue;
    if (!(number(s.opacity) > 0.05)) continue;
    const r = probe.rect(e);
    if (r.width < 1 || r.height < 1 || !intersects(r, rect)) continue;
    return msg('problemCovered', e.tagName.toLowerCase());
  }
  return undefined;
}

function matchesTopLayer(e: Element): boolean {
  for (const selector of [':modal', ':popover-open', ':fullscreen']) {
    try {
      if (e.matches(selector)) return true;
    } catch {
      // A selector this browser does not know.
    }
  }
  return false;
}

/** Where the extension put one of its elements, in viewport coordinates. */
export interface Placed {
  left: number;
  top: number;
  width: number;
  height: number;
}

/** Why a click on the extension's element [box] (the list's or bar's
 *  frame, the shield's button) in the closed shadow root of [host] must not
 *  be acted on, or undefined: it is not drawn normally, not where the
 *  extension put it ([expected]), mostly outside the viewport, covered, or
 *  shown or moved less than [armDelayMs] ago ([changedAt]); [own] are the
 *  extension's other elements in the page. */
export function clickProblem(
  box: Element,
  host: Element,
  probe: Probe,
  doc: Document,
  expected: Placed | undefined,
  changedAt: number,
  own: ReadonlySet<Element> = new Set(),
): string | undefined {
  if (probe.now() - changedAt < armDelayMs) return msg('problemJustShown');
  const drawn = drawnProblem(box, probe);
  if (drawn) return drawn;
  const rect = probe.rect(box);
  if (expected) {
    const off =
      Math.abs(rect.left - expected.left) > 2 ||
      Math.abs(rect.top - expected.top) > 2 ||
      Math.abs(rect.width - expected.width) > 2 ||
      Math.abs(rect.height - expected.height) > 2;
    if (off) return msg('problemMoved');
  }
  if (shareInViewport(rect, probe) < 0.5) return msg('problemMostlyOutside');
  return hitProblem(host, rect, probe) ?? coverProblem(host, rect, probe, doc, own);
}

/** Why [field] must not be filled, or undefined: it is not drawn normally,
 *  smaller than the shield's minimum, outside the viewport, or not the
 *  topmost element at its centre. The extension's own elements ([own]: the
 *  list, which may lie over the next field and closes with the fill) are
 *  looked through. */
export function fieldProblem(
  field: HTMLInputElement,
  probe: Probe,
  own: ReadonlySet<Element> = new Set(),
): string | undefined {
  const drawn = drawnProblem(field, probe);
  if (drawn) return drawn;
  const rect = probe.rect(field);
  if (rect.width < minFieldWidth || rect.height < minFieldHeight) {
    return msg('problemTooSmall', String(Math.round(rect.width)), String(Math.round(rect.height)));
  }
  if (shareInViewport(rect, probe) < 0.5) return msg('problemOutside');
  const [x, y] = testPoints(rect)[0];
  const top = probe.at(x, y).find((e) => ![...own].some((o) => within(e, o)));
  if (top && !within(top, field)) return msg('problemCovered', top.tagName.toLowerCase());
  return undefined;
}
