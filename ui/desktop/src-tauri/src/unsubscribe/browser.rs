//! The unsubscribe browser window and the scripts that read and work a page.
//! Depends on Tauri alone, so a harness can drive it against a real page.

use std::time::Duration;

use parking_lot::Mutex;
use serde_json::Value;
use tauri::{AppHandle, Manager, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

/// The window's label. Not in `capabilities/default.json`, so the pages it
/// loads have no access to the app.
pub const WINDOW: &str = "unsubscribe";

/// Runs in every page before its own scripts. Browser prompts would block the
/// page with nobody to answer: record them for the agent and answer yes. Popups
/// and new tabs stay in this window.
const INIT_JS: &str = r#"
(() => {
  // Kept in sessionStorage: a confirm is often followed by a page load, and
  // the next page's snapshot still has to report it.
  const say = (line) => {
    try {
      const all = JSON.parse(sessionStorage.getItem('__i2dialogs') || '[]');
      all.push(String(line).slice(0, 300));
      sessionStorage.setItem('__i2dialogs', JSON.stringify(all.slice(-10)));
    } catch (e) { /* storage blocked: the dialog is still answered */ }
  };
  window.alert = (m) => { say('alert: ' + m); };
  // Accepted: a page's own confirm gives it nothing its script could not do
  // without asking, and "Are you sure?" is the usual last step here.
  window.confirm = (m) => { say('confirm (accepted): ' + m); return true; };
  window.prompt = (m, d) => { say('prompt (answered with its default): ' + m); return d ?? ''; };
  window.open = (u) => { if (u) location.href = u; return null; };
  document.addEventListener('click', (e) => {
    const a = e.target && e.target.closest && e.target.closest('a[target]');
    if (a) a.removeAttribute('target');
  }, true);
})();
"#;

/// The page as the agent sees it: text plus numbered, visible controls. The
/// number is stamped on the element (`data-i2ref`) for the next click or fill.
pub const SNAPSHOT_JS: &str = r#"(() => {
  const visible = (e) => {
    const r = e.getBoundingClientRect(), s = getComputedStyle(e);
    return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none';
  };
  const clean = (t) => (t || '').trim().replace(/\s+/g, ' ').slice(0, 120);
  const label = (e) => clean(e.getAttribute('aria-label')) || clean(e.labels && e.labels[0] && e.labels[0].innerText)
    || clean(e.innerText) || clean(e.placeholder) || clean(e.title)
    || (['submit', 'button', 'reset'].includes(e.type) ? clean(e.value) : '') || clean(e.name);
  document.querySelectorAll('[data-i2ref]').forEach((e) => e.removeAttribute('data-i2ref'));
  const found = [...document.querySelectorAll(
    'a[href],button,input:not([type=hidden]),select,textarea,[role=button],[role=checkbox],[role=radio],[role=switch],[onclick]'
  )].filter(visible).slice(0, 200);
  const elements = found.map((e, i) => {
    e.setAttribute('data-i2ref', i + 1);
    const tag = e.tagName.toLowerCase();
    const o = { ref: i + 1, tag, label: label(e) };
    if (tag === 'input') o.type = e.type;
    if (e.type === 'checkbox' || e.type === 'radio') o.checked = e.checked;
    else if (tag === 'select') { o.value = e.value; o.options = [...e.options].slice(0, 30).map((x) => clean(x.text)); }
    else if ((tag === 'input' || tag === 'textarea') && !['password', 'submit', 'button', 'reset'].includes(e.type)) o.value = e.value;
    if (e.disabled) o.disabled = true;
    return o;
  });
  let dialogs = [];
  try { dialogs = JSON.parse(sessionStorage.getItem('__i2dialogs') || '[]'); sessionStorage.removeItem('__i2dialogs'); } catch (e) { /* none */ }
  const text = (document.body ? document.body.innerText : '').replace(/\n{3,}/g, '\n\n').slice(0, 6000);
  return JSON.stringify({ url: location.href, title: document.title, text, elements, dialogs });
})()"#;

pub const CLICK_JS: &str = r#"(() => {
  const e = document.querySelector('[data-i2ref="REF"]');
  if (!e) return 'no element with that number: take a new snapshot';
  e.scrollIntoView({ block: 'center' });
  e.click();
  return 'clicked';
})()"#;

