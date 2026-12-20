import { useState, useEffect } from 'react';
import api from '../../lib/api';
import useAuth from '../../hooks/useAuth';
import Button from '../../components/Button/Button';
import { MgmtModal, MgmtConfirm, MgmtField, MgmtButton } from '../../components/management';
import TotpSetup from '../../components/SecondFactor/TotpSetup';
import RecoveryCodes from '../../components/SecondFactor/RecoveryCodes';
import factor from '../../components/SecondFactor/SecondFactor.module.css';
import SecurityActivity from '../../components/SecurityActivity/SecurityActivity';
import PasskeysModal from '../admin/PasskeysModal';
import { passkeysSupported } from '../../lib/passkeys';
import modal from '../admin/adminShared.module.css';
import styles from './settings.module.css';
import own from './SecuritySettings.module.css';

export default function SecuritySettings() {
  const { user, refreshAccount } = useAuth();
  const [sessions, setSessions] = useState([]);
  const [dialog, setDialog] = useState(null); // 'totp' | 'remove' | 'newCodes' | 'passkeys'
  const [codes, setCodes] = useState(null); // new recovery codes, shown once
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [password, setPassword] = useState('');
  const [code, setCode] = useState('');

  const state = user?.second_factor || { methods: [] };
  const hasTotp = state.methods.includes('totp');
  const hasPasskey = state.methods.includes('passkey');

  useEffect(() => {
    api.get('/auth/sessions')
      .then(data => setSessions(data.sessions || []))
      .catch(() => { /* load error */ });
  }, []);

  const handleSignOutAll = async () => {
    await api.delete('/auth/sessions');
    const data = await api.get('/auth/sessions');
    setSessions(data.sessions || []);
  };

  const close = () => { setDialog(null); setError(''); setPassword(''); setCode(''); };

  // The authenticator app is on. The first factor also brings the recovery codes.
  const totpDone = (result) => {
    close();
    if (result?.recovery_codes?.length) setCodes(result.recovery_codes);
    refreshAccount();
  };

  // The server's message is shown as it comes: it says when an owner or admin
  // may not remove their only factor.
  const removeTotp = async () => {
    if (busy || !password || !code) return;
    setBusy(true);
    setError('');
    try {
      await api.totpDisable(password, code.replace(/\s/g, ''));
      close();
      refreshAccount();
    } catch (e) {
      setError(e?.message || "Couldn't remove the authenticator app.");
    } finally {
      setBusy(false);
    }
  };

  const createCodes = async () => {
    setBusy(true);
    try {
      const data = await api.newRecoveryCodes();
      close();
      setCodes(data.recovery_codes || []);
      refreshAccount();
    } catch (e) {
      setDialog(null);
      setError(e?.message || "Couldn't create new recovery codes.");
    } finally {
      setBusy(false);
    }
  };

  return (
    <>
      <h1 className={styles.settingsTitle}>Security &amp; sign-in</h1>

      <div className={styles.settingsSection}>
        <div className={styles.settingsSectionTitle}>Second factor</div>
        {state.required && !state.enrolled && (
          <p className={styles.settingsHint}>Owners and admins sign in with their password and a second factor.</p>
        )}
        <div className={own.row}>
          <div>
            <span className={styles.tablePrimary}>Authenticator app</span>
            <span className={styles.tableSecondary}>{hasTotp ? 'On' : 'Off'}</span>
          </div>
          <div className={own.actions}>
            {hasTotp
              ? <Button variant="secondary" onClick={() => setDialog('remove')}>Remove</Button>
              : <Button variant="secondary" onClick={() => setDialog('totp')}>Set up</Button>}
          </div>
        </div>
        <div className={own.row}>
          <div>
            <span className={styles.tablePrimary}>Passkeys</span>
            <span className={styles.tableSecondary}>
              {hasPasskey ? 'On' : 'None'}{!passkeysSupported() && '. Open inbox2 in a browser to manage passkeys.'}
            </span>
          </div>
          {passkeysSupported() && (
            <div className={own.actions}>
              <Button variant="secondary" onClick={() => setDialog('passkeys')}>Manage passkeys</Button>
            </div>
          )}
        </div>
        {state.enrolled && (
          <div className={own.row}>
            <div>
              <span className={styles.tablePrimary}>Recovery codes</span>
              <span className={styles.tableSecondary}>{state.recovery_codes_remaining} left</span>
            </div>
            <div className={own.actions}>
              <Button variant="secondary" onClick={() => setDialog('newCodes')}>Create new recovery codes</Button>
            </div>
          </div>
        )}
        {error && !dialog && (
          <div className={styles.dotNotice} role="alert">
            <span className={styles.dotNoticeDot} />
            <span className={styles.dotNoticeText}>{error}</span>
          </div>
        )}
      </div>

      <div className={styles.settingsSection}>
        <div className={styles.settingsSectionTitle}>Active sessions</div>
        {sessions.length === 0 ? (
          <p>No active sessions</p>
        ) : (
          sessions.map((s, i) => (
            <div key={i} className={styles.settingsField}>
              <label>{s.user_agent || 'Unknown device'}</label>
              <input value={`${s.ip_address} · Last active: ${new Date(s.last_active_at).toLocaleString()}`} disabled />
            </div>
          ))
        )}
        <Button className={styles.settingsButton} onClick={handleSignOutAll}>
          Sign out all other sessions
        </Button>
      </div>

      <div className={styles.settingsSection}>
        <div className={styles.settingsSectionTitle}>Sign-in and security activity</div>
        <SecurityActivity />
      </div>

      <MgmtModal open={dialog === 'totp'} onClose={close} width={440}>
        <h2 className={modal.modalTitle}>Set up an authenticator app</h2>
        {dialog === 'totp' && <TotpSetup onDone={totpDone} />}
      </MgmtModal>

      <MgmtModal open={dialog === 'remove'} onClose={busy ? undefined : close} onSubmit={removeTotp} width={440}>
        <h2 className={modal.modalTitle}>Remove the authenticator app?</h2>
        <p className={modal.modalSub}>Its codes stop working for sign-in.</p>
        <div className={factor.form}>
          <MgmtField label="Password" type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" />
          <MgmtField label="Code from the app" type="text" value={code} onChange={(e) => setCode(e.target.value)} inputMode="numeric" autoComplete="one-time-code" />
          {error && <p className={factor.notice} role="alert"><span className={factor.dot} />{error}</p>}
          <div className={factor.row}>
            <MgmtButton variant="glass" onClick={close} disabled={busy}>Cancel</MgmtButton>
            <MgmtButton variant="danger" onClick={removeTotp} disabled={busy || !password || !code}>Remove</MgmtButton>
          </div>
        </div>
      </MgmtModal>

      <MgmtConfirm
        open={dialog === 'newCodes'}
        title="Create new recovery codes?"
        message="Your old recovery codes stop working."
        confirmLabel="Create codes"
        busy={busy}
        onConfirm={createCodes}
        onClose={close}
      />

      {/* No way out but the confirm: the codes are shown once. */}
      <MgmtModal open={!!codes} width={440}>
        <h2 className={modal.modalTitle}>Save your recovery codes</h2>
        {codes && <RecoveryCodes codes={codes} onDone={() => setCodes(null)} />}
      </MgmtModal>

      {/* The passkey list shows the server's message when the last factor may not go. */}
      {dialog === 'passkeys' && <PasskeysModal onClose={() => { close(); refreshAccount(); }} />}
    </>
  );
}
