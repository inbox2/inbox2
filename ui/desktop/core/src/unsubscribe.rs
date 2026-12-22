//! Unsubscribe: how to leave a mailing list, read from one of its messages, and
//! which senders in the inbox are mailing lists at all. Shared by every client:
//! the desktop adds a local agent that works the sender's website
//! (`src-tauri/src/unsubscribe.rs`); the phones open the link for the person.
//!
//! Three routes, best first:
//! 1. RFC 8058 one-click: `List-Unsubscribe` holds an https URL and
//!    `List-Unsubscribe-Post` says `List-Unsubscribe=One-Click`. One POST, done.
//! 2. A web link: the header's URL, else the body's "unsubscribe" link. Someone
//!    (the agent, or the person) has to finish it on the website.
//! 3. `mailto:` only: offered to the person, never sent for them.
//!
//! ponytail: connected mailboxes only (Gmail/Microsoft/IMAP). inbox2-hosted mail
//! lives in the `mx_*` mirror as JSON payloads; add a second scan when asked.

use std::collections::HashMap;
use std::net::{IpAddr, ToSocketAddrs};
use std::sync::OnceLock;
use std::time::Duration;

use regex::Regex;
use rusqlite::{params, Connection};
use serde::Serialize;

use crate::sync::engine::SyncEngine;
use crate::sync::model::ConversationStatus;

macro_rules! re {
    ($pat:expr) => {{
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| Regex::new($pat).expect("unsubscribe regex"))
    }};
}

/// How one message says its list can be left.
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize)]
pub struct Plan {
    /// The sender's bare address, lower-cased.
    pub sender: String,
    /// An https URL that takes the RFC 8058 one-click POST.
    pub one_click: Option<String>,
    /// A web page where the list can be left (header first, then the body).
    pub link: Option<String>,
    /// A `mailto:` target from the header.
    pub mailto: Option<String>,
}

/// A sender that looks like a mailing list, for the mass-unsubscribe list.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Newsletter {
    /// Mailbox and sender together: the same sender in two mailboxes is two
    /// subscriptions.
    pub id: String,
    pub address: String,
    pub name: String,
    /// How many of its messages are in the inbox.
    pub count: u32,
    /// Its newest message: the one the unsubscribe is read from.
    pub message_key: String,
    pub account_key: String,
    pub subject: String,
    pub last_at: String,
}

const UNSUBSCRIBED_SETTING: &str = "unsubscribed_senders";
/// Newest inbox messages the scan reads. ponytail: a fixed window keeps the body
/// LIKE scan to a second or two; page through older mail if people ask.
const SCAN_WINDOW: u32 = 3000;

fn anchor() -> &'static Regex {
    re!(r#"(?is)<a\b[^>]*?\bhref\s*=\s*["']([^"']+)["'][^>]*>(.*?)</a>"#)
}
fn tag() -> &'static Regex {
    re!(r"<[^>]*>")
}
fn url_plain() -> &'static Regex {
    re!(r#"https?://[^\s<>"')\]]+"#)
}
// English, Dutch, German, French, Spanish: the words the link itself carries.
fn leave_word() -> &'static Regex {
    re!(r"(?i)unsubscribe|uitschrijven|afmelden|opt[- ]?out|abmelden|abbestellen|d[ée]sabonner|d[ée]sinscri|cancelar (?:la )?suscripci|darse de baja")
}
fn prefs_word() -> &'static Regex {
    re!(r"(?i)(?:e-?mail|notification|subscription|communication)[- ]preferences|manage (?:your )?(?:preferences|subscription)|voorkeuren")
}

/// The key of one subscription: a sender in one mailbox.
pub fn subscription_id(account_key: &str, address: &str) -> String {
    format!("{account_key} {}", address.to_lowercase())
}

/// `Name <a@b.c>` → `a@b.c`, lower-cased. A bare address passes through.
pub fn bare_address(from: &str) -> String {
    let inner = match (from.rfind('<'), from.rfind('>')) {
        (Some(a), Some(b)) if a < b => &from[a + 1..b],
        _ => from,
    };
    inner.trim().to_lowercase()
}

fn display_name(from: &str) -> String {
    let name = from.split('<').next().unwrap_or("").trim().trim_matches('"').trim();
    if name.is_empty() { bare_address(from) } else { name.to_string() }
}