// The native setter, so pages built with a framework see the change.
pub const FILL_JS: &str = r#"(() => {
  const e = document.querySelector('[data-i2ref="REF"]');
  if (!e) return 'no element with that number: take a new snapshot';
  if (e.type === 'password') return 'refused: never type into a password field';
  if (e.tagName !== 'INPUT' && e.tagName !== 'TEXTAREA') return 'not a text field';
  const proto = e.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
  e.focus();
  Object.getOwnPropertyDescriptor(proto, 'value').set.call(e, VALUE);
  e.dispatchEvent(new Event('input', { bubbles: true }));
  e.dispatchEvent(new Event('change', { bubbles: true }));
  return 'ok';
})()"#;

pub const SELECT_JS: &str = r#"(() => {
  const e = document.querySelector('[data-i2ref="REF"]');
  if (!e || e.tagName !== 'SELECT') return 'no dropdown with that number: take a new snapshot';
  const want = VALUE.trim().toLowerCase();
  const option = [...e.options].find((o) => o.text.trim().toLowerCase() === want || o.value.toLowerCase() === want);
  if (!option) return 'no such option';
  e.value = option.value;
  e.dispatchEvent(new Event('change', { bubbles: true }));
  return 'ok';
})()"#;

/// The unsubscribe window, made on first use. A private session: no cookies
/// from one sender reach the next, and none outlive the app.
pub fn window(app: &AppHandle) -> Result<WebviewWindow, String> {
    if let Some(win) = app.get_webview_window(WINDOW) {
        return Ok(win);
    }
    WebviewWindowBuilder::new(app, WINDOW, WebviewUrl::External("about:blank".parse().unwrap()))
        .title("Unsubscribe")
        .inner_size(1000.0, 760.0)
        .focused(false)
        .incognito(true)
        .initialization_script(INIT_JS)
        .on_new_window(|_, _| tauri::webview::NewWindowResponse::Deny)
        // Every page load and redirect: a sender's page never reaches a local service.
        .on_navigation(inbox2_core::unsubscribe::public_page)
        .build()
        .map_err(|e| format!("could not open the unsubscribe window: {e}"))
}

/// Run a script in the page and get its (string) result back.
pub async fn eval(win: &WebviewWindow, js: &str) -> Result<String, String> {
    let (tx, rx) = tokio::sync::oneshot::channel::<String>();
    let tx = Mutex::new(Some(tx));
    let wrapped = format!("(function(){{try{{return ({js})}}catch(e){{return 'script error: '+e}}}})()");
    win.eval_with_callback(wrapped, move |out| {
        if let Some(tx) = tx.lock().take() {
            let _ = tx.send(out);
        }
    })
    .map_err(|e| e.to_string())?;
    let out = tokio::time::timeout(Duration::from_secs(8), rx)
        .await
        .map_err(|_| "the page did not answer".to_string())?
        .map_err(|_| "the page went away".to_string())?;
    // The result arrives JSON-encoded: unwrap the string.
    Ok(match serde_json::from_str::<Value>(&out) {
        Ok(Value::String(s)) => s,
        _ => out,
    })
}

/// A document's own start time: differs for every page load, also when the
/// window object is reused (the first load out of about:blank does that).
const BORN_JS: &str = "String(performance.timeOrigin)";

pub async fn navigate(win: &WebviewWindow, url: &str) -> Result<(), String> {
    // The blank first page does not answer scripts: "" stands for it.
    let before = eval(win, BORN_JS).await.unwrap_or_default();
    win.navigate(url.parse().map_err(|_| "not a web address")?).map_err(|e| e.to_string())?;
    loaded(win, Some(&before)).await
}

/// Wait until the page is loaded and has had a moment to draw. With `before`
/// (the old document's start time) it also has to be a new document.
pub async fn loaded(win: &WebviewWindow, before: Option<&str>) -> Result<(), String> {
    let deadline = tokio::time::Instant::now() + Duration::from_secs(25);
    let script = format!("document.readyState + ' ' + {BORN_JS}");
    loop {
        tokio::time::sleep(Duration::from_millis(300)).await;
        let state = eval(win, &script).await.unwrap_or_default();
        if let Some(born) = state.strip_prefix("complete ") {
            if before != Some(born) {
                break;
            }
        }
        if tokio::time::Instant::now() > deadline {
            return Err("the page did not load".into());
        }
    }
    tokio::time::sleep(Duration::from_millis(700)).await;
    Ok(())
}
