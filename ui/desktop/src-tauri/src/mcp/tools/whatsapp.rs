//! WhatsApp for agents: the same read-only queries the WhatsApp tab runs over
//! WhatsApp Desktop's own database (docs/Local-WhatsApp.md). Read only; sending
//! stays in the app.

use serde_json::{json, Value};

use crate::mcp::protocol::ToolResult;
use super::attachments::{content_block, MAX_BYTES};
use crate::sync::interactive::AttachmentRef;
use crate::whatsapp::{media_file_path, wa_chats, wa_messages, wa_search};

/// Unix ms as local RFC 3339, so "tomorrow at three" in a chat reads against the right day.
fn local(ms: i64) -> Option<String> {
    use chrono::TimeZone;
    chrono::Local.timestamp_millis_opt(ms).single().map(|t| t.to_rfc3339())
}

fn limit(params: &Value, default: i64) -> i64 {
    params["limit"].as_i64().unwrap_or(default).clamp(1, 500)
}

pub(super) fn exec_chats(params: &Value) -> ToolResult {
    let query = params["query"].as_str().unwrap_or("").to_lowercase();
    let limit = limit(params, 50) as usize;
    match tauri::async_runtime::block_on(wa_chats()) {
        Ok(chats) => ToolResult::json(
            &chats
                .iter()
                .filter(|c| query.is_empty() || c.name.to_lowercase().contains(&query))
                .take(limit)
                .map(|c| {
                    json!({
                        "chat_id": c.id, "name": c.name, "is_group": c.is_group, "archived": c.archived,
                        "unread": c.unread, "last_text": c.last_text, "last_at": local(c.last_at),
                    })
                })
                .collect::<Vec<_>>(),
        ),
        Err(e) => ToolResult::error(e),
    }
}

pub(super) fn exec_messages(params: &Value) -> ToolResult {
    let Some(chat_id) = params["chat_id"].as_i64() else {
        return ToolResult::error("chat_id is required".into());
    };
    // wa_messages takes any id; only a chat the list shows (not removed, not hidden) is readable.
    // ponytail: loads the chat list per call; a by-id lookup if that gets slow.
    match tauri::async_runtime::block_on(wa_chats()) {
        Ok(chats) if chats.iter().any(|c| c.id == chat_id) => {}
        Ok(_) => return ToolResult::error("No such chat".into()),
        Err(e) => return ToolResult::error(e),
    }
    let page = wa_messages(chat_id, params["before"].as_i64(), None, Some(limit(params, 50)));
    match tauri::async_runtime::block_on(page) {
        Ok(page) => ToolResult::json(&json!({
            "has_earlier": page.has_earlier,
            "messages": page.messages.iter().map(|m| json!({
                "id": m.id, "at": local(m.at), "from_me": m.from_me, "sender": m.sender, "text": m.text,
                // False: the file was never downloaded on this Mac, so whatsapp_media has nothing to return.
                "attachment_downloaded": m.media.as_ref().map(|a| a.path.is_some()),
                "attachment": m.media.as_ref().and_then(|a| a.name.clone().or(a.title.clone())),
            })).collect::<Vec<_>>(),
        })),
        Err(e) => ToolResult::error(e),
    }
}

/// The file of one message: a picture as an image, a voice note or document as a
/// file. The app reads it, under the access the person gave Inbox2 for WhatsApp.
pub(super) fn exec_media(params: &Value) -> ToolResult {
    let (Some(chat_id), Some(id)) = (params["chat_id"].as_i64(), params["message_id"].as_i64()) else {
        return ToolResult::error("chat_id and message_id are required".into());
    };
    // Same rule as whatsapp_messages: only a chat the list shows is readable.
    match tauri::async_runtime::block_on(wa_chats()) {
        Ok(chats) if chats.iter().any(|c| c.id == chat_id) => {}
        Ok(_) => return ToolResult::error("No such chat".into()),
        Err(e) => return ToolResult::error(e),
    }
    let page = match tauri::async_runtime::block_on(wa_messages(chat_id, None, Some(id), Some(10))) {
        Ok(page) => page,
        Err(e) => return ToolResult::error(e),
    };
    let Some(media) = page.messages.into_iter().find(|m| m.id == id).and_then(|m| m.media) else {
        return ToolResult::error("That message has no attachment".into());
    };
    let Some(rel) = media.path else {
        return ToolResult::error("The file is not on this Mac. Open the message in WhatsApp to download it.".into());
    };
    let file = match media_file_path(&rel) {
        Ok(f) => f,
        Err(e) => return ToolResult::error(e),
    };
    let size = std::fs::metadata(&file).map(|m| m.len()).unwrap_or(0);
    if size > MAX_BYTES {
        return ToolResult::error(format!("The file is {size} bytes; whatsapp_media returns files up to {MAX_BYTES} bytes"));
    }
    let data = match std::fs::read(&file) {
        Ok(d) => d,
        Err(e) => return ToolResult::error(e.to_string()),
    };
    let stored = rel.rsplit('/').next().unwrap_or("file").to_string();
    let meta = AttachmentRef {
        attachment_id: id.to_string(),
        filename: media.name.unwrap_or(stored),
        mime_type: "application/octet-stream".into(), // content_block reads the kind from the name
        size,
    };
    let info = json!({ "filename": meta.filename, "size": size });
    ToolResult {
        content: vec![json!({ "type": "text", "text": info.to_string() }), content_block(&format!("whatsapp-{chat_id}"), &meta, data)],
        is_error: None,
    }
}

pub(super) fn exec_search(params: &Value) -> ToolResult {
    let query = required_str!(params, "query").to_string();
    match tauri::async_runtime::block_on(wa_search(query, Some(limit(params, 50)))) {
        Ok(hits) => ToolResult::json(
            &hits
                .iter()
                .map(|h| {
                    json!({
                        "id": h.id, "chat_id": h.chat_id, "chat_name": h.chat_name, "is_group": h.is_group,
                        "from_me": h.from_me, "sender": h.sender, "at": local(h.at), "text": h.text,
                    })
                })
                .collect::<Vec<_>>(),
        ),
        Err(e) => ToolResult::error(e),
    }
}
