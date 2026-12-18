// IPC for unsubscribing (desktop only): the per-message action and the mass
// flow from the command palette. The work happens in Rust
// (ui/desktop/src-tauri/src/unsubscribe.rs); this file is the wire.
import { isTauri } from './tauri';

async function call(cmd, args) {
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke(cmd, args);
}

// Where one subscription stands. Mirrors `Status` in unsubscribe.rs.
export const UNSUB_STATUS = {
  QUEUED: 'queued',
  WORKING: 'working',
  DONE: 'done',
  MANUAL: 'manual',
  FAILED: 'failed',
  SKIPPED: 'skipped',
};

// The agent that works the senders' pages (`CLAUDE` in unsubscribe.rs).
export const UNSUB_AGENT = 'claude-code';

// One subscription: a sender in one mailbox (`subscription_id` in the core).
export const subscriptionId = (accountKey, address) => `${accountKey} ${(address || '').toLowerCase()}`;

// A subscription that is still going to change.
export const isPending = (status) => status === UNSUB_STATUS.QUEUED || status === UNSUB_STATUS.WORKING;

// Does this body carry an unsubscribe footer? Decides whether a message offers
// the action at all. Same words as the engine's scan (core/src/unsubscribe.rs).
const FOOTER = /unsubscribe|uitschrijven|afmelden|opt[- ]out|abmelden|sabonner/i;
export const looksLikeNewsletter = (body) => FOOTER.test(body || '');

export function scanNewsletters() {
  return isTauri() ? call('unsubscribe_scan') : Promise.resolve([]);
}

// The newsletter in one thread of a connected mailbox, or null: the sender in
// the shape `startUnsubscribe` takes.
export function newsletterInThread(conversationKey) {
  return isTauri() ? call('unsubscribe_in_thread', { conversationKey }) : Promise.resolve(null);
}

// items: [{ id, address, name, message_key, account_key }]
export function startUnsubscribe(items) {
  return call('unsubscribe_start', { items });
}

export function stopUnsubscribe() {
  return call('unsubscribe_stop');
}

// Show the sender's page in the unsubscribe window. A mailto: goes to the mail
// handler instead.
export async function openUnsubscribeLink(url) {
  if (/^mailto:/i.test(url)) {
    const { openLink } = await import('./openLink');
    return openLink(url);
  }
  return call('unsubscribe_open', { url });
}

export async function onUnsubscribeProgress(handler) {
  const { listen } = await import('@tauri-apps/api/event');
  return listen('unsubscribe-progress', (e) => handler(e.payload));
}
