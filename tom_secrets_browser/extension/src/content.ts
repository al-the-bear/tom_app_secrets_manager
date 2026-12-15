// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The content script of every frame (part-browser): it finds the login
// fields (watching the page for forms that appear later), opens the
// candidate list at a field when the user asks (the shortcut, the context
// menu), and fills the values the background sends for that list. Nothing
// fills when a page loads: a fill needs the user's click in the list.
//
// The list runs in the extension's own page in an iframe, inside a closed
// shadow root, so the page cannot read it. So do the icons in the login
// fields and the bar "Save in Tom Secrets Manager?" that a submitted login
// brings up in the top frame (part-browser, DP-43). The page can still
// restyle, cover or move the shadow roots' hosts and steer the user's
// clicks onto them (DOM-based clickjacking): before it acts on a click in
// the list or the bar the content script checks that they are drawn as the
// user sees them, where it put them, uncovered and not just moved, and it
// fills only fields the user can see (visibility.ts).
//
// Passkeys (DP-120): the page-world script (webauthn-page.ts) hands the
// page's WebAuthn requests over by `postMessage`; this script asks the
// background, shows the list of the page's passkeys for a sign-in, and
// answers the page script with the credential, a refusal, or "the browser's
// own".

import type { ExtensionApi } from './api';
import {
  hasLogin,
  type LoginFields,
  loginFields,
  newPasswordFields,
  submittedLogin,
} from './detect';
import { type FieldKind, fillLogin, hiddenField, setFieldValue } from './fill';
import { FieldIcons, iconInsetFor } from './icons';
import { msg } from './i18n';
import type { ToContent } from './messages';
import { browserProbe, clickProblem, type Placed, type Probe } from './visibility';
import type { PasskeyBridgeAnswer, PasskeyBridgeRequest } from './webauthn';

/** The extension build's browser family, set by tool/build.mjs (esbuild's
 *  define); undefined in the tests. */
declare const TSM_FAMILY: string | undefined;

/** The event a content script fires at its document when it starts. A
 *  content script of an older build of the extension, left in a page that
 *  was open while the extension was updated (its extension gone, its shield
 *  doing nothing), then takes its icons and its watching away. A page can
 *  fire it too, but only a content script whose extension is gone listens
 *  to it. */
export const contentStartedEvent = 'tom-secrets-content-started';

/** The list's size in the page: as tall as its content says it is
 *  (`tsm.sizeList`), within these limits; the first height holds until the
 *  list has drawn itself. */
export const listWidth = 340;
export const listMinHeight = 48;
export const listMaxHeight = 300;
const listFirstHeight = 64;

/** The bar's size in the page, sized like the list (`tsm.sizeBar`). */
export const barWidth = 380;
export const barMinHeight = 48;
export const barMaxHeight = 200;
const barFirstHeight = 104;

/** [height] as a frame's height: a whole number within [min] and [max]. */
export function frameHeight(height: number, min: number, max: number): number {
  if (!Number.isFinite(height)) return min;
  return Math.min(max, Math.max(min, Math.ceil(height)));
}

/** What the list or the bar ([what]) says when a click was not acted on,
 *  for [problem] (visibility.ts). */
function refusal(what: 'list' | 'bar', problem: string): string {
  return what === 'list' ? msg('refusedList', problem) : msg('refusedBar', problem);
}

/** A button whose click submits a login where the page has no form submit
 *  (single-page apps). */
const submitWords =
  /sign\s?in|log\s?in|continue|next|submit|save|change|update|register|sign\s?up|create|anmelden|weiter|speichern/i;

/** The content script of [doc]. */
export class ContentScript {
  private fields: LoginFields = {};
  private newFields: HTMLInputElement[] = [];
  private token: string | undefined;
  private host: HTMLElement | undefined;
  private anchorField: HTMLInputElement | undefined;
  private barToken: string | undefined;
  private barHost: HTMLElement | undefined;
  private listFrame: HTMLIFrameElement | undefined;
  private barFrame: HTMLIFrameElement | undefined;
  private icons: FieldIcons | undefined;
  private observer: MutationObserver | undefined;
  private scheduled = false;
  private lastCaptured = { key: '', at: 0 };
  /** The page script's sign-in waiting for the passkey list: its id. */
  private passkeyRequest: { token: string; id: string } | undefined;
  /** Where the list was put: document coordinates, or fixed at the top
   *  right of the viewport. */
  private listAt: { fixed: boolean; left: number; top: number } | undefined;
  /** When the list and the bar last appeared or changed size, and when the
   *  page last scrolled or resized (a click right after is not taken). */
  private listChangedAt = 0;
  private barChangedAt = 0;
  private uiMovedAt = 0;

