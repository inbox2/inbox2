import { useState } from 'react';
import Modal from '../../components/Modal/Modal';
import Button from '../../components/Button/Button';
import FormField from '../../components/FormField/FormField';
import api from '../../lib/api';
import dialog from '../../components/ConfirmDialog/ConfirmDialog.module.css';
import styles from './settings.module.css';

// The server's error code for "prove it is you first" (wrong password, or a
// provider, SSO or passkey sign-in older than 10 minutes).
const REAUTH_REQUIRED = 'reauthentication_required';

/**
 * Confirms deleting the signed-in account (`DELETE /account`). A person with a
 * password types it; one who signs in with a provider, SSO or a passkey sends
 * nothing and must have signed in within the last 10 minutes, so the dialog
 * offers "Sign in again" when the server asks for that. The server's own
 * message is shown as it comes (it names the organization of a sole owner).
 */
export default function DeleteAccountDialog({ onDeleted, onSignInAgain, onCancel }) {
  const [password, setPassword] = useState('');
  const [error, setError] = useState(null);
  const [busy, setBusy] = useState(false);

  const submit = async (e) => {
    e.preventDefault();
    if (busy) return;
    setBusy(true);
    setError(null);
    try {
      await api.request('DELETE', '/account', password ? { current_password: password } : null);
      onDeleted();
    } catch (err) {
      setError({
        message: err?.message || "Couldn't delete your account",
        signIn: !password && (err?.data?.code ?? err?.data?.errors?.[0]?.code) === REAUTH_REQUIRED,
      });
    } finally {
      setBusy(false);
    }
  };

  return (
    <Modal open onClose={onCancel} showClose={false} className={dialog.dialog} aria-label="Delete your account?">
      <form onSubmit={submit}>
        <div className={dialog.header}>
          <h3 className={dialog.title}>Delete your account?</h3>
        </div>
        <p className={dialog.message}>
          Your account and its sign-ins are deleted for good, and mail in a team&apos;s inbox stays with the team.
        </p>
        <FormField
          className={dialog.extra}
          type="password"
          autoComplete="current-password"
          label="Password"
          aria-label="Password"
          hint="Leave this empty if you sign in with Google, Microsoft, SSO or a passkey."
          value={password}
          onChange={(e) => setPassword(e.target.value)}
        />
        {error && (
          <div className={styles.dotNotice} role="alert">
            <span className={styles.dotNoticeDot} />
            <span className={styles.dotNoticeText}>{error.message}</span>
            {error.signIn && <Button type="button" variant="secondary" className={dialog.confirmBtn} onClick={onSignInAgain}>Sign in again</Button>}
          </div>
        )}
        <div className={dialog.actions}>
          <Button type="button" variant="secondary" className={dialog.confirmBtn} onClick={onCancel}>Cancel</Button>
          <Button type="submit" variant="danger" className={dialog.confirmBtn} disabled={busy}>Delete account</Button>
        </div>
      </form>
    </Modal>
  );
}
