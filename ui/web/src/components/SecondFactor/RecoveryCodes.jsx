import { useState } from 'react';
import { MgmtButton, MgmtCheckbox } from '../management';
import useCopyToClipboard from '../../hooks/useCopyToClipboard';
import styles from './SecondFactor.module.css';

/* The recovery codes, shown once: the person copies them and says so before going on. */
export default function RecoveryCodes({ codes, onDone }) {
  const [saved, setSaved] = useState(false);
  const [copied, copy] = useCopyToClipboard();

  return (
    <div className={styles.form}>
      <p className={styles.hint}>
        Each code signs you in once when you do not have your authenticator app or passkey. You see them only now.
      </p>
      <ul className={styles.codes} aria-label="Recovery codes">
        {codes.map((c) => <li key={c}>{c}</li>)}
      </ul>
      <label className={styles.check}>
        <MgmtCheckbox checked={saved} onChange={(e) => setSaved(e.target.checked)} />
        I saved these codes
      </label>
      <div className={styles.row}>
        <MgmtButton variant="glass" onClick={() => copy(codes.join('\n'))}>{copied ? 'Copied' : 'Copy'}</MgmtButton>
        <MgmtButton variant="primary" onClick={onDone} disabled={!saved}>Continue</MgmtButton>
      </div>
    </div>
  );
}
