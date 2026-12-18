// Discord on this computer (desktop, docs/Discord.md): the messages the engine
// has stored from the Discord client (ui/desktop/src-tauri/src/discord.rs).
// Read only. Pictures come through its `discordmedia://` protocol.
import { useSyncExternalStore } from 'react';
import { invoke } from '@tauri-apps/api/core';
import { isTauri } from './tauri';

export const DISCORD_PATH = 'discord';

export const discordChannels = () => invoke('discord_channels');
/** The newest `limit` messages of a channel before message `before`, oldest first. */
export const discordMessages = (channelId, { limit = 100, before = null } = {}) => invoke('discord_messages', { channelId, limit, before });
/** One server's stored messages where every word appears, newest first. */
export const discordSearch = (serverId, query, limit = 200) => invoke('discord_search', { serverId, query, limit });
/** Show a channel in the Discord app. */
export const discordOpen = (channelId) => invoke('discord_open', { channelId });
export const discordMediaUrl = (name) => `discordmedia://localhost/${encodeURIComponent(name)}`;

// One shared poll: the tab bar (a tab per server) and the open page read it,
// and `revision` moving (a message stored, edited or deleted) is the page's cue to reload.
// ponytail: polls on every desktop, connected or not; an engine event when that costs anything.
const idle = { connected: false, servers: [], messages: 0, revision: 0, loaded: false };
let snapshot = idle;
const listeners = new Set();
let timer = null;
export const discordPollNow = () => invoke('discord_status')
  .then((status) => {
    const next = { ...status, loaded: true };
    if (JSON.stringify(next) === JSON.stringify(snapshot)) return;
    snapshot = next;
    listeners.forEach(notify => notify());
  })
  .catch(() => {});
function subscribe(notify) {
  listeners.add(notify);
  if (!timer) { discordPollNow(); timer = setInterval(discordPollNow, 4000); }
  return () => {
    listeners.delete(notify);
    if (!listeners.size) { clearInterval(timer); timer = null; }
  };
}
const noop = () => () => {};

/** Live `{ connected, servers: [{ id, name, icon }], messages, revision, loaded }`. */
export const useDiscordStatus = () => useSyncExternalStore(isTauri() ? subscribe : noop, () => snapshot);
