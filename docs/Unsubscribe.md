# Unsubscribe

Leave a mailing list from the mail itself: one sender from a message's menu, or many at once from the command palette on the desktop. Connected mailboxes only (Gmail, Microsoft, IMAP); inbox2-hosted mail is not scanned yet.

## Routes

`ui/desktop/core/src/unsubscribe.rs` reads one message and builds a `Plan`. The clients try the routes in this order:

1. **One click** (RFC 8058). The message has `List-Unsubscribe: <https://…>` and `List-Unsubscribe-Post: List-Unsubscribe=One-Click`. The core sends the POST. Any 2xx is done. The host is resolved first and every address must be public; the connection is pinned to the checked address and redirects are not followed.
2. **A web page.** The header's URL, else the body's own unsubscribe link (`body_link`: English, Dutch, German, French, Spanish words, then a "manage preferences" link). Somebody has to finish it on the sender's site: the agent on the desktop, the person elsewhere.
3. **`mailto:` only.** The link is handed to the person. inbox2 never sends that mail for them.

The headers are not stored at sync, so `plan` fetches the message source from the provider. URLs must be public http(s): `public_url` drops `localhost`, bare hostnames and private addresses, because the URL comes out of an email.

A subscription is a sender in one mailbox (`subscription_id`: account key + address). One that was left is stored in the engine setting `unsubscribed_senders` (id → time). The scan lists it again only when it mails after that time.

## Scan

`unsubscribe::scan` reads the newest 3000 inbound inbox messages and groups the ones with an unsubscribe footer by mailbox and sender, most mail first. Each entry carries the sender's newest message: the plan is read from it.

## Desktop

`ui/desktop/src-tauri/src/unsubscribe.rs` holds the queue. Commands: `unsubscribe_scan`, `unsubscribe_start(items)`, `unsubscribe_stop`, `unsubscribe_open(url)`. Each change is an `unsubscribe-progress` event `{ id, status, detail, link, steps }` with status `queued | working | done | manual | failed | skipped`.

`steps` is the list the dialog shows under each sender: what was done, in order ("Sent a one-click request to …", "Opened …", "Clicked “Unsubscribe”", "Confirmed “Are you sure?”", "Went to …", "Filled in “Email”", "Chose “…”"). The queue and the browser tools write it (`step` in `mod.rs`), from the one-click answer and from each tool call as it runs: element names and addresses come from the page snapshot (`note_page`), never from the agent's own account. `detail` on a finished row is the reason in the reader's words: the agent's one-sentence `summary` (the prompt asks for the cause alone), or a fixed line ("Stopped after 4 minutes.", "Claude Code stopped before it finished.", "No unsubscribe link in this email."). Technical causes go to the log (`say`). The phones get the same `steps` in the outcome of `unsubscribe_message_json` (the one-click request and its answer) and show them under the result: the alert on iOS, iPadOS and visionOS, a dialog on Android.

Subscriptions run one at a time. For each: one click, else the agent, else `manual` with the link.

**The agent** is Claude Code, when it is installed and switched on in Settings (docs/Agentic-Filters.md). It runs once per subscription with a 240 second limit and ends by calling `done` with `unsubscribed`, `needs_person` or `failed`. The other CLI agents are not used: they would need a shell to reach the tools, and a shell agent does not belong on untrusted mail and pages.

**The browser** is a Tauri window labelled `unsubscribe`: on screen so the person can watch, never focused, a private session, and absent from `capabilities/default.json`, so its pages cannot call the app. A script injected before each page records `alert`/`confirm`/`prompt` (a confirm is accepted) and keeps popups in the window.

**The tools** are `email`, `open`, `snapshot`, `click`, `fill`, `select` and `done`: an MCP server on loopback (`POST /mcp`, JSON-RPC) behind a token that lives for one subscription. Claude Code gets it by `--mcp-config` and starts with `--tools ""`, so it has no shell and no files.

A page is returned as its text plus numbered visible controls; `click`/`fill`/`select` take the number. The bridge refuses password fields, non-public URLs and more than 40 calls per subscription. The agent never gets the mailbox: `email` returns the one message.

Limits: Stop takes effect after the running subscription. Controls inside cross-origin iframes are not in the snapshot. A login or a CAPTCHA ends as `manual`: **Open page** shows the sender's page in the same window.

**UI** (`ui/web`): `stores/unsubscribeStore.js`, `components/UnsubscribeDialog`, the command palette entry "Unsubscribe from newsletters" (every sender ticked to start) and "Unsubscribe" in a message's menu when its body has a footer. A thread's right-click menu in the inbox, the unified inbox and search offers it too: `hooks/useThreadUnsubscribe.js` asks `unsubscribe_in_thread` (core `in_thread`: the newest inbound mail with a footer in that thread) when the menu opens. A body is stored only once a thread has been opened, and most unread mail has none. With no footer on record, `in_thread` takes the newest messages with no stored body (three at most), reads each source from the provider when the menu opens, and offers the action for the first one where `plan` finds a route: a `List-Unsubscribe` header or a link in the source's body. A run started from one mail ends with **Delete email** beside Done; the menu that started it passes the delete (`startOne(sender, { onDelete })`). The command-palette run has no Delete.

## iOS, visionOS and Android

The reader's menu and the inbox row's menu have "Unsubscribe" on mail with a footer, in the same place in both (after Reply, Reply all, Forward and the listen item). iOS shares the flow in `Views/UnsubscribeFlow.swift` (`InboxStore.newsletterThreads` marks the loaded rows once each); Android in `ui/components/Unsubscribe.kt` (the row looks its thread up when the menu opens). The result has **Delete** beside OK, which deletes the thread. It calls `unsubscribe_message_json` (FFI): one click where the sender takes it, else the sender's page opens in the in-app browser (`InAppBrowser.swift`, `InAppBrowserScreen.kt`) for the person to finish. There is no agent and no mass flow on these clients; `unsubscribe_scan_json` is there for when one is built.
