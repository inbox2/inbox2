import useAuth from '../../hooks/useAuth';
import SecurityActivity from '../../components/SecurityActivity/SecurityActivity';
import { isAdminRole } from '../../lib/orgRoles';
import styles from './console.module.css';
import own from './TokenList.module.css';

/* /console/security: the sign-ins, password and second-factor changes, keys and
 * role changes of the organization's people. Owners and admins (the API refuses
 * members); a person's own activity is in Settings, under Security & sign-in. */
export default function ConsoleSecurity() {
  const { currentOrg } = useAuth();
  return (
    <>
      <div className={styles.pageHead}>
        <div>
          <div className={styles.pageEyebrow}>Account</div>
          <h1 className={styles.pageTitle}>Sign-in and security activity</h1>
          <p className={styles.pageSub}>Who signed in, and who changed a password, a second factor, a key or a role.</p>
        </div>
      </div>
      <div className={styles.card}>
        <div className={own.body}>
          {currentOrg && !isAdminRole(currentOrg.role)
            ? <p className={own.note}>Find your own activity in Settings, under Security &amp; sign-in.</p>
            : currentOrg && <SecurityActivity key={currentOrg.id} orgId={currentOrg.id} />}
        </div>
      </div>
    </>
  );
}
