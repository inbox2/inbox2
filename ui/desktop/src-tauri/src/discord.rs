//! Discord on this computer, read only (docs/Discord.md).
//!
//! The Discord client keeps no message database, so there is nothing to read
//! from disk the way WhatsApp is read. It does run a local socket for other
//! apps (`discord-ipc-N`). With the person's own Discord application and their
//! approval in Discord (`messages.read`), the worker here lists their servers
//! and text channels, takes the recent messages the client hands out, and
//! subscribes to new, edited and deleted ones. Everything it sees goes into
//! `discord.db` next to the mail store, which is what the MCP tools read
//! (mcp/tools/discord.rs). Nothing is ever sent to Discord.
//!
//! Pictures are downloaded when a message is stored, because Discord's
//! attachment links expire; the `discordmedia://` protocol serves them to the
//! Discord tab (pages/discord).
//!
//! The socket has no command that lists DMs. A DM or group DM is found when a
//! message in it raises a notification (`rpc.notifications.read`); from then on
//! it is a channel of the "Direct messages" server ([`DM_SERVER`]).
//!
//! ponytail: files other than pictures stay links.

use std::io::{Read, Write};
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;

use rusqlite::{params, Connection};
use serde_json::{json, Value};

use crate::sync::commands::{SyncState, SECRET_KV_PREFIX};
use crate::sync::engine::SyncEngine;

const CLIENT_ID: &str = "discord_client_id";
const CLIENT_SECRET: &str = "discord_client_secret";
const TOKEN: &str = "discord_token";
const TOKEN_URL: &str = "https://discord.com/api/oauth2/token";
const SCOPES: [&str; 3] = ["rpc", "messages.read", "rpc.notifications.read"];
/// The server row that holds DMs and group DMs. Digits, as the tab's route expects; no real server has this id.
const DM_SERVER: &str = "0";
/// The kinds that hold messages: text (0), announcement (5), and their threads (10, 11, 12).
const TEXT_KINDS: [i64; 5] = [0, 5, 10, 11, 12];
/// A session ends after this long, and the next one lists the servers, channels
/// and threads again. That is the whole "new channel" story.
const RESYNC: Duration = Duration::from_secs(30 * 60);
const RETRY: Duration = Duration::from_secs(30);

// ── Socket ───────────────────────────────────────────────────────────────────

struct Conn {
    r: Box<dyn Read + Send>,
    w: Box<dyn Write + Send>,
}

#[cfg(unix)]
fn open(timeout: Duration) -> Result<Conn, String> {
    use std::os::unix::net::UnixStream;
    let dirs = ["XDG_RUNTIME_DIR", "TMPDIR", "TMP", "TEMP"].iter().filter_map(|k| std::env::var(k).ok()).chain(["/tmp".to_string()]);
    for dir in dirs {
        for n in 0..10 {
            if let Ok(s) = UnixStream::connect(PathBuf::from(&dir).join(format!("discord-ipc-{n}"))) {
                s.set_read_timeout(Some(timeout)).map_err(|e| e.to_string())?;
                let w = s.try_clone().map_err(|e| e.to_string())?;
                return Ok(Conn { r: Box::new(s), w: Box::new(w) });
            }
        }
    }
    Err("no Discord socket".into())
}

// ponytail: untested on Windows, and a pipe read has no timeout there, so the
// periodic resync only happens when Discord restarts.
#[cfg(not(unix))]
fn open(_timeout: Duration) -> Result<Conn, String> {
    for n in 0..10 {
        if let Ok(f) = std::fs::OpenOptions::new().read(true).write(true).open(format!(r"\\.\pipe\discord-ipc-{n}")) {
            let w = f.try_clone().map_err(|e| e.to_string())?;
            return Ok(Conn { r: Box::new(f), w: Box::new(w) });
        }
    }
    Err("no Discord socket".into())
}

static NONCE: AtomicU64 = AtomicU64::new(1);
/// Moves whenever a message is stored, edited or deleted: the tab's cue to reload.
static REVISION: AtomicU64 = AtomicU64::new(0);

impl Conn {
    fn send(&mut self, op: u32, v: &Value) -> Result<(), String> {
        let body = v.to_string().into_bytes();
        let mut frame = Vec::with_capacity(8 + body.len());
        frame.extend_from_slice(&op.to_le_bytes());
        frame.extend_from_slice(&(body.len() as u32).to_le_bytes());
        frame.extend_from_slice(&body);
        self.w.write_all(&frame).map_err(|e| e.to_string())
    }

    /// The next JSON frame. Pings are answered here; a close frame is an error.
    fn recv(&mut self) -> Result<Value, String> {
        loop {
            let mut head = [0u8; 8];
            self.r.read_exact(&mut head).map_err(|e| e.to_string())?;
            let op = u32::from_le_bytes(head[..4].try_into().unwrap());
            let len = u32::from_le_bytes(head[4..].try_into().unwrap()) as usize;
            if len > 32 << 20 {
                return Err("oversized frame".into());
            }
            let mut body = vec![0u8; len];
            self.r.read_exact(&mut body).map_err(|e| e.to_string())?;
            let v: Value = serde_json::from_slice(&body).map_err(|e| e.to_string())?;
            match op {
                3 => self.send(4, &v)?,
                2 => return Err(format!("Discord closed the socket: {v}")),
                _ => return Ok(v),
            }
        }
    }