/// Only public https/http hosts: the URL comes out of an email, and a POST to
/// `localhost` or a LAN address is a request the sender should not get to make.
/// This checks the written host; [`one_click`] also checks what it resolves to.
pub fn public_url(raw: &str, https_only: bool) -> Option<String> {
    let url = url::Url::parse(raw.trim()).ok()?;
    match url.scheme() {
        "https" => {}
        "http" if !https_only => {}
        _ => return None,
    }
    let private = match url.host()? {
        url::Host::Domain(d) => d.eq_ignore_ascii_case("localhost") || !d.contains('.'),
        url::Host::Ipv4(ip) => private_ip(IpAddr::V4(ip)),
        url::Host::Ipv6(ip) => private_ip(IpAddr::V6(ip)),
    };
    (!private).then(|| url.to_string())
}

/// Resolve a web address (blocking) and give its first address, or nothing when
/// it does not resolve or any of its addresses is private.
fn public_addr(url: &url::Url) -> Option<std::net::SocketAddr> {
    let addrs: Vec<_> = (url.host_str()?, url.port_or_known_default()?).to_socket_addrs().ok()?.collect();
    if addrs.iter().any(|a| private_ip(a.ip())) {
        return None;
    }
    addrs.first().copied()
}

/// Whether a page may load in the unsubscribe window: `public_url`, and the
/// name resolves only to public addresses. Blocks on the lookup.
// ponytail: checked at navigation, not pinned, so a name that changes its
// answer between this lookup and the webview's gets through; pin through a
// proxy if that matters.
pub fn public_page(url: &url::Url) -> bool {
    url.scheme() == "about" || (public_url(url.as_str(), false).is_some() && public_addr(url).is_some())
}

fn private_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(ip) => {
            let [a, b, c, _] = ip.octets();
            ip.is_loopback() || ip.is_private() || ip.is_link_local() || ip.is_multicast() || ip.is_documentation()
                || a == 0                                  // "this network"
                || (a == 100 && (b & 0xc0) == 64)          // shared space (carrier NAT, mesh VPNs)
                || (a == 192 && b == 0 && c == 0)          // protocol assignments
                || (a == 198 && (b & 0xfe) == 18)          // benchmarking
                || a >= 240                                // reserved and broadcast
        }
        IpAddr::V6(ip) => match ip.to_ipv4_mapped() {
            Some(v4) => private_ip(IpAddr::V4(v4)),
            None => ip.is_loopback() || ip.is_unspecified() || ip.is_multicast() || (ip.segments()[0] & 0xfe00) == 0xfc00 || (ip.segments()[0] & 0xffc0) == 0xfe80,
        },
    }
}

/// Read the `List-Unsubscribe` headers out of a raw RFC822 source.
fn from_headers(raw: &str, plan: &mut Plan) {
    let Ok((headers, _)) = mailparse::parse_headers(raw.as_bytes()) else { return };
    let get = |name: &str| {
        headers.iter().find(|h| h.get_key_ref().eq_ignore_ascii_case(name)).map(|h| h.get_value())
    };
    let Some(list) = get("List-Unsubscribe") else { return };
    let mut https = None;
    for entry in list.split('<').skip(1).filter_map(|s| s.split('>').next()) {
        let entry: String = entry.split_whitespace().collect(); // folded URLs carry stray spaces
        if entry.to_lowercase().starts_with("mailto:") {
            plan.mailto.get_or_insert(entry);
        } else if let Some(url) = public_url(&entry, false) {
            if url.starts_with("https://") {
                https.get_or_insert(url.clone());
            }
            plan.link.get_or_insert(url);
        }
    }
    let one_click = get("List-Unsubscribe-Post")
        .is_some_and(|v| v.to_lowercase().contains("list-unsubscribe=one-click"));
    if one_click {
        plan.one_click = https;
    }
}

/// The body's own unsubscribe link: an anchor whose text or address says so,
/// else a "manage preferences" link, else a bare URL with the word in it.
pub fn body_link(html: &str, plain: &str) -> Option<String> {
    let mut prefs = None;
    for cap in anchor().captures_iter(html) {
        let href = cap[1].replace("&amp;", "&");
        let Some(url) = public_url(&href, false) else { continue };
        let text = tag().replace_all(&cap[2], " ");
        if leave_word().is_match(&text) || leave_word().is_match(&href) {
            return Some(url);
        }
        if prefs.is_none() && prefs_word().is_match(&text) {
            prefs = Some(url);
        }
    }
    prefs.or_else(|| {
        url_plain()
            .find_iter(plain)
            .map(|m| m.as_str())
            .find(|u| leave_word().is_match(u))
            .and_then(|u| public_url(u, false))
    })
}

