import { useState } from 'react';
import { MgmtField, MgmtButton } from '../management';
import Icon from '../Icon';
import styles from './SecondFactor.module.css';

/* The code step of a sign-in: the 6-digit code, or a recovery code instead.
 *   onVerify({ code } | { recovery_code }) — rejects when the server refuses it
 *   onPasskey — when given, offers the passkey instead
 *   totp      — false for a person with a passkey and no authenticator app */
export default function SecondFactorCode({ onVerify, onPasskey, totp = true }) {
  const [recovery, setRecovery] = useState(!totp);
  const [value, setValue] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  const submit = async (e) => {
    e.preventDefault();
    if (busy || !value.trim()) return;
    setBusy(true);
    setError('');
    try {
      await onVerify(recovery ? { recovery_code: value.trim() } : { code: value.replace(/\s/g, '') });
    } catch (err) {
      // Too many tries (429) and "can't reach inbox2" (0) say it themselves.
      if (err?.status === 429 || !err?.status) setError(err?.message || 'That did not work. Try again.');
      else setError(recovery ? 'That recovery code is not right, or you used it before.' : 'That code is not right. Try again.');
      setBusy(false);
    }
  };

  const swap = () => { setRecovery((r) => !r); setValue(''); setError(''); };

  return (
    <form className={styles.form} onSubmit={submit}>
      <p className={styles.hint}>
        {recovery ? 'Enter one of your recovery codes. Each code works once.' : 'Enter the 6-digit code from your authenticator app.'}
      </p>
      <MgmtField
        key={recovery ? 'recovery' : 'code'}
        label={recovery ? 'Recovery code' : 'Code'}
        type="text"
        value={value}
        onChange={(e) => setValue(e.target.value)}
        inputMode={recovery ? 'text' : 'numeric'}
        autoComplete="one-time-code"
        autoCapitalize="none"
        spellCheck={false}
        autoFocus
        required
      />
      {error && <p className={styles.notice} role="alert"><span className={styles.dot} />{error}</p>}
      <MgmtButton type="submit" variant="primary" block disabled={busy || !value.trim()}>
        {busy ? 'Checking…' : 'Continue'}
      </MgmtButton>
      <div className={styles.links}>
        {totp && (
          <button type="button" className={styles.link} onClick={swap}>
            {recovery ? 'Use your authenticator app' : 'Use a recovery code'}
          </button>
        )}
        {onPasskey && (
          <button type="button" className={styles.link} onClick={onPasskey} disabled={busy}>
            <Icon name="key" size={12} /> Use a passkey
          </button>
        )}
      </div>
    </form>
  );
}