    fn handshake(&mut self, client_id: &str) -> Result<(), String> {
        self.send(0, &json!({ "v": 1, "client_id": client_id }))?;
        self.recv().map(|_| ())
    }

    /// One command and its answer. Events that arrive in between go to `on_event`.
    fn call(&mut self, cmd: &str, evt: Option<&str>, args: Value, on_event: &mut dyn FnMut(&Value)) -> Result<Value, String> {
        let nonce = NONCE.fetch_add(1, Ordering::Relaxed).to_string();
        let mut frame = json!({ "cmd": cmd, "args": args, "nonce": nonce });
        if let Some(evt) = evt {
            frame["evt"] = json!(evt);
        }
        self.send(1, &frame)?;
        loop {
            let m = self.recv()?;
            if m["nonce"].as_str() != Some(&nonce) {
                on_event(&m);
            } else if m["evt"] == "ERROR" {
                return Err(m["data"]["message"].as_str().unwrap_or("error").to_string());
            } else {
                return Ok(m["data"].clone());
            }
        }
    }
}

// ── Store ────────────────────────────────────────────────────────────────────

fn db_path() -> PathBuf {
    crate::default_data_dir().join("discord.db")
}

fn migrate(db: &Connection) -> rusqlite::Result<()> {
    db.execute_batch(
        "PRAGMA journal_mode = WAL;
         CREATE TABLE IF NOT EXISTS servers (id TEXT PRIMARY KEY, name TEXT NOT NULL);
         CREATE TABLE IF NOT EXISTS channels (id TEXT PRIMARY KEY, server_id TEXT NOT NULL, name TEXT NOT NULL, position INTEGER NOT NULL DEFAULT 0);
         CREATE TABLE IF NOT EXISTS messages (
             id TEXT PRIMARY KEY, channel_id TEXT NOT NULL, author TEXT NOT NULL, content TEXT NOT NULL,
             embeds TEXT NOT NULL DEFAULT '', attachments TEXT NOT NULL DEFAULT '[]',
             reply_to TEXT, ts INTEGER NOT NULL, edited INTEGER NOT NULL DEFAULT 0);
         CREATE INDEX IF NOT EXISTS messages_by_channel ON messages (channel_id, ts);",
    )?;
    // Added after the first build: "duplicate column" on every later start is the expected answer.
    for column in ["servers ADD COLUMN icon TEXT", "messages ADD COLUMN avatar TEXT", "channels ADD COLUMN parent_id TEXT"] {
        let _ = db.execute(&format!("ALTER TABLE {column}"), []);
    }
    Ok(())
}

// ── Pictures ─────────────────────────────────────────────────────────────────

const PICTURE_MAX: u64 = 8 << 20;

fn media_dir() -> PathBuf {
    crate::default_data_dir().join("discord-media")
}

/// The stored file of a message's nth attachment: `<message id>-<n>.<ext>`.
fn media_name(message_id: &str, index: usize, filename: &str) -> String {
    let ext: String = filename.rsplit('.').next().unwrap_or("").chars().filter(char::is_ascii_alphanumeric).take(5).collect::<String>().to_lowercase();
    let id: String = message_id.chars().filter(char::is_ascii_digit).collect();
    format!("{id}-{index}.{}", if ext.is_empty() { "bin" } else { &ext })
}

/// Download a message's pictures while their links are still good.
fn fetch_media(m: &Value) {
    let Some(id) = m["id"].as_str() else { return };
    for (i, a) in m["attachments"].as_array().into_iter().flatten().enumerate() {
        let picture = a["content_type"].as_str().is_some_and(|t| t.starts_with("image/")) && a["size"].as_u64().unwrap_or(u64::MAX) <= PICTURE_MAX;
        let (Some(url), true) = (a["url"].as_str().filter(|u| u.starts_with("https://")), picture) else { continue };
        let path = media_dir().join(media_name(id, i, a["filename"].as_str().unwrap_or("")));
        if path.exists() {
            continue;
        }
        let answer = reqwest::blocking::Client::builder().timeout(Duration::from_secs(20)).build().and_then(|c| c.get(url).send()).and_then(|r| r.error_for_status());
        // Read to one byte over the limit, whatever size the server announced.
        let bytes = answer.map_err(|e| e.to_string()).and_then(|r| {
            let mut b = Vec::new();
            std::io::Read::read_to_end(&mut std::io::Read::take(r, PICTURE_MAX + 1), &mut b).map(|_| b).map_err(|e| e.to_string())
        });
        match bytes {
            Ok(b) if b.len() as u64 <= PICTURE_MAX => {
                let _ = std::fs::create_dir_all(media_dir());
                if let Err(e) = std::fs::write(&path, &b) {
                    log::warn!("[discord] picture not saved: {e}");
                }
            }
            Ok(_) => {}
            Err(e) => log::info!("[discord] picture not downloaded: {e}"),
        }
    }
}

/// Delete the stored pictures of one message (`<message id>-<n>.<ext>`).
fn remove_media(dir: &std::path::Path, message_id: &str) {
    let prefix = format!("{message_id}-");
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        if entry.file_name().to_string_lossy().starts_with(&prefix) {
            let _ = std::fs::remove_file(entry.path());
        }
    }
}

