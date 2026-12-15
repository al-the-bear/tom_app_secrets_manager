// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// Whether the list's or the bar's own frame is seen by the user, as the
// browser reports it (IntersectionObserver v2, `trackVisibility`): false
// when anything of the page covers the frame, or makes it transparent,
// filtered or transformed, even an element that lets the clicks through.
// Chromium answers it; a browser without it (Firefox, Safari) answers
// nothing, and the content script's own checks (visibility.ts) decide
// there.

import { msg } from './i18n';

/** The browser's answer for the frame of [doc]: a function telling whether
 *  the frame is seen now (`undefined`: the browser does not tell). */
export function watchSeen(doc: Document): () => boolean | undefined {
  const Observer = doc.defaultView?.IntersectionObserver;
  if (!Observer) return () => undefined;
  let seen: boolean | undefined;
  try {
    const observer = new Observer(
      (entries) => {
        for (const e of entries) {
          const v = (e as IntersectionObserverEntry & { isVisible?: boolean }).isVisible;
          seen = typeof v === 'boolean' ? v : undefined;
        }
      },
      { threshold: [1], trackVisibility: true, delay: 100 } as IntersectionObserverInit,
    );
    observer.observe(doc.documentElement);
  } catch {
    return () => undefined;
  }
  return () => seen;
}

/** What the list says when the browser reports its frame as not seen. */
export function notSeenListText(): string {
  return msg('notSeenList');
}

/** What the bar says when the browser reports its frame as not seen. */
export function notSeenBarText(): string {
  return msg('notSeenBar');
}
