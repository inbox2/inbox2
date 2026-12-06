// The order of the channel tabs, as last arranged by drag & drop in the account
// switcher or the chrome tab strip. useAccounts sorts the merged list by it, so MX
// and external accounts interleave freely. Channels not in the list (new ones)
// keep their natural composition order at the end.
//
// The list holds stable ids (channelOrderId), not this device's account keys, so
// the account copy (`account/channel-order`) gives every device the same order.
import { useSyncExternalStore } from 'react';
import api from './api';
import log from './log';
import { createExternalStore } from './prefStore';
import { PROVIDER } from './providerTypes';
import { ACCOUNT_ORDER, ACCOUNT_ORDER_OWNER } from './storageKeys';

function read() {
  try { return JSON.parse(localStorage.getItem(ACCOUNT_ORDER)) || []; } catch { return []; }
}

let order = read();
let remoteFor = null; // the user whose account copy loaded: only then do saves go up
let loading = null;
let saving = Promise.resolve();
let edits = 0; // counts local changes, so a load knows one happened meanwhile
const store = createExternalStore(() => order);

// A channel's id on every device: the domain's public id, or a connected
// mailbox's provider and address (its account key differs per device).
export const channelOrderId = (a) => (
  a.provider_type === PROVIDER.INBOX2 ? a.key : `${a.provider_type}:${(a.email_address || a.key).toLowerCase()}`
);

// `accounts` in the saved order. `a.key` still matches an order saved before the
// ids were stable; channels not in it keep their composition order at the end.
export function sortByOrder(accounts, saved) {
  if (!saved.length) return accounts;
  const idx = new Map(saved.map((k, i) => [k, i]));
  const at = (a) => idx.get(channelOrderId(a)) ?? idx.get(a.key) ?? Infinity;
  return [...accounts].sort((a, b) => at(a) - at(b));
}

// The list to save after a drag left this device's channels as `orderedKeys`.
// Channels only another device has keep their place after them.
export function orderAfterDrag(orderedKeys, accounts, saved) {
  const idOf = new Map(accounts.map(a => [a.key, channelOrderId(a)]));
  const ids = orderedKeys.map(k => idOf.get(k) || k);
  return [...ids, ...saved.filter(k => !ids.includes(k) && !idOf.has(k))];
}

// An order saved before the ids were stable holds this device's account keys,
// which mean nothing on another device. Returns the rewritten list, or null
// when there is nothing to rewrite. `accounts` is already in the saved order.
export function withStableIds(accounts, saved) {
  const stale = accounts.some(a => !saved.includes(channelOrderId(a)) && saved.includes(a.key));
  if (!stale) return null;
  const known = new Set(accounts.flatMap(a => [a.key, channelOrderId(a)]));
  return [...accounts.map(channelOrderId), ...saved.filter(k => !known.has(k))];
}

function keep(ids) {
  order = ids;
  try { localStorage.setItem(ACCOUNT_ORDER, JSON.stringify(ids)); } catch { /* storage unavailable */ }
  store.emit();
}

// One save at a time, each sending the order as it is then: the last drag wins.
function push() {
  const uid = remoteFor;
  saving = saving.then(() => (uid && uid === remoteFor ? api.saveChannelOrder(order) : null))
    .catch((e) => log.warn('ChannelOrder', `save failed: ${e?.message || e}`));
}

export function setAccountOrder(ids) {
  edits += 1;
  keep(ids);
  if (remoteFor) push();
}

// Pull the account's order when `userId` signs in (null: signed out). An account
// that never saved one adopts this device's order, unless that order is another
// account's: then it starts empty.
export function loadRemoteAccountOrder(userId) {
  if (!userId) { remoteFor = null; loading = null; return null; }
  if (loading?.userId === userId) return loading.done;
  remoteFor = null;
  try {
    const owner = localStorage.getItem(ACCOUNT_ORDER_OWNER);
    if (owner && owner !== userId) keep([]);
    localStorage.setItem(ACCOUNT_ORDER_OWNER, userId);
  } catch { /* storage unavailable */ }
  const startedAt = edits;
  const done = (async () => {
    try {
      const { channel_order: saved } = await api.getChannelOrder();
      if (loading?.userId !== userId) return; // signed out or switched meanwhile
      remoteFor = userId;
      if (edits !== startedAt) push();        // arranged while loading: that wins
      else if (saved?.length) keep(saved);
      else if (order.length) push();
    } catch (e) {
      if (loading?.userId === userId) loading = null;
      log.warn('ChannelOrder', `load failed: ${e?.message || e}`);
    }
  })();
  loading = { userId, done };
  return done;
}

export default function useAccountOrder() {
  return useSyncExternalStore(store.subscribe, store.getSnapshot);
}