/// `discordmedia://localhost/<name>`: a stored picture, and nothing outside the folder.
pub fn serve_media(request: &tauri::http::Request<Vec<u8>>) -> tauri::http::Response<Vec<u8>> {
    let name = request.uri().path().trim_start_matches('/');
    let safe = !name.is_empty() && !name.starts_with('.') && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '.');
    let kind = match name.rsplit('.').next() {
        Some("png") => "image/png",
        Some("jpg" | "jpeg") => "image/jpeg",
        Some("gif") => "image/gif",
        Some("webp") => "image/webp",
        _ => "application/octet-stream",
    };
    match safe.then(|| std::fs::read(media_dir().join(name)).ok()).flatten() {
        Some(bytes) => tauri::http::Response::builder().header("Content-Type", kind).header("Cache-Control", "max-age=86400").body(bytes).unwrap(),
        None => tauri::http::Response::builder().status(404).body(Vec::new()).unwrap(),
    }
}

/// `None` until Discord has been connected once on this computer.
fn open_db() -> Result<Connection, String> {
    if !db_path().exists() {
        return Err("Discord isn't connected in Inbox2 on this computer.".into());
    }
    Connection::open(db_path()).map_err(|e| e.to_string())
}

fn ms(timestamp: &Value) -> i64 {
    timestamp.as_str().and_then(|t| chrono::DateTime::parse_from_rfc3339(t).ok()).map(|t| t.timestamp_millis()).unwrap_or(0)
}

fn local(ms: i64) -> Option<String> {
    use chrono::TimeZone;
    chrono::Local.timestamp_millis_opt(ms).single().map(|t| t.to_rfc3339())
}

/// Insert or update one message as the client reports it. An update without an
/// author is a partial one (Discord sends those for link previews): it changes
/// only what it carries.
fn save_message(db: &Connection, channel_id: &str, m: &Value) -> rusqlite::Result<()> {
    let Some(id) = m["id"].as_str() else { return Ok(()) };
    let embeds = m["embeds"].as_array().map(|list| {
        list.iter()
            .flat_map(|e| ["title", "description", "url"].map(|k| e[k].as_str().unwrap_or("")))
            .filter(|s| !s.is_empty())
            .collect::<Vec<_>>()
            .join("\n")
    });
    let attachments = m["attachments"].as_array().map(|list| {
        Value::from(list.iter().map(|a| json!({ "filename": a["filename"], "url": a["url"], "content_type": a["content_type"], "size": a["size"] })).collect::<Vec<_>>())
            .to_string()
    });
    let edited = !m["edited_timestamp"].is_null();
    if m["author"].is_null() {
        db.execute(
            "UPDATE messages SET content = COALESCE(?2, content), embeds = COALESCE(?3, embeds), attachments = COALESCE(?4, attachments), edited = edited OR ?5 WHERE id = ?1",
            params![id, m["content"].as_str(), embeds, attachments, edited],
        )?;
        return Ok(());
    }
    let avatar = match (m["author"]["id"].as_str(), m["author"]["avatar"].as_str()) {
        (Some(user), Some(hash)) => Some(format!("https://cdn.discordapp.com/avatars/{user}/{hash}.png?size=64")),
        _ => None,
    };
    // People are mentioned by id (`<@123>`); the message says who they are. Stored as
    // `<@Name>`, which reads well and still marks where the mention starts and ends.
    let mut content = m["content"].as_str().unwrap_or("").to_string();
    for person in m["mentions"].as_array().into_iter().flatten() {
        let name = ["global_name", "username"].iter().filter_map(|k| person[*k].as_str()).find(|s| !s.is_empty());
        if let (Some(id), Some(name)) = (person["id"].as_str(), name) {
            content = content.replace(&format!("<@{id}>"), &format!("<@{name}>")).replace(&format!("<@!{id}>"), &format!("<@{name}>"));
        }
    }
    let author = ["nick"].iter().filter_map(|k| m[*k].as_str()).chain(["global_name", "username"].iter().filter_map(|k| m["author"][*k].as_str())).find(|s| !s.is_empty()).unwrap_or("");
    db.execute(
        "INSERT INTO messages (id, channel_id, author, content, embeds, attachments, reply_to, ts, edited, avatar) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
         ON CONFLICT (id) DO UPDATE SET author = COALESCE(NULLIF(excluded.author, ''), author), content = CASE WHEN ?13 THEN excluded.content ELSE content END,
            embeds = COALESCE(?11, embeds), attachments = COALESCE(?12, attachments), edited = edited OR excluded.edited, avatar = COALESCE(excluded.avatar, avatar)",
        params![
            id,
            channel_id,
            author,
            content,
            embeds.clone().unwrap_or_default(),
            attachments.clone().unwrap_or_else(|| "[]".into()),
            m["message_reference"]["message_id"].as_str(),
            ms(&m["timestamp"]),
            edited,
            avatar,
            // An update that leaves these out keeps what is stored.
            embeds,
            attachments,
            m["content"].is_string()
        ],
    )?;
    Ok(())
}