  constructor(
    private readonly doc: Document,
    private readonly api: ExtensionApi,
    /** What the visibility checks read of the page; null: no checks (a
     *  test document without layout). */
    private readonly probe: Probe | null = browserProbe(doc),
  ) {}

  /** Starts watching [doc] and answering the background. */
  /** Whether this content script gave way to a newer one. */
  retired = false;

  /** Whether this content script's extension is gone (updated, turned off
   *  or removed): its runtime has no id any more, or cannot be read. */
  private orphaned(): boolean {
    try {
      return !this.api.runtime.id;
    } catch {
      return true;
    }
  }

  /** Takes this content script's icons, list, bar and watching away. */
  private retire(): void {
    this.retired = true;
    this.observer?.disconnect();
    this.icons?.clear();
    this.host?.remove();
    this.barHost?.remove();
  }

  install(): void {
    // An older build's content script in this page gives way; then this one
    // listens for a newer one in turn.
    const View = this.doc.defaultView;
    this.doc.dispatchEvent(
      new (View?.CustomEvent ?? CustomEvent)(contentStartedEvent),
    );
    this.doc.addEventListener(contentStartedEvent, () => {
      if (!this.retired && this.orphaned()) this.retire();
    });
    const probe = this.probe;
    this.icons = new FieldIcons(
      this.doc,
      (field, kind) => void this.openList(field, kind === 'newPassword'),
      probe
        ? {
            probe,
            uiMovedAt: () => this.uiMovedAt,
            own: () => new Set([this.host, this.barHost].filter((h): h is HTMLElement => !!h)),
          }
        : undefined,
      iconInsetFor(typeof TSM_FAMILY === 'undefined' ? undefined : TSM_FAMILY),
    );
    const moved = () => {
      this.uiMovedAt = this.now();
    };
    this.doc.defaultView?.addEventListener('scroll', moved, { capture: true, passive: true });
    this.doc.defaultView?.addEventListener('resize', moved, { passive: true });
    this.refresh();
    if (View?.MutationObserver) {
      this.observer = new View.MutationObserver(() => this.schedule());
      this.observer.observe(this.doc.documentElement, { childList: true, subtree: true });
    }
    this.api.runtime.onMessage.addListener((message, _sender, sendResponse) => {
      this.onMessage(message as ToContent).then(sendResponse, () => sendResponse(null));
      return true;
    });
    this.doc.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && this.token) void this.closeList(true);
    });
    // A login is captured when it is submitted: the form's submit, Enter in
    // a password field, or a submit-like button (single-page apps).
    this.doc.addEventListener('submit', () => void this.capture(), true);
    this.doc.addEventListener(
      'keydown',
      (e) => {
        const target = e.target as HTMLInputElement | null;
        if (e.key === 'Enter' && target?.type === 'password') void this.capture();
      },
      true,
    );
    this.doc.addEventListener(
      'click',
      (e) => {
        if (this.isSubmitButton(e.target)) void this.capture();
      },
      true,
    );
    // The page a form led to: the bar still waiting for this tab.
    if (this.isTop()) void this.showPendingBar();
    // The page script's passkey requests.
    this.doc.defaultView?.addEventListener('message', (event: MessageEvent) => {
      const data = event.data as PasskeyBridgeRequest | undefined;
      if (event.source !== this.doc.defaultView || data?.__tsm !== 'webauthn-request') return;
      void this.passkey(data);
    });
  }

  /** Answers the page script's request [r] (DP-120): a sign-in shows the
   *  list of the page's passkeys first; anything Tom Secrets Manager cannot
   *  answer is the browser's own. */
  async passkey(r: PasskeyBridgeRequest): Promise<void> {
    const answer = (await this.api.runtime
      .sendMessage(
        r.kind === 'get'
          ? { op: 'tsm.passkeyGet', options: r.options }
          : { op: 'tsm.passkeyCreate', options: r.options },
      )
      .catch(() => ({ fallback: true }))) as
      | (Omit<PasskeyBridgeAnswer, '__tsm' | 'id'> & { token?: string; listUrl?: string })
      | undefined;
    if (answer?.token && answer.listUrl) {
      this.passkeyRequest = { token: answer.token, id: r.id };
      this.removeList();
      this.token = answer.token;
      this.showList(answer.listUrl, true);
      return;
    }
    this.answerPage(r.id, answer ?? { fallback: true });
  }

  private answerPage(id: string, answer: Omit<PasskeyBridgeAnswer, '__tsm' | 'id'>): void {
    const { credential, error, fallback } = answer;
    this.doc.defaultView?.postMessage(
      { __tsm: 'webauthn-answer', id, credential, error, fallback } satisfies PasskeyBridgeAnswer,
      '*',
    );
  }

  private isTop(): boolean {
    const view = this.doc.defaultView;
    try {
      return !view || view.top === view;
    } catch {
      return false;
    }
  }

  private isSubmitButton(target: EventTarget | null): boolean {
    const View = this.doc.defaultView;
    if (!View || !(target instanceof View.Element)) return false;
    const button = (target as Element).closest('button, input[type=submit], [role=button]');
    if (!button) return false;
    if (button instanceof View.HTMLInputElement) return button.type === 'submit';
    if (button instanceof View.HTMLButtonElement && button.form) {
      return button.type === 'submit';
    }
    return submitWords.test(button.textContent ?? '');
  }

  /** Reports the submitted login (once per user name and password a few
   *  seconds apart) to the background, which decides about the bar. */
  async capture(): Promise<boolean> {
    const submitted = submittedLogin(this.doc);
    if (!submitted) return false;
    const key = `${submitted.userName ?? ''}\u0000${submitted.password}`;
    const now = Date.now();
    if (this.lastCaptured.key === key && now - this.lastCaptured.at < 5000) return false;
    this.lastCaptured = { key, at: now };
    await this.api.runtime
      .sendMessage({
        op: 'tsm.captured',
        userName: submitted.userName,
        password: submitted.password,
        change: submitted.change,
        title: this.doc.title || undefined,
      })
      .catch(() => undefined);
    return true;
  }

  private async showPendingBar(): Promise<void> {
    const pending = (await this.api.runtime
      .sendMessage({ op: 'tsm.barPending' })
      .catch(() => null)) as { token?: string; barUrl?: string } | null;
    if (pending?.token && pending.barUrl) this.showBar(pending.token, pending.barUrl);
  }

  private schedule(): void {
    if (this.scheduled || this.retired) return;
    this.scheduled = true;
    (this.doc.defaultView ?? globalThis).setTimeout(() => {
      this.scheduled = false;
      this.refresh();
    }, 200);
  }

  /** The login fields as they are now; the icons follow them. */
  refresh(): LoginFields {
    this.fields = loginFields(this.doc);
    if (this.retired) return this.fields;
    this.newFields = newPasswordFields(this.doc);
    this.icons?.update([
      ...[this.fields.userName, this.fields.password]
        .filter((f): f is HTMLInputElement => f !== undefined)
        .map((field) => ({ field, kind: 'login' as const })),
      ...this.newFields.slice(0, 1).map((field) => ({ field, kind: 'newPassword' as const })),
    ]);
    return this.fields;
  }

  /** The field the list is placed at: the focused login field, else the
   *  user-name field, else the password or one-time-code field. */
  private anchor(): HTMLInputElement | undefined {
    if (this.anchorField?.isConnected) return this.anchorField;
    const f = this.fields;
    const focused = this.doc.activeElement;
    for (const field of [f.userName, f.password, f.otp]) {
      if (field && (field === focused || field.getRootNode() === focused?.shadowRoot)) {
        return field;
      }
    }
    return f.userName ?? f.password ?? f.otp;
  }

  private async onMessage(message: ToContent): Promise<unknown> {
    switch (message.op) {
      case 'tsm.openListHere':
        // The shortcut reaches every frame: the one with the focus answers.
        if (!this.doc.hasFocus()) return null;
        return this.openList();
      case 'tsm.doFill': {
        // The popup is the browser's own window: no list in the page to
        // check, only the fields.
        if (!message.popup) {
          if (message.token !== this.token) return null;
          const problem = this.listProblem();
          if (problem) return { refused: refusal('list', problem) };
        }
        this.refresh();
        const outcome = await fillLogin(
          this.fields,
          message.values,
          300,
          this.probe ?? undefined,
          this.own(undefined),
        );
        if (outcome.refused) return { ...outcome, refused: msg('nothingFilled', outcome.refused) };
        if (!message.popup) await this.closeList(false);
        return outcome;
      }
      case 'tsm.checkList': {
        if (message.token !== this.token) return null;
        const problem = this.listProblem();
        return problem ? { refused: refusal('list', problem) } : { ok: true };
      }
      case 'tsm.checkBar': {
        if (message.token !== this.barToken) return null;
        const problem = this.barProblem();
        return problem ? { refused: refusal('bar', problem) } : { ok: true };
      }
      case 'tsm.closeList':
        if (message.token === this.token) this.removeList();
        return { closed: true };
      case 'tsm.doFillNew': {
        if (message.token !== this.token) return null;
        const problem = this.listProblem();
        if (problem) return { refused: refusal('list', problem) };
        this.refresh();
        const hidden = hiddenField(
          this.newFields.map((f) => [f, 'newPassword'] as [HTMLInputElement, FieldKind]),
          this.probe ?? undefined,
          this.own(undefined),
        );
        if (hidden) return { refused: msg('nothingFilled', hidden) };
        for (const field of this.newFields) setFieldValue(field, message.password);
        await this.closeList(false);
        return { filled: this.newFields.length };
      }
      case 'tsm.showBar':
        if (!this.isTop()) return null;
        this.showBar(message.token, message.barUrl);
        return { shown: true };
      case 'tsm.closeBar':
        if (message.token === this.barToken) this.removeBar();
        return { closed: true };
      case 'tsm.sizeList': {
        if (message.token !== this.token || !this.listFrame) return null;
        const height = frameHeight(message.height, listMinHeight, listMaxHeight);
        this.listFrame.style.height = `${height}px`;
        this.listChangedAt = this.now();
        return { height };
      }
      case 'tsm.sizeBar': {
        if (message.token !== this.barToken || !this.barFrame) return null;
        const height = frameHeight(message.height, barMinHeight, barMaxHeight);
        this.barFrame.style.height = `${height}px`;
        this.barChangedAt = this.now();
        return { height };
      }
      case 'tsm.passkeyDone': {
        const pending = this.passkeyRequest;
        if (!pending || pending.token !== message.token) return null;
        this.passkeyRequest = undefined;
        if (this.token === message.token) this.removeList();
        this.answerPage(pending.id, message.answer);
        return { answered: true };
      }
      default:
        return null;
    }
  }

  /** Asks the background for a list at this frame's login field ([at],
   *  else the focused one) and shows it; at a new-password field
   *  ([newPassword]) the list suggests a password. Answers whether one is
   *  shown. */
  async openList(at?: HTMLInputElement, newPassword = false): Promise<boolean> {
    this.refresh();
    if (newPassword ? this.newFields.length === 0 : !hasLogin(this.fields)) return false;
    const answer = (await this.api.runtime.sendMessage({
      op: 'tsm.openList',
      otpField: Boolean(this.fields.otp),
      newPassword,
    })) as { token?: string; listUrl?: string } | undefined;
    if (!answer?.token || !answer.listUrl) return false;
    this.removeList();
    this.token = answer.token;
    this.anchorField = at;
    this.showList(answer.listUrl);
    return true;
  }

  /** The bar "Save in Tom Secrets Manager?" at the top right of the page. */
  private showBar(token: string, barUrl: string): void {
    this.removeBar();
    const host = this.doc.createElement('tom-secrets-bar');
    const root = host.attachShadow({ mode: 'closed' });
    const frame = this.doc.createElement('iframe');
    frame.src = barUrl;
    frame.title = 'Tom Secrets Manager';
    frame.style.cssText =
      `width:${barWidth}px;height:${barFirstHeight}px;border:0;` +
      'border-radius:8px;box-shadow:0 4px 18px rgba(0,0,0,.25);background:#fff;';
    root.appendChild(frame);
    host.style.cssText =
      'all:initial;position:fixed;z-index:2147483647;top:12px;right:12px;';
    (this.doc.body ?? this.doc.documentElement).appendChild(host);
    this.barToken = token;
    this.barHost = host;
    this.barFrame = frame;
    this.barChangedAt = this.now();
  }

  private now(): number {
    return this.probe?.now() ?? Date.now();
  }

  /** The extension's elements in the page other than [except]. */
  private own(except: Element | undefined): Set<Element> {
    return new Set(
      [this.host, this.barHost, ...(this.icons?.hosts ?? [])].filter(
        (h): h is HTMLElement => !!h && h !== except,
      ),
    );
  }

  /** The viewport width a fixed element's `right` is measured from. */
  private clientWidth(): number {
    return this.doc.documentElement.clientWidth || (this.probe?.viewport().width ?? 0);
  }

  /** Why a click in the list must not be acted on, or undefined. */
  private listProblem(): string | undefined {
    const probe = this.probe;
    if (!probe) return undefined;
    const host = this.host;
    const frame = this.listFrame;
    const at = this.listAt;
    if (!host || !frame || !at) return msg('problemGone');
    const view = this.doc.defaultView;
    const height = Number.parseFloat(frame.style.height);
    const expected: Placed = at.fixed
      ? { left: this.clientWidth() - 12 - listWidth, top: 12, width: listWidth, height }
      : {
          left: at.left - (view?.scrollX ?? 0),
          top: at.top - (view?.scrollY ?? 0),
          width: listWidth,
          height,
        };
    return clickProblem(
      frame,
      host,
      probe,
      this.doc,
      expected,
      Math.max(this.listChangedAt, this.uiMovedAt),
      this.own(host),
    );
  }

  /** Why a click in the bar must not be acted on, or undefined. */
  private barProblem(): string | undefined {
    const probe = this.probe;
    if (!probe) return undefined;
    const host = this.barHost;
    const frame = this.barFrame;
    if (!host || !frame) return msg('problemGone');
    const height = Number.parseFloat(frame.style.height);
    return clickProblem(
      frame,
      host,
      probe,
      this.doc,
      { left: this.clientWidth() - 12 - barWidth, top: 12, width: barWidth, height },
      Math.max(this.barChangedAt, this.uiMovedAt),
      this.own(host),
    );
  }

  private removeBar(): void {
    this.barHost?.remove();
    this.barHost = undefined;
    this.barFrame = undefined;
    this.barToken = undefined;
  }

  /** The list at the anchor field, or at the top right of the page
   *  ([fixed]: a passkey sign-in, which has no field). */
  private showList(listUrl: string, fixed = false): void {
    const anchor = this.anchor();
    const host = this.doc.createElement('tom-secrets-list');
    const root = host.attachShadow({ mode: 'closed' });
    const frame = this.doc.createElement('iframe');
    frame.src = listUrl;
    frame.title = 'Tom Secrets Manager';
    frame.setAttribute('allow', 'clipboard-write');
    frame.style.cssText =
      `width:${listWidth}px;height:${listFirstHeight}px;border:0;` +
      'border-radius:8px;box-shadow:0 4px 18px rgba(0,0,0,.25);background:#fff;';
    root.appendChild(frame);
    const rect = anchor?.getBoundingClientRect();
    const view = this.doc.defaultView;
    const top = (rect ? rect.bottom : 16) + (view?.scrollY ?? 0) + 4;
    const left = Math.max(4, (rect ? rect.left : 16) + (view?.scrollX ?? 0));
    host.style.cssText = fixed
      ? 'all:initial;position:fixed;z-index:2147483647;top:12px;right:12px;'
      : `all:initial;position:absolute;z-index:2147483647;top:${top}px;left:${left}px;`;
    (this.doc.body ?? this.doc.documentElement).appendChild(host);
    this.host = host;
    this.listFrame = frame;
    this.listAt = { fixed, left, top };
    this.listChangedAt = this.now();
  }

  private removeList(): void {
    this.host?.remove();
    this.host = undefined;
    this.listFrame = undefined;
    this.listAt = undefined;
    this.token = undefined;
    this.anchorField = undefined;
  }

  private async closeList(tell: boolean): Promise<void> {
    const token = this.token;
    this.removeList();
    if (tell && token) {
      await this.api.runtime.sendMessage({ op: 'tsm.close', token }).catch(() => undefined);
    }
  }
}
