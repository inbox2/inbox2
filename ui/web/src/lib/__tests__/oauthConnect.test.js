import { describe, it, expect, vi, beforeEach } from 'vitest';

const invokeMock = vi.fn();
let callback;
vi.mock('@tauri-apps/api/core', () => ({ invoke: (...a) => invokeMock(...a) }));
vi.mock('@tauri-apps/api/event', () => ({
  listen: async (_name, fn) => { callback = fn; return () => {}; },
}));

import { startOAuthConnect, onOAuthCallback, missingGooglePermissions, oauthErrorText } from '../oauthConnect';

// What Rust hands the webview when the proxy answers 403 for an unticked permission.
const DECLINED = 'Couldn\'t finish sign-in: HTTP 403 {"errors":[{"message":"Google did not grant: https://www.googleapis.com/auth/calendar.events, https://www.googleapis.com/auth/calendar.calendarlist.readonly"}],"status":403,"code":"insufficient_scope"}';

beforeEach(() => invokeMock.mockReset());

describe('oauthConnect', () => {
  it('starts the sign-in in Rust and sends only the callback URL back', async () => {
    invokeMock.mockResolvedValueOnce({ auth_url: 'https://consent.example', redirect_uri: 'http://localhost:1/oauth-callback', event_name: 'gmail-oauth-callback' });
    const started = await startOAuthConnect('gmail', 'post@orchard.example');
    expect(invokeMock).toHaveBeenCalledWith('start_oauth_connect', expect.objectContaining({ providerType: 'gmail', loginHint: 'post@orchard.example' }));

    const account = { key: 'acc_orchard', email_address: 'post@orchard.example', provider_type: 'gmail' };
    invokeMock.mockResolvedValueOnce(account);
    const onAccount = vi.fn();
    await onOAuthCallback(started.event_name, { onAccount, onError: vi.fn() });
    await callback({ payload: { code: 'c', state: 's', url: 'http://localhost/oauth-callback?code=c&state=s' } });

    expect(invokeMock).toHaveBeenLastCalledWith('finish_oauth_connect', { callbackUrl: 'http://localhost/oauth-callback?code=c&state=s' });
    expect(onAccount).toHaveBeenCalledWith(account);
    // No webview-side exchange or account creation.
    expect(invokeMock.mock.calls.map(c => c[0])).toEqual(['start_oauth_connect', 'finish_oauth_connect']);
  });

  it('names the permissions a person unticked', () => {
    expect(missingGooglePermissions(DECLINED)).toEqual(['your calendar events', 'your list of calendars']);
    expect(oauthErrorText(DECLINED)).toBe('Google did not give inbox2 access to your calendar events, your list of calendars. Try again and tick every box.');
    expect(missingGooglePermissions("Sign-in didn't match. Try again.")).toBeNull();
  });

  it('passes a sentence from Rust through and hides a raw proxy answer', () => {
    expect(oauthErrorText('You signed in as a@orchard.example. Try again and pick b@orchard.example.'))
      .toBe('You signed in as a@orchard.example. Try again and pick b@orchard.example.');
    expect(oauthErrorText('Couldn\'t finish sign-in: HTTP 400 {"error":"invalid_grant"}')).toBe("Sign-in didn't finish. Try again.");
  });
});