/// Every public web link in the body as (text, address), for an agent that has
/// to find the unsubscribe link itself.
pub fn links(html: &str) -> Vec<(String, String)> {
    anchor()
        .captures_iter(html)
        .filter_map(|cap| {
            let url = public_url(&cap[1].replace("&amp;", "&"), false)?;
            let text = tag().replace_all(&cap[2], " ").split_whitespace().collect::<Vec<_>>().join(" ");
            Some((text, url))
        })
        .take(120)
        .collect()
}

/// Build the plan from a message's parts. Pure: `source` is the raw RFC822 text
/// (may be empty or a headerless reconstruction), the bodies are as stored.
pub fn plan_from(from: &str, source: &str, html: &str, plain: &str) -> Plan {
    let mut plan = Plan { sender: bare_address(from), ..Plan::default() };
    from_headers(source, &mut plan);
    if plan.link.is_none() {
        plan.link = body_link(html, plain);
    }
    // The body is fetched when a thread is first opened. Before that the stored
    // bodies are empty, and the link comes from the source's own body.
    if plan.link.is_none() && html.is_empty() && plain.is_empty() && !source.is_empty() {
        let parsed = crate::sync::mime::parse_message(source.as_bytes());
        plan.link = body_link(parsed.body_html.as_deref().unwrap_or(""), parsed.body_plain.as_deref().unwrap_or(""));
    }
    plan
}

/// The plan for one stored message: its real source from the provider (for the
/// headers, which the sync layer does not keep) plus the stored bodies.
pub async fn plan(engine: &SyncEngine, account_key: &str, message_key: &str) -> Result<Plan, String> {
    let (from, html, plain) = {
        let conn = engine.store().connection();
        let conn = conn.lock();
        conn.query_row(
            "SELECT coalesce(from_address,''), coalesce(body_html,''), coalesce(body_plain,'')
             FROM messages WHERE key = ?1",
            params![message_key],
            |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?, r.get::<_, String>(2)?)),
        )
        .map_err(|e| format!("message not found: {e}"))?
    };
    // No source is not fatal: the body link still works.
    let source = match engine.interactive_provider(account_key) {
        Ok(p) => p.get_message_source(message_key).await.unwrap_or_default(),
        Err(_) => String::new(),
    };
    Ok(plan_from(&from, &source, &html, &plain))
}

/// The RFC 8058 POST. Any 2xx is the sender's "done".
///
/// The address comes out of an email, so the request goes only to a public
/// address: the host is resolved here, every address it has must be public, and
/// the connection is pinned to the one that was checked. Redirects are not
/// followed (a redirect counts as "not done" and the web route takes over).
pub async fn one_click(url: &str) -> Result<(), String> {
    let url = public_url(url, true).ok_or("not a public https address")?;
    let parsed = url::Url::parse(&url).map_err(|e| e.to_string())?;
    let host = parsed.host_str().ok_or("no host")?.to_string();
    let lookup = parsed.clone();
    let addr = tokio::task::spawn_blocking(move || public_addr(&lookup))
        .await
        .map_err(|e| e.to_string())?
        .ok_or("the sender's address is not public")?;
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(20))
        .redirect(reqwest::redirect::Policy::none())
        .no_proxy() // a proxy would resolve the name itself, past the check
        .resolve(&host, addr)
        .build()
        .map_err(|e| e.to_string())?;
    let res = client
        .post(&url)
        .header("Content-Type", "application/x-www-form-urlencoded")
        .body("List-Unsubscribe=One-Click")
        .send()
        .await
        .map_err(|e| e.to_string())?;
    if res.status().is_success() {
        Ok(())
    } else {
        Err(format!("the sender answered {}", res.status().as_u16()))
    }
}

/// What a client without an agent ends up with (the phones; the desktop when
/// no agent is switched on): done by one click, or a link for the person.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Outcome {
    /// `done`, `manual` or `failed`: the same words the desktop queue reports.
    pub status: &'static str,
    pub detail: String,
    /// The sender's page (or a `mailto:`) to finish on, for `manual`.
    pub link: Option<String>,
    /// What was done, in order, for the person to read.
    pub steps: Vec<String>,
}

