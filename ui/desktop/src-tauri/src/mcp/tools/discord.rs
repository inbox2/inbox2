//! Discord for agents: the messages Inbox2 has stored from the Discord client
//! on this computer (docs/Discord.md). Read only.

use serde_json::Value;

use crate::discord;
use crate::mcp::protocol::ToolResult;

fn limit(params: &Value) -> i64 {
    params["limit"].as_i64().unwrap_or(50).clamp(1, 500)
}

fn answer(rows: Result<Vec<Value>, String>) -> ToolResult {
    match rows {
        Ok(rows) => ToolResult::json(&rows),
        Err(e) => ToolResult::error(e),
    }
}

pub(super) fn exec_channels(params: &Value) -> ToolResult {
    answer(discord::channels(params["query"].as_str().unwrap_or("")))
}

pub(super) fn exec_messages(params: &Value) -> ToolResult {
    let Some(channel_id) = params["channel_id"].as_str() else { return ToolResult::error("channel_id is required".into()) };
    answer(discord::messages(channel_id, limit(params), params["before"].as_str()))
}

pub(super) fn exec_search(params: &Value) -> ToolResult {
    let Some(query) = params["query"].as_str() else { return ToolResult::error("query is required".into()) };
    answer(discord::search(query, limit(params)))
}