/// A message event from a subscribed channel.
fn apply(db: &Connection, m: &Value) {
    let data = &m["data"];
    let result = match (m["evt"].as_str(), data["channel_id"].as_str()) {
        (Some("MESSAGE_CREATE" | "MESSAGE_UPDATE"), Some(channel)) => save_message(db, channel, &data["message"]),
        (Some("MESSAGE_DELETE"), _) => {
            if let Some(id) = data["message"]["id"].as_str().filter(|id| !id.is_empty() && id.bytes().all(|b| b.is_ascii_digit())) {
                remove_media(&media_dir(), id);
            }
            db.execute("DELETE FROM messages WHERE id = ?1", [data["message"]["id"].as_str()]).map(|_| ())
        }
        _ => Ok(()),
    };
    if let Err(e) = result {
        log::warn!("[discord] store: {e}");
    }
    REVISION.fetch_add(1, Ordering::Relaxed);
}

// ── Queries (the MCP tools; the tab when there is one) ───────────────────────

fn row_message(r: &rusqlite::Row) -> rusqlite::Result<Value> {
    let id: String = r.get(0)?;
    // `local`: the stored copy of a picture, for the tab (its link expires).
    let mut attachments = serde_json::from_str::<Vec<Value>>(&r.get::<_, String>(5)?).unwrap_or_default();
    for (i, a) in attachments.iter_mut().enumerate() {
        let name = media_name(&id, i, a["filename"].as_str().unwrap_or(""));
        if media_dir().join(&name).exists() {
            a["local"] = json!(name);
        }
    }
    Ok(json!({
        "id": id, "channel_id": r.get::<_, String>(1)?, "author": r.get::<_, String>(2)?,
        "content": r.get::<_, String>(3)?, "embeds": r.get::<_, String>(4)?, "attachments": attachments,
        "reply_to": r.get::<_, Option<String>>(6)?, "at": local(r.get(7)?), "edited": r.get::<_, bool>(8)?,
        "avatar": r.get::<_, Option<String>>(9)?,
    }))
}
const MESSAGE_COLUMNS: &str = "id, channel_id, author, content, embeds, attachments, reply_to, ts, edited, avatar";

fn channels_in(db: &Connection, query: &str) -> rusqlite::Result<Vec<Value>> {
    db.prepare(
        "SELECT c.id, s.name, c.name, COUNT(m.id), MAX(m.ts), s.id, c.parent_id FROM channels c JOIN servers s ON s.id = c.server_id
         LEFT JOIN messages m ON m.channel_id = c.id
         WHERE instr(lower(s.name || ' ' || c.name), lower(?1)) > 0 GROUP BY c.id
         ORDER BY s.name, c.position, c.parent_id IS NOT NULL, c.name",
    )?
    .query_map([query], |r| {
        Ok(json!({ "channel_id": r.get::<_, String>(0)?, "server_id": r.get::<_, String>(5)?, "server": r.get::<_, String>(1)?, "channel": r.get::<_, String>(2)?,
                   "parent_id": r.get::<_, Option<String>>(6)?,
                   "messages": r.get::<_, i64>(3)?, "last_at": r.get::<_, Option<i64>>(4)?.and_then(local) }))
    })?
    .collect()
}

