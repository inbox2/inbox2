import { useState, useEffect } from 'react';
import { loadMailRecipients } from '../../lib/mailRecipients';
import styles from './MailRecipients.module.css';

export default function MailRecipients() {
  const [rows, setRows] = useState(null);

  useEffect(() => {
    let live = true;
    loadMailRecipients().then(r => { if (live) setRows(r); });
    return () => { live = false; };
  }, []);

  if (!rows) return null;
  return (
    <ul className={styles.list}>
      {rows.map(r => (
        <li key={r.key} className={styles.row}>
          <div className={styles.text}>
            <span className={styles.name}>{r.name}</span>
            <span className={styles.sent}>{r.sent}</span>
          </div>
          <span className={styles.state}>
            <span className={styles.dot} data-on={r.on} aria-hidden="true" />
            {r.on ? 'On' : 'Off'}
          </span>
        </li>
      ))}
    </ul>
  );
}
