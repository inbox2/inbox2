import { useState, useEffect } from 'react';
import { isTauri } from '../lib/tauri';
import useDevMode from './useDevMode';
import { startOAuthConnect, onOAuthCallback, missingGooglePermissions, oauthErrorText } from '../lib/oauthConnect';

export default function useOAuthFlow({ step, setStep, onConnected, onClose }) {
  // The Tauri event the open consent screen answers on.
  const [eventName, setEventName] = useState(null);
  const [error, setError] = useState(null);
  // A person unticked a permission on Google's screen: the modal offers "Try again".
  const [retry, setRetry] = useState(null);
  // Global dev mode (toggled anywhere with the backtick key). When on, the auth
  // URL is NOT auto-opened in the default browser — it's surfaced in a textfield
  // so it can be pasted into a different browser. The loopback callback still
  // hooks back regardless of which browser completes the flow.
  const devMode = useDevMode();
  const [authUrl, setAuthUrl] = useState(null);

  const openAuthUrl = async () => {
    if (!authUrl) return;
    const { invoke } = await import('@tauri-apps/api/core');
    await invoke('plugin:opener|open_url', { url: authUrl });
  };

  // Reconnect passes the account as loginHint: the provider preselects it and
  // Rust refuses a different mailbox (it would add a new channel and leave the
  // expired one broken).
  const startOAuth = async (providerType, { loginHint } = {}) => {
    setError(null);
    setRetry(null);
    try {
      const started = await startOAuthConnect(providerType, loginHint);
      setAuthUrl(started.auth_url);
      // In dev mode, let the user copy the URL into a browser of their choice
      // instead of auto-opening the OS default browser.
      if (!devMode) {
        const { invoke } = await import('@tauri-apps/api/core');
        await invoke('plugin:opener|open_url', { url: started.auth_url });
      }
      setRetry({ providerType, loginHint });
      setEventName(started.event_name);
      setStep('oauth-waiting');
    } catch (err) {
      setError(oauthErrorText(err));
    }
  };

  useEffect(() => {
    if (!isTauri() || step !== 'oauth-waiting' || !eventName) return undefined;
    let unlisten = null;
    let gone = false;
    onOAuthCallback(eventName, {
      onStart: () => setStep('oauth-exchanging'),
      onAccount: (account) => {
        setRetry(null);
        onConnected?.(account.provider_type, account);
        onClose?.();
      },
      onError: (err) => {
        if (!missingGooglePermissions(err)) setRetry(null);
        setError(oauthErrorText(err));
        setStep('select');
      },
    }).then((fn) => { if (gone) fn(); else unlisten = fn; });
    return () => { gone = true; unlisten?.(); };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [step, eventName]);

  const resetOAuth = () => {
    setEventName(null);
    setAuthUrl(null);
    setError(null);
    setRetry(null);
  };

  // Set only after a declined permission, where the same sign-in can be tried again.
  const retryOAuth = retry && error ? () => startOAuth(retry.providerType, { loginHint: retry.loginHint }) : null;

  return { startOAuth, retryOAuth, oauthError: error, setOauthError: setError, resetOAuth, devMode, authUrl, openAuthUrl };
}
