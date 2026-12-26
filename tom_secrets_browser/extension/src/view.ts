// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The candidate list as the in-page list and the popup show it: the site,
// the service's state with what to do about it, the logins (title and user
// name, never a value) with a filter, and per login Fill and, for one with a
// TOTP, Copy code.

import { msg } from './i18n';
import type { BarAnswer, Candidate, HostError, ListAnswer } from './messages';

/** The product's name: never translated. */
const productName = 'Tom Secrets Manager';

/** What the view's buttons do. */
export interface ViewActions {
  fill(entryId: string): void;
  copyCode(entryId: string): void;
  unlock(): void;
  openApp(entryId?: string): void;
  frameSite(): void;
  close?(): void;
}

function el<K extends keyof HTMLElementTagNameMap>(
  doc: Document,
  tag: K,
  props: { text?: string; className?: string; id?: string } = {},
): HTMLElementTagNameMap[K] {
  const e = doc.createElement(tag);
  if (props.text !== undefined) e.textContent = props.text;
  if (props.className) e.className = props.className;
  if (props.id) e.id = props.id;
  return e;
}

function button(
  doc: Document,
  text: string,
  id: string,
  onClick: () => void,
  className?: string,
): HTMLButtonElement {
  const b = el(doc, 'button', { text, id, className });
  b.type = 'button';
  b.addEventListener('click', onClick);
  return b;
}

/** The close button of the list: the "×" with its name for a screen reader. */
function closeButton(doc: Document, onClick: () => void): HTMLButtonElement {
  const b = button(doc, '×', 'tsm-close', onClick, 'close');
  const label = msg('closeButton');
  b.title = label;
  b.setAttribute('aria-label', label);
  return b;
}

/** What the list says when the browser host does not start: this browser is
 *  not switched on in the app. */
export function noHostText(): string {
  return msg('errorNoHost');
}

/** What Safari's list says when the app does not answer its extension. */
export function noSafariAppText(): string {
  return msg('errorNoSafariApp');
}

/** A refusal in words. */
export function describeError(error: HostError): string {
  switch (error.kind) {
    case 'unreachable':
      return error.reason === 'safari_app' ? noSafariAppText() : noHostText();
    case 'denied':
      return error.reason === 'not_allowed_op'
        ? msg('errorHostNotRecognised')
        : msg('errorNotAllowed', error.message);
    case 'not_running':
      return msg('stateNotRunning');
    case 'locked':
      return msg('stateLocked');
    default:
      return error.message;
  }
}

/** Renders [answer] into [root] (emptied first). */
export function renderList(root: HTMLElement, answer: ListAnswer, actions: ViewActions): void {
  const doc = root.ownerDocument;
  root.replaceChildren();
  const header = el(doc, 'header');
  const heading = answer.passkey
    ? msg('listHeadingPasskey', answer.site)
    : answer.site
      ? msg('listHeadingLogins', answer.site)
      : productName;
  header.append(el(doc, 'strong', { text: heading }));
  if (actions.close) header.append(closeButton(doc, actions.close));
  root.append(header);

  if (answer.error) {
    root.append(el(doc, 'p', { text: describeError(answer.error), className: 'error', id: 'tsm-error' }));
    return;
  }
  if (answer.state === 'not_running') {
    root.append(el(doc, 'p', { text: msg('stateNotRunning'), id: 'tsm-state' }));
    root.append(button(doc, msg('buttonOpenApp'), 'tsm-open-app', () => actions.openApp(), 'primary'));
    return;
  }
  if (answer.state === 'locked') {
    root.append(el(doc, 'p', { text: msg('stateLocked'), id: 'tsm-state' }));
    root.append(button(doc, msg('buttonUnlock'), 'tsm-unlock', () => actions.unlock(), 'primary'));
    return;
  }
  if (answer.crossSite) {
    root.append(
      el(doc, 'p', {
        text: msg('crossSiteText', answer.crossSite, answer.site),
        id: 'tsm-cross-site',
      }),
    );
    root.append(
      button(
        doc,
        msg('crossSiteButton', answer.crossSite),
        'tsm-frame-site',
        () => actions.frameSite(),
        'primary',
      ),
    );
    return;
  }
  if (answer.candidates.length === 0) {
    root.append(
      el(doc, 'p', {
        text: msg('listNoCandidates'),
        id: 'tsm-none',
      }),
    );
    return;
  }
  const filter = el(doc, 'input', { id: 'tsm-filter' });
  filter.type = 'search';
  filter.placeholder = msg('filterPlaceholder');
  filter.setAttribute('aria-label', filter.placeholder);
  const list = el(doc, 'ul', { id: 'tsm-candidates' });
  const show = (query: string) => {
    list.replaceChildren(
      ...answer.candidates
        .filter((c) => matchesFilter(c, query))
        .map((c) => candidateItem(doc, c, actions)),
    );
  };
  filter.addEventListener('input', () => show(filter.value));
  if (answer.candidates.length > 5) root.append(filter);
  root.append(list);
  show('');
}

