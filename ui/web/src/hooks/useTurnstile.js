import { useCallback, useEffect, useRef, useState } from 'react';

const TURNSTILE_SRC = 'https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit';

// Cloudflare Turnstile on a form. Put `ref` on an empty element; `token` is ''
// until the check passes. A token works once: call `reset` after a refused submit.
export default function useTurnstile(siteKey, { active = true, theme = 'dark' } = {}) {
  const ref = useRef(null);
  const widget = useRef(null);
  const [token, setToken] = useState('');

  useEffect(() => {
    if (!siteKey || !active) return undefined;

    let script = null;
    const render = () => {
      if (!window.turnstile || !ref.current || widget.current) return;
      widget.current = window.turnstile.render(ref.current, {
        sitekey: siteKey,
        theme,
        size: 'flexible',
        callback: setToken,
        'expired-callback': () => setToken(''),
        'error-callback': () => setToken(''),
      });
    };

    if (window.turnstile) {
      render();
    } else {
      script = document.querySelector(`script[src="${TURNSTILE_SRC}"]`);
      if (!script) {
        script = document.createElement('script');
        script.src = TURNSTILE_SRC;
        script.async = true;
        script.defer = true;
        document.head.appendChild(script);
      }
      script.addEventListener('load', render);
    }

    return () => {
      script?.removeEventListener('load', render);
      if (widget.current && window.turnstile) window.turnstile.remove(widget.current);
      widget.current = null;
      setToken('');
    };
  }, [siteKey, active, theme]);

  const reset = useCallback(() => {
    setToken('');
    if (widget.current && window.turnstile) window.turnstile.reset(widget.current);
  }, []);

  return { ref, token, reset };
}
