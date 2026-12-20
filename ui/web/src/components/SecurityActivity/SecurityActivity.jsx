import { useEffect, useState } from 'react';
import api from '../../lib/api';
import { SECURITY_EVENT_LABELS, securityEventLabel, deviceText } from '../../lib/securityEvents';
import { MgmtButton, MgmtSelect } from '../management';
import Button from '../Button/Button';
import styles from './SecurityActivity.module.css';

const KIND_OPTIONS = [{ value: '', label: 'All activity' },
  ...Object.entries(SECURITY_EVENT_LABELS).map(([value, label]) => ({ value, label }))];

/* Sign-in and security activity, newest first, 25 to a page. With `orgId`: the
 * organization's events (owners and admins), with the person and a kind filter,
 * in the console. Without: the signed-in person's own, in Settings. */
export default function SecurityActivity({ orgId }) {
  const [page, setPage] = useState(1);
  const [kind, setKind] = useState('');
  const [data, setData] = useState(null);
  const [error, setError] = useState('');

  useEffect(() => {
    let gone = false;
    api.securityEvents({ orgId, page, kind })
      .then((d) => { if (!gone) { setData(d); setError(''); } })
      .catch((e) => { if (!gone) setError(e?.message || "Couldn't load the activity. Try again."); });
    return () => { gone = true; };
  }, [orgId, page, kind]);

  const events = data?.security_events || [];
  const pages = Math.max(1, Math.ceil((data?.meta?.total || 0) / (data?.meta?.per_page || 25)));
  const pager = (label, disabled, to) => (orgId
    ? <MgmtButton variant="glass" size="sm" disabled={disabled} onClick={() => setPage(to)}>{label}</MgmtButton>
    : <Button variant="secondary" disabled={disabled} onClick={() => setPage(to)}>{label}</Button>);

  return (
    <div className={styles.wrap}>
      {orgId && (
        <MgmtSelect
          bare
          compact
          className={styles.filter}
          aria-label="Show"
          value={kind}
          onChange={(e) => { setKind(e.target.value); setPage(1); }}
          options={KIND_OPTIONS}
        />
      )}
      {error && <p className={styles.notice} role="alert"><span className={styles.dot} />{error}</p>}
      {data && events.length === 0 && <p className={styles.empty}>No activity yet.</p>}
      {events.length > 0 && (
        <div className={styles.scroll}>
          <table className={styles.table}>
            <thead>
              <tr>
                <th scope="col">Time</th>
                <th scope="col">Activity</th>
                {orgId && <th scope="col">Person</th>}
                <th scope="col">Device</th>
                <th scope="col">IP address</th>
              </tr>
            </thead>
            <tbody>
              {events.map((e) => (
                <tr key={e.id}>
                  <td>{new Date(e.created_at).toLocaleString()}</td>
                  <td className={styles.what}>{securityEventLabel(e.kind)}</td>
                  {orgId && <td>{e.user?.username || e.metadata?.username || ''}</td>}
                  <td title={e.user_agent || undefined}>{deviceText(e.user_agent)}</td>
                  <td>{e.ip_address || ''}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {pages > 1 && (
        <div className={styles.pager}>
          {pager('Previous', page <= 1, page - 1)}
          <span>Page {page} of {pages}</span>
          {pager('Next', page >= pages, page + 1)}
        </div>
      )}
    </div>
  );
}
