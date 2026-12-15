// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The small icon in the user-name, password and new-password fields
// (part-browser, Offering): a click opens the list at that field (a
// suggested password at a new-password field). Each icon is a button in a
// closed shadow root laid over the field's right edge, so the page cannot
// read or reach the button; it follows the field when the page scrolls or
// resizes, and goes when the field goes. The page can still restyle, cover
// or move the shadow root's host: a click on a shield the page hid, covered
// or just moved opens nothing (visibility.ts).

import { msg } from './i18n';
import { clickProblem, type Probe } from './visibility';

/** What an icon is for. */
export type IconKind = 'login' | 'newPassword';

/** The icon's size, in CSS pixels. */
export const iconSize = 18;

/** The gap between the icon and the field's right edge, in CSS pixels. */
const edgeInset = 6;

/** Safari draws its own AutoFill key icon (about 24 px) at the right end of
 *  user-name and password fields: there the shield sits left of it. */
const safariInset = edgeInset + 26;

/** The shield's inset from the field's right edge in the extension build
 *  of [family] (`chromium`, `firefox`, `safari`; undefined: a test). */
export function iconInsetFor(family: string | undefined): number {
  return family === 'safari' ? safariInset : edgeInset;
}

/** Fields too small for an icon are left without one. */
const minFieldWidth = 60;
const minFieldHeight = 16;

/** The shield with a keyhole (the app's colour), built element by element:
 *  no markup parsing, so a page's Trusted Types policy has nothing to
 *  refuse. */
const shieldPath =
  'M12 1 3 5v6c0 5.6 3.8 10.7 9 12 5.2-1.3 9-6.4 9-12V5l-9-4zm0 6a3 3 0 0 1 ' +
  '1.5 5.6V17h-3v-4.4A3 3 0 0 1 12 7z';

