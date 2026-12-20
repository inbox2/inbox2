// Remove active content from a parsed email body, for the hosts that have no
// DOMPurify (the iOS and Android readers run this bundle alone). Same lists the
// web path feeds to DOMPurify, so one rule decides what a mail may carry:
// no script, form, base, meta refresh, frame, object, embed or link element, no
// on* handler, no javascript: URL.
import { BLOCKED_TAGS, BLOCKED_ATTR } from './blockRemoteContent.js';

// `background` stays: blockRemoteContent stashes it so the image proxy can load it.
const DROP_ATTR = BLOCKED_ATTR.filter((a) => a !== 'background');
const URL_ATTR = ['href', 'src', 'action', 'xlink:href'];
// Browsers skip tabs, newlines and control characters inside a scheme.
const scriptUrl = (v) => /^(javascript|vbscript):/i.test(v.replace(/[\u0000- ]/g, ''));

export function stripActiveContent(root) {
  if (!root) return;
  for (const el of root.querySelectorAll(BLOCKED_TAGS.join(','))) el.remove();
  for (const el of root.querySelectorAll('*')) {
    for (const { name, value } of [...el.attributes]) {
      const n = name.toLowerCase();
      if (n.startsWith('on') || DROP_ATTR.includes(n) || (URL_ATTR.includes(n) && scriptUrl(value))) {
        el.removeAttribute(name);
      }
    }
  }
}