/// The newest `limit` messages of a channel before message `before`, oldest first.
fn messages_in(db: &Connection, channel_id: &str, limit: i64, before: Option<&str>) -> rusqlite::Result<Vec<Value>> {
    // Two messages can share a millisecond: the id, which grows with time, decides.
    let (before_ts, before_id): (i64, i64) = match before {
        Some(id) => db.query_row("SELECT ts, CAST(id AS INTEGER) FROM messages WHERE id = ?1", [id], |r| Ok((r.get(0)?, r.get(1)?))).unwrap_or((i64::MAX, i64::MAX)),
        None => (i64::MAX, i64::MAX),
    };
    let mut rows: Vec<Value> = db
        .prepare(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE channel_id = ?1 AND (ts, CAST(id AS INTEGER)) < (?2, ?3) ORDER BY ts DESC, CAST(id AS INTEGER) DESC LIMIT ?4"))?
        .query_map(params![channel_id, before_ts, before_id, limit], row_message)?
        .collect::<rusqlite::Result<_>>()?;
    rows.reverse();
    Ok(rows)
}

// ponytail: a scan with one instr() per word; an FTS5 table when the archive makes this slow.
fn search_in(db: &Connection, query: &str, limit: i64, server: Option<&str>) -> rusqlite::Result<Vec<Value>> {
    let words: Vec<String> = query.split_whitespace().map(str::to_lowercase).collect();
    if words.is_empty() {
        return Ok(vec![]);
    }
    let mut filter = vec!["instr(lower(author || ' ' || content || ' ' || embeds), ?) > 0"; words.len()].join(" AND ");
    let mut values = words;
    // One server's channels only, before the limit: a busy server must not crowd out another's matches.
    if let Some(server) = server {
        filter += " AND channel_id IN (SELECT id FROM channels WHERE server_id = ?)";
        values.push(server.to_string());
    }
    db.prepare(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE {filter} ORDER BY ts DESC LIMIT {}", limit.clamp(1, 500)))?
        .query_map(rusqlite::params_from_iter(values), row_message)?
        .collect()
}

pub fn channels(query: &str) -> Result<Vec<Value>, String> {
    channels_in(&open_db()?, query).map_err(|e| e.to_string())
}
pub fn messages(channel_id: &str, limit: i64, before: Option<&str>) -> Result<Vec<Value>, String> {
    messages_in(&open_db()?, channel_id, limit, before).map_err(|e| e.to_string())
}
pub fn search(query: &str, limit: i64) -> Result<Vec<Value>, String> {
    search_in(&open_db()?, query, limit, None).map_err(|e| e.to_string())
}

// ── Sign-in ──────────────────────────────────────────────────────────────────

fn secret(engine: &SyncEngine, name: &str) -> Option<String> {
    engine.store().get_app_secret(&format!("{SECRET_KV_PREFIX}{name}")).ok().flatten().filter(|s| !s.is_empty())
}

fn stored_token(engine: &SyncEngine) -> Option<Value> {
    secret(engine, TOKEN).and_then(|t| serde_json::from_str(&t).ok())
}

fn store_secret(engine: &SyncEngine, name: &str, value: &str) -> Result<(), String> {
    engine.store().store_app_secret(&format!("{SECRET_KV_PREFIX}{name}"), value).map_err(|e| e.to_string())
}

/// A token request (a code or a refresh token). Stores nothing: the caller does.
fn exchange(id: &str, key: &str, grant: &[(&str, &str)]) -> Result<Value, String> {
    let mut form = vec![("client_id", id), ("client_secret", key)];
    form.extend_from_slice(grant);
    let resp = reqwest::blocking::Client::new().post(TOKEN_URL).form(&form).send().map_err(|e| e.to_string())?;
    if !resp.status().is_success() {
        return Err(format!("token request refused ({})", resp.status()));
    }
    let token: Value = resp.json().map_err(|e| e.to_string())?;
    token["access_token"].as_str().ok_or("no access token")?;
    Ok(token)
}

/// Sign the socket in with the stored token, refreshing it once when Discord refuses it.
fn authenticate(engine: &SyncEngine, conn: &mut Conn) -> Result<(), String> {
    let token = stored_token(engine).ok_or("not connected")?;
    let mut skip = |_: &Value| {};
    if conn.call("AUTHENTICATE", None, json!({ "access_token": token["access_token"] }), &mut skip).is_ok() {
        return Ok(());
    }
    let (id, key) = (secret(engine, CLIENT_ID).ok_or("no application id")?, secret(engine, CLIENT_SECRET).ok_or("no client secret")?);
    let fresh = exchange(&id, &key, &[("grant_type", "refresh_token"), ("refresh_token", token["refresh_token"].as_str().unwrap_or(""))])?;
    store_secret(engine, TOKEN, &fresh.to_string())?;
    conn.call("AUTHENTICATE", None, json!({ "access_token": fresh["access_token"] }), &mut skip).map(|_| ())
}

// ── Worker ───────────────────────────────────────────────────────────────────

fn save_channel(db: &Connection, id: &str, server_id: &str, name: &str, position: i64, parent: Option<&str>) -> rusqlite::Result<usize> {
    db.execute(
        "INSERT INTO channels (id, server_id, name, position, parent_id) VALUES (?1, ?2, ?3, ?4, ?5)
         ON CONFLICT (id) DO UPDATE SET name = excluded.name, position = excluded.position, parent_id = excluded.parent_id",
        params![id, server_id, name, position, parent],
    )
}

/// Store a channel's recent messages and subscribe to its events. Returns what
/// Discord said about the channel; null when the person may not read it.
fn sync_channel(conn: &mut Conn, db: &Connection, on_event: &mut dyn FnMut(&Value), channel_id: &str) -> Value {
    let detail = match conn.call("GET_CHANNEL", None, json!({ "channel_id": channel_id }), on_event) {
        Ok(detail) => detail,
        Err(e) => {
            log::info!("[discord] channel skipped: {e}");
            return Value::Null;
        }
    };
    for m in detail["messages"].as_array().into_iter().flatten() {
        if let Err(e) = save_message(db, channel_id, m) {
            log::warn!("[discord] store: {e}");
        }
        fetch_media(m);
    }
    REVISION.fetch_add(1, Ordering::Relaxed);
    for evt in ["MESSAGE_CREATE", "MESSAGE_UPDATE", "MESSAGE_DELETE"] {
        if let Err(e) = conn.call("SUBSCRIBE", Some(evt), json!({ "channel_id": channel_id }), on_event) {
            log::info!("[discord] {evt} not subscribed: {e}");
        }
    }
    detail
}

/// The name of a DM (type 1: the other person, who wrote the message of the
/// notification) or a group DM (type 3: its own name, else the notification's
/// title). None for every other kind of channel.
fn dm_name(detail: &Value, note: &Value) -> Option<String> {
    let author = &note["message"]["author"];
    let name = match detail["type"].as_i64()? {
        1 => author["global_name"].as_str().or(author["username"].as_str()),
        3 => detail["name"].as_str().filter(|n| !n.is_empty()).or(note["title"].as_str()),
        _ => None,
    }?;
    Some(name.to_string())
}

/// A notification for a channel that is not stored yet: when it is a DM, store it.
fn found_by_notification(conn: &mut Conn, db: &Connection, on_event: &mut dyn FnMut(&Value), note: &Value) -> rusqlite::Result<()> {
    let Some(channel_id) = note["channel_id"].as_str() else { return Ok(()) };
    if db.query_row("SELECT 1 FROM channels WHERE id = ?1", [channel_id], |_| Ok(())).is_ok() {
        return Ok(());
    }
    let detail = conn.call("GET_CHANNEL", None, json!({ "channel_id": channel_id }), on_event).unwrap_or(Value::Null);
    let Some(name) = dm_name(&detail, note) else { return Ok(()) };
    db.execute("INSERT OR IGNORE INTO servers (id, name) VALUES (?1, 'Direct messages')", [DM_SERVER])?;
    save_channel(db, channel_id, DM_SERVER, &name, 0, None)?;
    sync_channel(conn, db, on_event, channel_id);
    Ok(())
}

fn session(engine: &SyncEngine, db: &Connection) -> Result<(), String> {
    let id = secret(engine, CLIENT_ID).ok_or("no application id")?;
    let mut conn = open(RESYNC)?;
    conn.handshake(&id)?;
    authenticate(engine, &mut conn)?;
    // A notification can arrive in the middle of a command; it waits here until the command is done.
    let notes = std::cell::RefCell::new(Vec::new());
    let mut on_event = |m: &Value| {
        if m["evt"] == "NOTIFICATION_CREATE" {
            return notes.borrow_mut().push(m["data"].clone());
        }
        apply(db, m);
        fetch_media(&m["data"]["message"]);
    };
    let sql = |r: rusqlite::Result<usize>| r.map(|_| ()).map_err(|e| e.to_string());

    let guilds = conn.call("GET_GUILDS", None, json!({}), &mut on_event)?;
    for guild in guilds["guilds"].as_array().into_iter().flatten() {
        let Some(guild_id) = guild["id"].as_str() else { continue };
        // The list has no icons; the server itself does.
        let icon = guild["icon_url"].as_str().map(str::to_string).or_else(|| {
            let detail = conn.call("GET_GUILD", None, json!({ "guild_id": guild_id }), &mut on_event).ok()?;
            detail["icon_url"].as_str().map(str::to_string)
        });
        sql(db.execute(
            "INSERT INTO servers (id, name, icon) VALUES (?1, ?2, ?3) ON CONFLICT (id) DO UPDATE SET name = excluded.name, icon = excluded.icon",
            params![guild_id, guild["name"].as_str().unwrap_or(""), icon],
        ))?;
        let channels = conn.call("GET_CHANNELS", None, json!({ "guild_id": guild_id }), &mut on_event)?;
        for (position, channel) in channels["channels"].as_array().into_iter().flatten().enumerate() {
            let Some(channel_id) = channel["id"].as_str() else { continue };
            if !TEXT_KINDS.contains(&channel["type"].as_i64().unwrap_or(-1)) {
                continue;
            }
            let parent = channel["parent_id"].as_str().filter(|_| channel["type"].as_i64().unwrap_or(0) >= 10);
            sql(save_channel(db, channel_id, guild_id, channel["name"].as_str().unwrap_or(""), position as i64, parent))?;
            // Threads are not in the channel list. One shows in its parent as a message
            // that started it (flag 32, the thread has the message's id) or as a
            // "thread created" notice (type 18, pointing at the thread).
            let detail = sync_channel(&mut conn, db, &mut on_event, channel_id);
            for m in detail["messages"].as_array().into_iter().flatten() {
                let thread = match (m["type"].as_i64(), m["flags"].as_i64().unwrap_or(0) & 32 != 0) {
                    (Some(18), _) => m["message_reference"]["channel_id"].as_str(),
                    (_, true) => m["id"].as_str(),
                    _ => None,
                };
                let Some(thread_id) = thread.filter(|t| *t != channel_id) else { continue };
                let found = sync_channel(&mut conn, db, &mut on_event, thread_id);
                if let Some(name) = found["name"].as_str() {
                    sql(save_channel(db, thread_id, guild_id, name, position as i64, Some(channel_id)))?;
                }
            }
        }
    }
    // DMs found in earlier sessions, then the notifications that find new ones.
    // A sign-in from before DMs lacks the scope: Discord refuses, and DMs wait for a new Connect.
    let dms: Vec<String> = db
        .prepare("SELECT id FROM channels WHERE server_id = ?1")
        .and_then(|mut q| q.query_map([DM_SERVER], |r| r.get(0))?.collect())
        .map_err(|e| e.to_string())?;
    for channel_id in &dms {
        sync_channel(&mut conn, db, &mut on_event, channel_id);
    }
    if let Err(e) = conn.call("SUBSCRIBE", Some("NOTIFICATION_CREATE"), json!({}), &mut on_event) {
        log::info!("[discord] no DMs: {e}");
    }
    let started = std::time::Instant::now();
    loop {
        // Before the wait: the setup above can have queued some, and the next frame may be far off.
        loop {
            let Some(note) = notes.borrow_mut().pop() else { break };
            if let Err(e) = found_by_notification(&mut conn, db, &mut on_event, &note) {
                log::warn!("[discord] store: {e}");
            }
        }
        let m = conn.recv()?;
        // "Turn off" removes the token: nothing more is stored after it.
        if stored_token(engine).is_none() {
            return Err("turned off".into());
        }
        on_event(&m);
        if started.elapsed() > RESYNC {
            return Err("time to list the channels again".into());
        }
    }
}

/// Runs for the life of the app: idle until Discord is connected, then one
/// session after another. A session ends when Discord quits or goes quiet.
pub fn run(engine: Arc<SyncEngine>) {
    let mut db: Option<Connection> = None;
    loop {
        if stored_token(&engine).is_some() {
            if db.is_none() {
                db = Connection::open(db_path()).and_then(|c| migrate(&c).map(|_| c)).map_err(|e| log::warn!("[discord] store: {e}")).ok();
            }
            if let Some(db) = &db {
                if let Err(e) = session(&engine, db) {
                    log::info!("[discord] session ended: {e}");
                }
            }
        }
        std::thread::sleep(RETRY);
    }
}

// ── Commands ─────────────────────────────────────────────────────────────────

/// Store the person's Discord application and ask Discord for their approval.
/// Discord shows its own window; this returns when they answer it.
#[tauri::command]
pub async fn discord_connect(state: tauri::State<'_, SyncState>, client_id: String, client_secret: String) -> Result<(), String> {
    let engine = state.engine.clone();
    tauri::async_runtime::spawn_blocking(move || {
        let fail = |cause: String, reader: &str| {
            log::warn!("[discord] connect: {cause}");
            reader.to_string()
        };
        let (client_id, client_secret) = (client_id.trim(), client_secret.trim());
        let mut conn = open(Duration::from_secs(120)).map_err(|e| fail(e, "Open Discord on this computer, then try again."))?;
        conn.handshake(client_id).map_err(|e| fail(e, "Discord didn't accept the application ID."))?;
        let code = conn
            .call("AUTHORIZE", None, json!({ "client_id": client_id, "scopes": SCOPES }), &mut |_| {})
            .map_err(|e| fail(e, "Discord didn't approve. Check the redirect URL of the application."))?;
        let token = exchange(client_id, client_secret, &[("grant_type", "authorization_code"), ("code", code["code"].as_str().unwrap_or(""))])
            .map_err(|e| fail(e, "Discord didn't accept the client secret."))?;
        // Only now: a failed attempt leaves the earlier connection whole.
        for (name, value) in [(CLIENT_ID, client_id), (CLIENT_SECRET, client_secret), (TOKEN, token.to_string().as_str())] {
            store_secret(&engine, name, value).map_err(|e| fail(e, "Couldn't save the application."))?;
        }
        Ok(())
    })
    .await
    .map_err(|e| e.to_string())?
}

/// Forget the sign-in. The messages already stored stay.
#[tauri::command]
pub fn discord_disconnect(state: tauri::State<'_, SyncState>) -> Result<(), String> {
    for name in [TOKEN, CLIENT_SECRET, CLIENT_ID] {
        state.engine.store().delete_app_secret(&format!("{SECRET_KV_PREFIX}{name}")).map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// → `{ connected, servers: [{ id, name, icon }], messages, revision }`. The tab polls this and reloads when `revision` moves.
#[tauri::command]
pub fn discord_status(state: tauri::State<'_, SyncState>) -> Value {
    let db = open_db().ok();
    let servers: Vec<Value> = db
        .as_ref()
        .and_then(|db| {
            let mut q = db.prepare("SELECT id, name, icon FROM servers ORDER BY name").ok()?;
            let rows = q.query_map([], |r| Ok(json!({ "id": r.get::<_, String>(0)?, "name": r.get::<_, String>(1)?, "icon": r.get::<_, Option<String>>(2)? }))).ok()?;
            rows.collect::<rusqlite::Result<_>>().ok()
        })
        .unwrap_or_default();
    let messages = db.and_then(|db| db.query_row("SELECT COUNT(*) FROM messages", [], |r| r.get::<_, i64>(0)).ok()).unwrap_or(0);
    json!({ "connected": stored_token(&state.engine).is_some(), "servers": servers, "messages": messages, "revision": REVISION.load(Ordering::Relaxed) })
}

/// One server's stored messages where every word of `query` appears, newest first.
#[tauri::command]
pub fn discord_search(server_id: String, query: String, limit: i64) -> Result<Vec<Value>, String> {
    search_in(&open_db()?, &query, limit, Some(&server_id)).map_err(|e| e.to_string())
}

/// Show a channel in the Discord app itself.
#[tauri::command]
pub fn discord_open(channel_id: String) -> Result<(), String> {
    let server: String = open_db()?.query_row("SELECT server_id FROM channels WHERE id = ?1", [&channel_id], |r| r.get(0)).map_err(|e| e.to_string())?;
    let server = if server == DM_SERVER { "@me" } else { &server };
    tauri_plugin_opener::open_url(format!("discord://-/channels/{server}/{channel_id}"), None::<&str>).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn discord_channels() -> Result<Vec<Value>, String> {
    channels("")
}

/// The newest `limit` messages of a channel before message `before`, oldest first.
#[tauri::command]
pub fn discord_messages(channel_id: String, limit: i64, before: Option<String>) -> Result<Vec<Value>, String> {
    messages(&channel_id, limit.clamp(1, 500), before.as_deref())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_dm_is_named_after_the_other_person_and_a_server_channel_is_not_a_dm() {
        let note = json!({ "title": "orchard crew", "message": { "author": { "username": "lantern", "global_name": "Lantern" } } });
        assert_eq!(dm_name(&json!({ "type": 1, "name": "" }), &note).as_deref(), Some("Lantern"));
        assert_eq!(dm_name(&json!({ "type": 3, "name": "" }), &note).as_deref(), Some("orchard crew"));
        assert_eq!(dm_name(&json!({ "type": 3, "name": "shipyard" }), &note).as_deref(), Some("shipyard"));
        assert_eq!(dm_name(&json!({ "type": 0, "name": "general" }), &note), None);
        assert_eq!(dm_name(&Value::Null, &note), None);
    }

    #[test]
    fn a_deleted_message_takes_only_its_own_pictures() {
        let dir = std::env::temp_dir().join(format!("discord-media-test-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        for name in ["12-0.png", "12-1.jpg", "123-0.png"] {
            std::fs::write(dir.join(name), b"x").unwrap();
        }
        remove_media(&dir, "12");
        let left: Vec<_> = std::fs::read_dir(&dir).unwrap().flatten().map(|e| e.file_name()).collect();
        assert_eq!(left, ["123-0.png"]);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn messages_are_stored_updated_searched_and_deleted() {
        let db = Connection::open_in_memory().unwrap();
        migrate(&db).unwrap();
        db.execute("INSERT INTO servers (id, name) VALUES ('1', 'Orchard')", []).unwrap();
        save_channel(&db, "10", "1", "general", 0, None).unwrap();
        let event = |evt: &str, message: Value| json!({ "evt": evt, "data": { "channel_id": "10", "message": message } });

        apply(&db, &event("MESSAGE_CREATE", json!({
            "id": "100", "content": "The lantern order shipped", "timestamp": "2026-01-02T10:00:00.000Z",
            "author": { "username": "pim", "id": "7", "avatar": "abc" }, "nick": "Pim",
            "attachments": [{ "filename": "label.png", "url": "https://cdn.example/label.png", "size": 12, "proxy_url": "x" }],
            "embeds": [{ "title": "Tracking", "url": "https://example.test/t" }],
        })));
        apply(&db, &event("MESSAGE_CREATE", json!({ "id": "101", "content": "Thanks <@7>", "timestamp": "2026-01-02T10:01:00.000Z", "author": { "global_name": "Noor" }, "mentions": [{ "id": "7", "username": "pim" }] })));
        // A partial update (a link preview) keeps the text.
        apply(&db, &event("MESSAGE_UPDATE", json!({ "id": "100", "embeds": [{ "title": "Tracking page" }] })));

        let list = messages_in(&db, "10", 50, None).unwrap();
        assert_eq!(list.iter().map(|m| m["id"].as_str().unwrap()).collect::<Vec<_>>(), ["100", "101"]);
        assert_eq!(list[0]["author"], "Pim");
        assert_eq!(list[0]["avatar"], "https://cdn.discordapp.com/avatars/7/abc.png?size=64");
        assert_eq!(media_name("100", 0, "../La bel.PNG"), "100-0.png");
        assert_eq!(list[0]["content"], "The lantern order shipped");
        assert_eq!(list[0]["embeds"], "Tracking page");
        assert_eq!(list[0]["attachments"][0]["filename"], "label.png");
        assert_eq!(list[1]["author"], "Noor");
        assert_eq!(list[1]["content"], "Thanks <@pim>");
        assert_eq!(messages_in(&db, "10", 50, Some("101")).unwrap().len(), 1);

        // An update that names the author and leaves out the text keeps the text.
        apply(&db, &event("MESSAGE_UPDATE", json!({ "id": "100", "author": { "username": "pim", "id": "7" }, "nick": "Pim" })));
        let kept = &messages_in(&db, "10", 50, None).unwrap()[0];
        assert_eq!((&kept["content"], &kept["avatar"]), (&list[0]["content"], &list[0]["avatar"]));

        // Two messages in one millisecond: paging back skips neither.
        for id in ["99", "98"] {
            apply(&db, &event("MESSAGE_CREATE", json!({ "id": id, "content": "x", "timestamp": "2026-01-02T10:00:00.000Z", "author": { "username": "pim" } })));
        }
        let ids = |before| messages_in(&db, "10", 1, Some(before)).unwrap().iter().map(|m| m["id"].as_str().unwrap().to_string()).collect::<Vec<_>>();
        assert_eq!((ids("101"), ids("100"), ids("99")), (vec!["100".into()], vec!["99".into()], vec!["98".to_string()]));
        db.execute("DELETE FROM messages WHERE id IN ('98', '99')", []).unwrap();

        assert_eq!(search_in(&db, "LANTERN pim", 10, None).unwrap().len(), 1);
        assert_eq!(search_in(&db, "lantern noor", 10, None).unwrap().len(), 0);
        assert_eq!(search_in(&db, "lantern", 10, Some("1")).unwrap().len(), 1);
        assert_eq!(search_in(&db, "lantern", 10, Some("2")).unwrap().len(), 0);
        assert_eq!(channels_in(&db, "orch").unwrap()[0]["messages"], 2);

        apply(&db, &json!({ "evt": "MESSAGE_DELETE", "data": { "channel_id": "10", "message": { "id": "101" } } }));
        assert_eq!(messages_in(&db, "10", 50, None).unwrap().len(), 1);
    }
}