function shield(doc: Document): SVGSVGElement {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = doc.createElementNS(ns, 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('width', String(iconSize));
  svg.setAttribute('height', String(iconSize));
  svg.setAttribute('aria-hidden', 'true');
  const path = doc.createElementNS(ns, 'path');
  path.setAttribute('fill', '#2E6B5A');
  path.setAttribute('d', shieldPath);
  svg.appendChild(path);
  return svg;
}

interface Icon {
  field: HTMLInputElement;
  kind: IconKind;
  host: HTMLElement;
  button: HTMLButtonElement;
  /** Where it was put (document coordinates), and when it last moved. */
  at?: { left: number; top: number };
  placedAt: number;
}

/** The checks a click on a shield passes before it opens the list
 *  (visibility.ts): the content script's probe, when the page last
 *  scrolled or resized, and its other elements in the page. */
export interface IconGuard {
  probe: Probe;
  uiMovedAt(): number;
  own(): ReadonlySet<Element>;
}

/** The icons of one document. */
export class FieldIcons {
  private icons: Icon[] = [];
  private framePending = false;

  constructor(
    private readonly doc: Document,
    private readonly onClick: (field: HTMLInputElement, kind: IconKind) => void,
    private readonly guard?: IconGuard,
    /** The icon's distance from the field's right edge. */
    private readonly rightInset: number = edgeInset,
  ) {
    const view = doc.defaultView;
    const later = () => this.schedulePlace();
    view?.addEventListener('scroll', later, { capture: true, passive: true });
    view?.addEventListener('resize', later, { passive: true });
  }

  /** The fields that have an icon now. */
  get fields(): HTMLInputElement[] {
    return this.icons.map((i) => i.field);
  }

  /** The icons' elements in the page. */
  get hosts(): HTMLElement[] {
    return this.icons.map((i) => i.host);
  }

  /** Shows an icon at each of [targets], removing those of fields gone;
   *  icons of fields still there stay as they are. */
  update(targets: Array<{ field: HTMLInputElement; kind: IconKind }>): void {
    const keep: Icon[] = [];
    for (const icon of this.icons) {
      const still = targets.find((t) => t.field === icon.field && t.kind === icon.kind);
      if (still && icon.field.isConnected) keep.push(icon);
      else icon.host.remove();
    }
    for (const t of targets) {
      if (keep.some((i) => i.field === t.field)) continue;
      const made = this.create(t.field, t.kind);
      keep.push({ ...t, ...made, placedAt: this.guard?.probe.now() ?? 0 });
    }
    this.icons = keep;
    this.place();
  }

  /** Removes every icon. */
  clear(): void {
    for (const icon of this.icons) icon.host.remove();
    this.icons = [];
  }

  /** Why a click on [icon] must not open the list, or undefined: the page
   *  hid, covered or moved the shield (DOM-based clickjacking). */
  private clickProblem(icon: Icon): string | undefined {
    const guard = this.guard;
    if (!guard) return undefined;
    const view = this.doc.defaultView;
    const at = icon.at;
    const own = new Set(guard.own());
    for (const other of this.icons) if (other !== icon) own.add(other.host);
    return clickProblem(
      icon.button,
      icon.host,
      guard.probe,
      this.doc,
      at && {
        left: at.left - (view?.scrollX ?? 0),
        top: at.top - (view?.scrollY ?? 0),
        width: iconSize,
        height: iconSize,
      },
      Math.max(icon.placedAt, guard.uiMovedAt()),
      own,
    );
  }

  private create(
    field: HTMLInputElement,
    kind: IconKind,
  ): { host: HTMLElement; button: HTMLButtonElement } {
    const host = this.doc.createElement('tom-secrets-icon');
    const root = host.attachShadow({ mode: 'closed' });
    const button = this.doc.createElement('button');
    button.type = 'button';
    button.title = kind === 'newPassword' ? msg('shieldSuggestPassword') : msg('shieldLogins');
    button.setAttribute('aria-label', button.title);
    button.style.cssText =
      `all:initial;cursor:pointer;display:block;width:${iconSize}px;height:${iconSize}px;`;
    button.appendChild(shield(this.doc));
    // Keep the field's focus: the click alone opens the list.
    button.addEventListener('mousedown', (e) => e.preventDefault());
    button.addEventListener('click', (e) => {
      e.preventDefault();
      e.stopPropagation();
      const icon = this.icons.find((i) => i.button === button);
      // A shield the page hid, covered or just moved opens nothing.
      if (icon && this.clickProblem(icon)) return;
      this.onClick(field, kind);
    });
    root.appendChild(button);
    host.style.cssText = 'all:initial;position:absolute;z-index:2147483646;display:none;';
    (this.doc.body ?? this.doc.documentElement).appendChild(host);
    return { host, button };
  }

  private schedulePlace(): void {
    if (this.framePending) return;
    this.framePending = true;
    const view = this.doc.defaultView;
    const run = () => {
      this.framePending = false;
      this.place();
    };
    if (view?.requestAnimationFrame) view.requestAnimationFrame(run);
    else run();
  }

  /** Puts each icon over its field's right edge; hides it while the field
   *  is not shown or too small. */
  place(): void {
    const view = this.doc.defaultView;
    for (const icon of this.icons) {
      const { field, host } = icon;
      const rect = field.getBoundingClientRect();
      if (rect.width < minFieldWidth || rect.height < minFieldHeight) {
        host.style.display = 'none';
        icon.at = undefined;
        continue;
      }
      const top = Math.round(rect.top + (view?.scrollY ?? 0) + (rect.height - iconSize) / 2);
      const left = Math.round(
        rect.right + (view?.scrollX ?? 0) - iconSize - this.rightInset,
      );
      if (icon.at?.top !== top || icon.at?.left !== left) {
        icon.at = { left, top };
        icon.placedAt = this.guard?.probe.now() ?? 0;
      }
      host.style.display = 'block';
      host.style.top = `${top}px`;
      host.style.left = `${left}px`;
    }
  }
}