/// The steps every client shows for the part without an agent.
pub const STEP_ACCEPTED: &str = "The sender accepted the request";
pub const STEP_REFUSED: &str = "The sender refused the request";
pub const STEP_FOUND_LINK: &str = "Found the unsubscribe link in the email";
pub fn step_sent(url: &str) -> String {
    format!("Sent a one-click request to {}", place(url))
}

/// A page's address inside a step: host and path, no query.
pub fn place(url: &str) -> String {
    match url::Url::parse(url) {
        Ok(u) => format!("{}{}", u.host_str().unwrap_or(""), u.path().trim_end_matches('/')),
        Err(_) => String::new(),
    }
}

pub const DONE: &str = "done";
pub const MANUAL: &str = "manual";
pub const FAILED: &str = "failed";

/// What is left for the person when nothing could do it for them.
pub fn by_hand(plan: &Plan) -> Outcome {
    match (&plan.link, &plan.mailto) {
        (Some(link), _) => Outcome { status: MANUAL, detail: "Finish on the sender's page.".into(), link: Some(link.clone()), steps: vec![] },
        (None, Some(mailto)) => Outcome { status: MANUAL, detail: "Send the sender an email to unsubscribe.".into(), link: Some(mailto.clone()), steps: vec![] },
        (None, None) => Outcome { status: FAILED, detail: "No unsubscribe link in this email.".into(), link: None, steps: vec![] },
    }
}

/// Unsubscribe from one message's sender as far as that goes without an agent.
pub async fn run(engine: &SyncEngine, account_key: &str, message_key: &str) -> Outcome {
    let plan = match plan(engine, account_key, message_key).await {
        Ok(plan) => plan,
        Err(e) => {
            log::warn!("unsubscribe: {e}");
            return Outcome { status: FAILED, detail: "This email is gone from the mailbox.".into(), link: None, steps: vec![] };
        }
    };
    let mut steps = Vec::new();
    if let Some(url) = &plan.one_click {
        steps.push(step_sent(url));
        if one_click(url).await.is_ok() {
            mark_unsubscribed(engine, account_key, &plan.sender);
            steps.push(STEP_ACCEPTED.into());
            return Outcome { status: DONE, detail: String::new(), link: None, steps };
        }
        steps.push(STEP_REFUSED.into());
    }
    if plan.link.is_some() {
        steps.push(STEP_FOUND_LINK.into());
    }
    Outcome { steps, ..by_hand(&plan) }
}

fn unsubscribed(engine: &SyncEngine) -> HashMap<String, String> {
    engine
        .store()
        .get_engine_setting(UNSUBSCRIBED_SETTING)
        .ok()
        .flatten()
        .and_then(|v| serde_json::from_str(&v).ok())
        .unwrap_or_default()
}

/// Remember that this mailbox left this sender, so the next scan does not list
/// it again (unless it keeps mailing: see [`scan`]).
pub fn mark_unsubscribed(engine: &SyncEngine, account_key: &str, address: &str) {
    let mut map = unsubscribed(engine);
    map.insert(subscription_id(account_key, address), chrono::Utc::now().to_rfc3339());
    if let Ok(json) = serde_json::to_string(&map) {
        let _ = engine.store().set_engine_setting(UNSUBSCRIBED_SETTING, &json);
    }
}

/// Senders whose mail in the inbox carries an unsubscribe footer, per mailbox,
/// most mail first. A sender already left is listed again only if it mailed since.
pub fn scan(engine: &SyncEngine) -> Result<Vec<Newsletter>, String> {
    let left = unsubscribed(engine);
    let conn = engine.store().connection();
    let conn = conn.lock();
    let mut found = scan_conn(&conn).map_err(|e| e.to_string())?;
    found.retain(|n| left.get(&n.id).is_none_or(|at| n.last_at.as_str() > at.as_str()));
    Ok(found)
}

/// A body with an unsubscribe footer, on the `messages` alias `m`.
const FOOTER_SQL: &str = "(m.body_html LIKE '%unsubscribe%' OR m.body_plain LIKE '%unsubscribe%'
            OR m.body_html LIKE '%uitschrijven%' OR m.body_plain LIKE '%uitschrijven%'
            OR m.body_html LIKE '%afmelden%' OR m.body_plain LIKE '%afmelden%'
            OR m.body_html LIKE '%opt out%' OR m.body_html LIKE '%opt-out%'
            OR m.body_html LIKE '%abmelden%' OR m.body_html LIKE '%sabonner%')";

