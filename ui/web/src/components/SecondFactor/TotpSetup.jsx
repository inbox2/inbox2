import { useEffect, useState } from 'react';
import { MgmtField, MgmtButton } from '../management';
import api from '../../lib/api';
import styles from './SecondFactor.module.css';

/* Set up an authenticator app: the QR code, the same key as text, and the first
 * code. onDone gets the server's answer ({ second_factor, recovery_codes? }). */
export default function TotpSetup({ onDone, onCancel }) {
  const [enrolment, setEnrolment] = useState(null);
  const [code, setCode] = useState('');
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    let gone = false;
    api.totpEnroll()
      .then((data) => { if (!gone) setEnrolment(data); })
      .catch((e) => { if (!gone) setError(e?.message || "Couldn't start the setup. Try again."); });
    return () => { gone = true; };
  }, []);

  const submit = async (e) => {
    e.preventDefault();
    if (busy) return;
    setBusy(true);
    setError('');
    try {
      onDone(await api.totpVerify(code.replace(/\s/g, '')));
    } catch (err) {
      setError(err?.status === 422 ? 'That code is not right. Try again.' : (err?.message || 'That did not work. Try again.'));
      setBusy(false);
    }
  };

  return (
    <form className={styles.form} onSubmit={submit}>
      <p className={styles.hint}>Scan this with your authenticator app, then enter the 6-digit code it shows.</p>
      {enrolment && (
        <>
          {/* As an image: the SVG is markup from the server and never enters the page. */}
          <img className={styles.qr} src={`data:image/svg+xml;utf8,${encodeURIComponent(enrolment.qr_svg)}`} alt="QR code for your authenticator app" />
          <p className={styles.hint}>No camera? Type this key into the app: <span className={styles.secret}>{enrolment.secret}</span></p>
          <MgmtField
            label="Code"
            type="text"
            value={code}
            onChange={(e) => setCode(e.target.value)}
            inputMode="numeric"
            autoComplete="one-time-code"
            autoFocus
            required
          />
        </>
      )}
      {error && <p className={styles.notice} role="alert"><span className={styles.dot} />{error}</p>}
      <div className={styles.row}>
        {onCancel && <MgmtButton variant="glass" onClick={onCancel} disabled={busy}>Back</MgmtButton>}
        <MgmtButton type="submit" variant="primary" disabled={busy || !enrolment || !code.trim()}>
          {busy ? 'Checking…' : 'Turn on'}
        </MgmtButton>
      </div>
    </form>
  );
}
