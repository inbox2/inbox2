# Discord on this computer

Read-only Discord for agents and for a tab per server (desktop). Inbox2 stores the messages of the person's Discord
servers as the Discord client on the same computer shows them, and the MCP server serves them.
Nothing is sent to Discord, and no bot joins a server.

## Why the local socket

- The Discord client keeps no message database on disk, so the WhatsApp method (read the
  client's own database, docs/Local-WhatsApp.md) has nothing to read.
- A bot reads only servers where the person may add one, and posts under its own name.
- Calling Discord's API with the person's own login token is against Discord's terms.
- The client runs a local socket for other apps (`discord-ipc-0` … `-9` in `$TMPDIR` or
  `$XDG_RUNTIME_DIR`; a named pipe on Windows). An application the person owns gets the
  `rpc`, `messages.read` and `rpc.notifications.read` scopes for its owner after one approval in
  Discord. Checked on 2026-12-14 and 2026-12-16 with an unreviewed application.

## Setup (the person)

1. Create an application at discord.com/developers.
2. On its OAuth2 page add `http://localhost` under Redirects, and copy the client secret.
3. In Inbox2: Add account › Social channels › **Use Discord on this computer**. Enter the
   application ID and the client secret, press **Connect**, and approve the request in Discord.

The ID, the secret and the token are stored encrypted in `app_secrets`
(`kv:discord_client_id`, `kv:discord_client_secret`, `kv:discord_token`).

## The worker (`src-tauri/src/discord.rs`)

`discord::run` starts with the app and idles until a token is stored. A session then:

1. connects to the socket, sends the handshake and `AUTHENTICATE` (one token refresh when
   Discord refuses the stored token);
2. `GET_GUILDS`, then `GET_CHANNELS` per server; text (0) and announcement (5) channels. Threads
   are not in that list: one is found through its parent's recent messages (a message with flag
   32 started a thread with the same id; a type 18 notice points at the thread) and stored with
   `parent_id`. A thread whose start is older than those messages is not found;
3. `GET_CHANNEL` per channel, which returns the recent messages the client holds (15 to 30 in
   the first check), and `SUBSCRIBE` to `MESSAGE_CREATE`, `MESSAGE_UPDATE`, `MESSAGE_DELETE`;
4. stores the DMs found earlier the same way and subscribes to `NOTIFICATION_CREATE` (see DMs);
5. applies events until the socket closes or 30 minutes have passed. The next session
   starts 30 seconds later and lists everything again, which is how a new channel is found.

Frames are `u32 op, u32 length` (little endian) plus JSON: op 0 handshake, 1 frame, 2 close,
3 ping, 4 pong.

## DMs and group DMs

The socket has no command that lists DMs, Discord refuses the `dm_channels.read` scope for an
unreviewed application, and its web API refuses the application's token (checked 2026-12-16).
A DM is found when a message in it raises a notification in Discord: the event carries the
channel id, `GET_CHANNEL` then returns the DM's recent messages (18 and 31 in the check), and
`SUBSCRIBE` works as for a server channel. The DM becomes a channel of the server row
`0`, "Direct messages", named after the other person (a group DM: its name, else the
notification's title), and later sessions sync it again from that row.

- A DM with no new message since the connect is not in the archive.
- Discord raises no notification for a muted DM, or for the conversation in view while Discord
  has focus.
- A sign-in from before 2026-12-16 lacks the scope. Turn Discord off in Inbox2 and connect again.

## Store (`discord.db`, next to `inbox2.db`)

`servers(id, name, icon)`, `channels(id, server_id, name, position, parent_id)` and
`messages(id, channel_id, author, content, embeds, attachments, reply_to, ts, edited, avatar)`.
`embeds` is the title, description and URL of each embed as text (bot posts are often embeds
only). `attachments` is JSON with `filename`, `url`, `content_type`, `size`. A deleted message
is removed. Pictures (an `image/*` attachment of 8 MB at most) are downloaded when the message
is stored, into `discord-media/<message id>-<n>.<ext>`, because Discord's attachment links
expire; the `discordmedia://localhost/<name>` protocol serves them. The archive starts on the day of connecting: older history is only what the client
hands out.

## MCP tools (read tier, `mcp/tools/discord.rs`)

| Tool | Parameters | Returns |
|---|---|---|
| `discord_channels` | `query?` | Channels by server, with the stored message count and the newest time |
| `discord_messages` | `channel_id`, `limit?`, `before?` | A channel's newest messages, oldest first |
| `discord_search` | `query`, `limit?` | Messages where every word appears in author, text or embeds |

## Tauri commands

`discord_connect(clientId, clientSecret)`, `discord_disconnect()` (forgets the sign-in, keeps
the stored messages), `discord_status()` → `{ connected, servers: [{ id, name, icon }], messages, revision }`,
`discord_channels()`, `discord_messages(channelId, limit, before?)`, `discord_open(channelId)` (shows
the channel in the Discord app through a `discord://` link).

## The tab (`ui/web/src/pages/discord/`, `lib/localDiscord.js`)

One tab per server after the WhatsApp tab (`ChromeBar`, route `/discord/:serverId`), with the
server's icon and name; a single server's tab reads "Discord" with Discord's symbol. The server's text channels are on the left; a click opens a channel as a column
next to the others (the WhatsApp tab's layout and `ChatThread`), and the open columns are
remembered per server and reorder by dragging their header. Threads sit indented under their
channel, and a filter box narrows the list. Everyone's messages sit on the left with name and
avatar; text is rendered from Discord's markdown (`lib/discordMarkdown.js`: code blocks, inline
code, bold, quotes, lists, custom emoji, channel links, timestamps; mentions are stored as names).
Pictures show inline and open larger on a click; other files are named. Where the WhatsApp tab
has its reply box, a column says "Read only" with **Reply in Discord**. The page re-points the accent tokens to Blurple `#5865F2`; the
icon is Discord's own symbol in white on Blurple (`public/channels/discord.svg`). One shared
4-second poll of `discord_status` feeds the tab bar and reloads the page when `revision` moves (a
message stored, edited or deleted). There is no reply box: the socket has no send command (asked on 2026-12-14, it answers
"Invalid command").

## Not built

- A second Discord account: connecting another one adds to the same archive.
- Sending, zoom and a gallery in the picture view, Discord in the global search.
- Older DMs: a DM enters the archive with its first notification (see DMs).
- Files other than pictures: only the link is stored, and Discord expires it.
- Messages that arrive while Discord or Inbox2 is closed, beyond what the client hands out.
- Windows is written but not tested.