/// What a thread's menu unsubscribes from: the newest mail from someone else in
/// one thread of a connected mailbox that carries an unsubscribe footer.
///
/// A body is stored only once a thread has been opened. With no footer on
/// record, the newest messages with no stored body are the candidates, and
/// their real source decides: the thread offers the action for the first one
/// where [`plan`] finds a route (a provider call each, when the menu opens).
// ponytail: at most IN_THREAD_CANDIDATES sources per menu; a longer thread of
// unopened mail is not searched further.
pub async fn in_thread(engine: &SyncEngine, conversation_key: &str) -> Result<Option<Newsletter>, String> {
    let found = {
        let conn = engine.store().connection();
        let conn = conn.lock();
        in_thread_conn(&conn, conversation_key).map_err(|e| e.to_string())?
    };
    for (newsletter, has_footer) in found {
        if has_footer {
            return Ok(Some(newsletter));
        }
        let plan = plan(engine, &newsletter.account_key, &newsletter.message_key).await?;
        if plan.one_click.is_some() || plan.link.is_some() || plan.mailto.is_some() {
            return Ok(Some(newsletter));
        }
    }
    Ok(None)
}

const IN_THREAD_CANDIDATES: usize = 3;

/// The candidates, each with whether its stored body has a footer. A message
/// with a footer comes before a newer one whose body is not stored.
fn in_thread_conn(conn: &Connection, conversation_key: &str) -> rusqlite::Result<Vec<(Newsletter, bool)>> {
    conn.prepare(
        &format!(
            "SELECT m.key, m.account_key, m.from_address, coalesce(m.subject,''), coalesce(m.created_at,''),
                    {FOOTER_SQL} AS has_footer
             FROM messages m
             WHERE m.conversation_key = ?1 AND m.is_inbound = 1 AND m.is_draft = 0 AND m.channel IS NULL
               AND m.account_key IS NOT NULL AND m.from_address IS NOT NULL
               AND ({FOOTER_SQL} OR (m.body_html IS NULL AND m.body_plain IS NULL))
             ORDER BY has_footer DESC, m.created_at DESC LIMIT {IN_THREAD_CANDIDATES}"
        ))?
        .query_map(params![conversation_key], |r| {
            let (account_key, from): (String, String) = (r.get(1)?, r.get(2)?);
            let address = bare_address(&from);
            let newsletter = Newsletter {
                id: subscription_id(&account_key, &address),
                address,
                name: display_name(&from),
                count: 1,
                message_key: r.get(0)?,
                account_key,
                subject: r.get(3)?,
                last_at: r.get(4)?,
            };
            Ok((newsletter, r.get::<_, Option<bool>>(5)?.unwrap_or(false)))
        })?
        .collect()
}