/** Whether [c] matches the filter [query] (title, user name, URL, realm). */
export function matchesFilter(c: Candidate, query: string): boolean {
  const q = query.trim().toLowerCase();
  if (!q) return true;
  return [c.title, c.userName, c.matchedUrl, c.realm ?? ''].some((t) => t.toLowerCase().includes(q));
}

function candidateItem(doc: Document, c: Candidate, actions: ViewActions): HTMLLIElement {
  const item = el(doc, 'li', { className: 'candidate' });
  item.dataset.entry = c.entryId;
  const fill = button(doc, '', `tsm-fill-${c.entryId}`, () => actions.fill(c.entryId));
  fill.className = 'fill';
  fill.append(el(doc, 'span', { text: c.title || c.matchedUrl, className: 'title' }));
  // The login's realm, after its title (protocol.md 6.15).
  if (c.realm) fill.append(el(doc, 'span', { text: c.realm, className: 'realm' }));
  fill.append(el(doc, 'span', { text: c.userName, className: 'user' }));
  item.append(fill);
  if (c.hasTotp) {
    item.append(button(doc, msg('buttonCopyCode'), `tsm-totp-${c.entryId}`, () => actions.copyCode(c.entryId)));
  }
  return item;
}

/** What the suggestion's buttons do. */
export interface SuggestionActions {
  use(password: string): void;
  another(): void;
  close?(): void;
}

/** A suggested password for a new-password field of [site]: shown, used
 *  (filled into the new-password fields) or replaced by another. */
export function renderSuggestion(
  root: HTMLElement,
  site: string,
  password: string,
  actions: SuggestionActions,
): void {
  const doc = root.ownerDocument;
  root.replaceChildren();
  const header = el(doc, 'header');
  header.append(el(doc, 'strong', { text: msg('suggestionHeading', site) }));
  if (actions.close) header.append(closeButton(doc, actions.close));
  root.append(header);
  root.append(
    el(doc, 'p', {
      text: msg('suggestionNote'),
    }),
  );
  root.append(el(doc, 'code', { text: password, id: 'tsm-suggestion', className: 'suggestion' }));
  const row = el(doc, 'div', { className: 'actions' });
  row.append(button(doc, msg('buttonUseSuggestion'), 'tsm-use-suggestion', () => actions.use(password), 'primary'));
  row.append(button(doc, msg('buttonAnotherSuggestion'), 'tsm-another', actions.another));
  root.append(row);
}

/** What the bar's buttons do. */
export interface BarActions {
  save(): void;
  notNow(): void;
  never(): void;
}

/** The bar "Save in Tom Secrets Manager?" for [answer]: never the password. */
export function renderBar(root: HTMLElement, answer: BarAnswer, actions: BarActions): void {
  const doc = root.ownerDocument;
  root.replaceChildren();
  const what =
    answer.state === 'changed'
      ? answer.userName
        ? msg('barUpdateUser', answer.userName, answer.site)
        : msg('barUpdate', answer.site)
      : answer.userName
        ? msg('barSaveUser', answer.userName, answer.site)
        : msg('barSave', answer.site);
  root.append(el(doc, 'strong', { text: msg('barTitle'), id: 'tsm-bar-title' }));
  root.append(el(doc, 'p', { text: what, id: 'tsm-bar-what' }));
  const row = el(doc, 'div', { className: 'actions' });
  row.append(button(doc, msg('barButtonSave'), 'tsm-bar-save', actions.save, 'primary'));
  row.append(button(doc, msg('barButtonNotNow'), 'tsm-bar-not-now', actions.notNow));
  row.append(button(doc, msg('barButtonNever'), 'tsm-bar-never', actions.never));
  root.append(row);
}

/** The bar after Save: where the login went, or why it did not. */
/** A notice at the top of the list or the bar: why a click did nothing
 *  (the page hid or covered it, a field was hidden). It replaces the one
 *  before. */
export function showNotice(root: HTMLElement, text: string): void {
  const doc = root.ownerDocument;
  root.querySelector('#tsm-notice')?.remove();
  root.prepend(el(doc, 'p', { text, id: 'tsm-notice', className: 'error' }));
}

export function renderBarOutcome(root: HTMLElement, error?: HostError): void {
  const doc = root.ownerDocument;
  root.replaceChildren();
  root.append(el(doc, 'strong', { text: productName }));
  root.append(
    el(doc, 'p', {
      id: 'tsm-bar-outcome',
      text: error
        ? error.kind === 'unavailable'
          ? msg('barOutcomeUnavailable')
          : error.kind === 'denied'
            ? msg('barOutcomeDenied')
            : describeError(error)
        : msg('barOutcomeSent'),
    }),
  );
}
