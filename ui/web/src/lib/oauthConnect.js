// Gmail and Microsoft sign-in for a connected mailbox (desktop only).
//
// The whole exchange runs in Rust (sync/oauth_flow.rs): it makes the state and
// the PKCE verifier, exchanges the code and stores the tokens. The webview only
// opens the consent URL and hands the callback URL back, so no token is ever
// in JavaScript.

import { apiBaseUrl } from './apiOrigin';
import { PROVIDER } from './providerTypes';

export const OAUTH_PROVIDERS = [PROVIDER.GMAIL, PROVIDER.MICROSOFT];

/** @returns {Promise<{auth_url: string, redirect_uri: string, event_name: string}>} */
export async function startOAuthConnect(providerType, loginHint) {
  const { invoke } = await import('@tauri-apps/api/core');
  return invoke('start_oauth_connect', {
    providerType,
    loginHint: loginHint || null,
    // The setup wizard runs before the engine has its API context.
    apiBase: apiBaseUrl(),
  });
}

/** Listen for the loopback callback and hand its URL to `finish_oauth_connect`,
 *  which returns the account only. Resolves to the unlisten function. */
export async function onOAuthCallback(eventName, { onStart, onAccount, onError }) {
  const { listen } = await import('@tauri-apps/api/event');
  const { invoke } = await import('@tauri-apps/api/core');
  return listen(eventName, async (event) => {
    try {
      onStart?.();
      await onAccount(await invoke('finish_oauth_connect', { callbackUrl: event.payload?.url || '' }));
    } catch (err) {
      onError(err);
    }
  });
}

const GOOGLE_SCOPE_LABEL = {
  'https://www.googleapis.com/auth/gmail.modify': 'your mail',
  'https://www.googleapis.com/auth/calendar.events': 'your calendar events',
  'https://www.googleapis.com/auth/calendar.calendars': 'your calendars',
  'https://www.googleapis.com/auth/calendar.calendarlist': 'your list of calendars',
  email: 'your email address',
  profile: 'your name and picture',
};

// Rust passes the proxy's answer on as text: "Couldn't finish sign-in: HTTP 403 {json}".
function proxyBody(err) {
  const text = typeof err === 'string' ? err : (err?.message || '');
  const at = text.indexOf('{');
  if (at < 0) return null;
  try { return JSON.parse(text.slice(at)); } catch { return null; }
}

/** The permissions a person unticked on Google's screen, as words; null for any other error. */
export function missingGooglePermissions(err) {
  const body = proxyBody(err);
  if (body?.code !== 'insufficient_scope') return null;
  const listed = (body.errors?.[0]?.message || '').split(':').slice(1).join(':');
  return listed.split(',').map(s => s.trim()).filter(Boolean).map(s => GOOGLE_SCOPE_LABEL[s] || s);
}

/** One sentence for the person. Rust's own sentences pass through; a raw proxy body does not. */
export function oauthErrorText(err) {
  const missing = missingGooglePermissions(err);
  if (missing) {
    return `Google did not give inbox2 access to ${new Intl.ListFormat('en', { type: 'conjunction' }).format(missing) || 'everything it needs'}. Try again and tick every box.`;
  }
  const text = typeof err === 'string' ? err : (err?.message || '');
  if (!text || proxyBody(err) || /HTTP \d/.test(text)) return "Sign-in didn't finish. Try again.";
  return text;
}