fn scan_conn(conn: &Connection) -> rusqlite::Result<Vec<Newsletter>> {
    // LIKE is ASCII case-insensitive and does not copy the body the way lower() does.
    let mut stmt = conn.prepare(&format!(
        "SELECT m.key, m.account_key, m.from_address, coalesce(m.subject,''), coalesce(m.created_at,'')
         FROM (SELECT m.* FROM messages m JOIN conversations c ON c.key = m.conversation_key
               WHERE m.is_inbound = 1 AND m.is_draft = 0 AND m.channel IS NULL
                 AND m.account_key IS NOT NULL AND m.from_address IS NOT NULL AND c.status = ?1
               ORDER BY m.created_at DESC LIMIT ?2) m
         WHERE {FOOTER_SQL}
         ORDER BY m.created_at DESC"
    ))?;
    let rows = stmt.query_map(params![ConversationStatus::Open.as_str(), SCAN_WINDOW], |r| {
        Ok((
            r.get::<_, String>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, String>(2)?,
            r.get::<_, String>(3)?,
            r.get::<_, String>(4)?,
        ))
    })?;
    // Newest first, so the first row per sender is the one to keep.
    let mut by_sender: HashMap<String, Newsletter> = HashMap::new();
    for row in rows {
        let (message_key, account_key, from, subject, last_at) = row?;
        let address = bare_address(&from);
        if !address.contains('@') {
            continue;
        }
        let id = subscription_id(&account_key, &address);
        by_sender
            .entry(id.clone())
            .and_modify(|n| n.count += 1)
            .or_insert_with(|| Newsletter {
                id,
                address,
                name: display_name(&from),
                count: 1,
                message_key,
                account_key,
                subject,
                last_at,
            });
    }
    let mut out: Vec<_> = by_sender.into_values().collect();
    out.sort_by(|a, b| b.count.cmp(&a.count).then_with(|| a.name.to_lowercase().cmp(&b.name.to_lowercase())));
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SOURCE: &str = "From: Orchard Weekly <news@orchard.test>\r\n\
List-Unsubscribe: <mailto:leave@orchard.test?subject=unsubscribe>,\r\n <https://orchard.test/u/abc\r\n 123>\r\n\
List-Unsubscribe-Post: List-Unsubscribe=One-Click\r\n\
Subject: Apples\r\n\r\nbody";

    #[test]
    fn one_click_needs_the_post_header_and_https() {
        let plan = plan_from("Orchard Weekly <News@Orchard.test>", SOURCE, "", "");
        assert_eq!(plan.sender, "news@orchard.test");
        assert_eq!(plan.one_click.as_deref(), Some("https://orchard.test/u/abc123"));
        assert_eq!(plan.link.as_deref(), Some("https://orchard.test/u/abc123"));
        assert_eq!(plan.mailto.as_deref(), Some("mailto:leave@orchard.test?subject=unsubscribe"));

        let no_post = SOURCE.replace("List-Unsubscribe-Post: List-Unsubscribe=One-Click\r\n", "");
        let plan = plan_from("news@orchard.test", &no_post, "", "");
        assert_eq!(plan.one_click, None);
        assert!(plan.link.is_some());

        let http = SOURCE.replace("https://", "http://");
        assert_eq!(plan_from("a@b.test", &http, "", "").one_click, None);
    }

    #[test]
    fn only_public_addresses_pass() {
        for ip in ["127.0.0.1", "10.1.2.3", "100.64.0.1", "100.127.255.254", "169.254.1.1", "192.0.0.8", "198.18.0.1", "224.0.0.1", "240.0.0.1", "0.1.2.3", "::1", "fd00::1", "::ffff:100.64.0.1"] {
            assert!(private_ip(ip.parse().unwrap()), "{ip}");
        }
        for ip in ["93.184.216.34", "100.63.255.255", "100.128.0.1", "2606:4700::1111"] {
            assert!(!private_ip(ip.parse().unwrap()), "{ip}");
        }
    }

    #[test]
    fn body_link_is_the_fallback_and_skips_private_hosts() {
        let html = r#"<a href="https://orchard.test/shop">Shop</a>
            <a href="https://orchard.test/prefs">Manage your preferences</a>
            <a href="http://192.168.1.1/unsubscribe">Unsubscribe</a>
            <a href="https://orchard.test/leave?x=1&amp;y=2"><span>Uitschrijven</span></a>"#;
        let plan = plan_from("a@orchard.test", "", html, "");
        assert_eq!(plan.link.as_deref(), Some("https://orchard.test/leave?x=1&y=2"));
        assert_eq!(plan.one_click, None);

        assert_eq!(
            body_link(r#"<a href="https://orchard.test/prefs">Email preferences</a>"#, "").as_deref(),
            Some("https://orchard.test/prefs")
        );
        assert_eq!(
            body_link("", "To stop: https://orchard.test/unsubscribe/9 thanks").as_deref(),
            Some("https://orchard.test/unsubscribe/9")
        );
        assert_eq!(body_link("<a href=\"https://orchard.test/\">Home</a>", "hello"), None);
        assert_eq!(public_url("https://localhost/x", true), None);
        assert_eq!(public_url("javascript:alert(1)", false), None);
    }

    #[test]
    fn plan_reads_the_link_from_the_source_when_no_body_is_stored() {
        let source = "From: Orchard <news@orchard.test>\r\nContent-Type: text/html\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n<a href=3D\"https://orchard.test/leave?u=3D1\">Unsub=\r\nscribe</a>\r\n";
        let plan = plan_from("Orchard <news@orchard.test>", source, "", "");
        assert_eq!(plan.link.as_deref(), Some("https://orchard.test/leave?u=1"));
        // A stored body wins: the source body is not read.
        let plan = plan_from("Orchard <news@orchard.test>", source, "<p>hello</p>", "");
        assert_eq!(plan.link, None);
    }

    #[test]
    fn scan_groups_inbox_senders_with_a_footer() {
        let conn = Connection::open_in_memory().unwrap();
        conn.execute_batch(crate::SCHEMA_SQL).unwrap();
        let add = |key: &str, conv: &str, status: &str, from: &str, body: &str, at: &str| {
            conn.execute(
                "INSERT OR IGNORE INTO conversations (key, organization_id, status) VALUES (?1, 'o', ?2)",
                params![conv, status],
            )
            .unwrap();
            conn.execute(
                "INSERT INTO messages (key, conversation_key, organization_id, from_address, subject, body_html, account_key, created_at)
                 VALUES (?1, ?2, 'o', ?3, ?1, ?4, 'acc', ?5)",
                params![key, conv, from, body, at],
            )
            .unwrap();
        };
        let keys = |found: Vec<(Newsletter, bool)>| found.into_iter().map(|(n, footer)| (n.message_key, footer)).collect::<Vec<_>>();
        add("m1", "c1", "open", "Orchard <news@orchard.test>", "<a>Unsubscribe</a>", "2026-01-01");
        add("m2", "c2", "open", "Orchard <NEWS@orchard.test>", "click to UNSUBSCRIBE", "2026-01-03");
        add("m3", "c3", "open", "Shipyard <hi@shipyard.test>", "Uitschrijven kan hier", "2026-01-02");
        add("m4", "c4", "open", "A person <p@shipyard.test>", "see you tomorrow", "2026-01-02");
        add("m5", "c5", "trash", "Gone <gone@orchard.test>", "unsubscribe", "2026-01-02");
        // The same sender in a second mailbox is its own subscription.
        conn.execute("INSERT INTO conversations (key, organization_id, status) VALUES ('c6', 'o', 'open')", []).unwrap();
        conn.execute(
            "INSERT INTO messages (key, conversation_key, organization_id, from_address, body_html, account_key, created_at)
             VALUES ('m6', 'c6', 'o', 'news@orchard.test', 'unsubscribe', 'acc2', '2026-01-01')",
            [],
        )
        .unwrap();

        assert_eq!(keys(in_thread_conn(&conn, "c2").unwrap()), [("m2".to_string(), true)]);
        assert_eq!(in_thread_conn(&conn, "c4").unwrap(), []);
        // A body that is not stored yet is a candidate, without a footer on record.
        conn.execute("INSERT INTO conversations (key, organization_id, status) VALUES ('c7', 'o', 'open')", []).unwrap();
        conn.execute(
            "INSERT INTO messages (key, conversation_key, organization_id, from_address, account_key, created_at)
             VALUES ('m7', 'c7', 'o', 'news@orchard.test', 'acc', '2026-01-04')",
            [],
        )
        .unwrap();
        assert_eq!(keys(in_thread_conn(&conn, "c7").unwrap()), [("m7".to_string(), false)]);
        // An older message with a footer comes before a newer one with no stored body.
        conn.execute(
            "INSERT INTO messages (key, conversation_key, organization_id, from_address, account_key, created_at)
             VALUES ('m8', 'c2', 'o', 'news@orchard.test', 'acc', '2026-01-09')",
            [],
        )
        .unwrap();
        assert_eq!(keys(in_thread_conn(&conn, "c2").unwrap()), [("m2".to_string(), true), ("m8".to_string(), false)]);
        // A fetched, empty body is not a candidate.
        conn.execute("UPDATE messages SET body_plain = '' WHERE key = 'm7'", []).unwrap();
        assert_eq!(in_thread_conn(&conn, "c7").unwrap(), []);
        conn.execute("DELETE FROM messages WHERE key IN ('m7', 'm8')", []).unwrap();

        let found = scan_conn(&conn).unwrap();
        assert_eq!(found.len(), 3);
        assert!(found.iter().any(|n| n.id == "acc2 news@orchard.test" && n.count == 1));
        assert_eq!((found[0].address.as_str(), found[0].count, found[0].message_key.as_str()), ("news@orchard.test", 2, "m2"));
        assert_eq!(found[0].name, "Orchard");
        assert_eq!(found[0].id, "acc news@orchard.test");
        assert!(found.iter().any(|n| n.address == "hi@shipyard.test"));
        assert!(private_ip("127.0.0.1".parse().unwrap()) && private_ip("::ffff:10.0.0.1".parse().unwrap()));
        assert!(!private_ip("93.184.216.34".parse().unwrap()));
    }
}
