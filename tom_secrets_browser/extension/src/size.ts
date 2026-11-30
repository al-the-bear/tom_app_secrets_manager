// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

// The list and the bar tell the background how tall their content is, so
// the frame the content script made for them in the page is sized to it
// (they cannot reach the page themselves: another origin).

import type { ExtensionApi } from './api';

/** The height of [root]'s content, in whole CSS pixels. */
export function contentHeight(root: HTMLElement): number {
  return Math.ceil(root.getBoundingClientRect().height);
}

/** Reports [root]'s height for [token] now and whenever it changes (a
 *  render, a filter narrowing the list, a line wrapping). */
export function reportSize(api: ExtensionApi, token: string, root: HTMLElement): void {
  let last = -1;
  const report = () => {
    const height = contentHeight(root);
    if (height === last || height <= 0) return;
    last = height;
    void api.runtime.sendMessage({ op: 'tsm.size', token, height }).catch(() => undefined);
  };
  report();
  const Observer = root.ownerDocument.defaultView?.ResizeObserver;
  if (Observer) new Observer(report).observe(root);
}
