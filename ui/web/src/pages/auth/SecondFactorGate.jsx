import { useState } from 'react';
import { ManagementLayout, MgmtAuthCard, MgmtButton, MgmtField } from '../../components/management';
import Icon from '../../components/Icon';
import SecondFactorCode from '../../components/SecondFactor/SecondFactorCode';
import TotpSetup from '../../components/SecondFactor/TotpSetup';
import RecoveryCodes from '../../components/SecondFactor/RecoveryCodes';
import factor from '../../components/SecondFactor/SecondFactor.module.css';
import { passkeysSupported, createPasskey, isPasskeyCancel } from '../../lib/passkeys';
import log from '../../lib/log';
import styles from './authManagement.module.css';

/* Shown in place of the app while the session owes its second factor (AuthProvider):
 *   verify — the person has a factor and this session has not shown it yet
 *   setup  — an owner or admin with no factor: authenticator app or passkey,
 *            then the recovery codes, once.
 * Signing out stays possible in both. */
export default function SecondFactorGate({ mode, totp = true, onVerify, onPasskey, onEnrolled, onDone, onSignOut }) {
  const [step, setStep] = useState('choose'); // setup: 'choose' | 'totp' | 'codes'
  const [codes, setCodes] = useState([]);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  // A passkey needs the password unless the sign-in is fresh (null = not asked).
  const [password, setPassword] = useState(null);

  // The first factor is in place: hold this screen until the codes are saved.
  const enrolled = (result) => {
    if (!result?.recovery_codes?.length) { onDone(); return; }
    onEnrolled?.();
    setCodes(result.recovery_codes);
    setStep('codes');
  };

  const addPasskey = async () => {
    if (busy) return;
    setBusy(true);
    setError('');
    try {
      enrolled(await createPasskey('', password || undefined));
    } catch (e) {
      if (e?.status === 401) {
        if (password === null) setPassword('');
        else setError('That password is not right.');
      } else if (!isPasskeyCancel(e)) {
        log.warn('Auth', `second-factor passkey failed: ${e?.message || e}`);
        setError(e?.name === 'InvalidStateError' ? 'This device already has a passkey for your account.' : (e?.message || "Couldn't add the passkey."));
      }
    } finally {
      setBusy(false);
    }
  };

  const signOut = <button type="button" className={styles.textBtn} onClick={onSignOut}>Sign out</button>;

  if (mode === 'verify') {
    return (
      <ManagementLayout centered brand={false}>
        <MgmtAuthCard title="Confirm your sign-in" footer={signOut}>
          <SecondFactorCode onVerify={onVerify} onPasskey={passkeysSupported() ? onPasskey : undefined} totp={totp} />
        </MgmtAuthCard>
      </ManagementLayout>
    );
  }

  return (
    <ManagementLayout centered brand={false}>
      <MgmtAuthCard
        title={step === 'codes' ? 'Save your recovery codes' : 'Set up a second factor'}
        subtitle={step === 'choose' ? 'Owners and admins sign in with their password and a second factor.' : undefined}
        footer={step === 'codes' ? undefined : signOut}
      >
        {step === 'choose' && (
          <div className={factor.form}>
            <MgmtButton variant="primary" block onClick={() => { setError(''); setStep('totp'); }} disabled={busy}>
              <Icon name="lock" size={14} /> Use an authenticator app
            </MgmtButton>
            {passkeysSupported() && (
              <>
                {password !== null && (
                  <MgmtField
                    label="Enter your password to add a passkey"
                    type="password"
                    value={password}
                    onChange={(e) => setPassword(e.target.value)}
                    onKeyDown={(e) => { if (e.key === 'Enter' && password) addPasskey(); }}
                    autoComplete="current-password"
                    autoFocus
                  />
                )}
                <MgmtButton variant="glass" block onClick={addPasskey} disabled={busy || password === ''}>
                  <Icon name="key" size={14} /> {busy ? 'Waiting for your device…' : 'Use a passkey'}
                </MgmtButton>
              </>
            )}
            {error && <p className={factor.notice} role="alert"><span className={factor.dot} />{error}</p>}
          </div>
        )}
        {step === 'totp' && <TotpSetup onDone={enrolled} onCancel={() => setStep('choose')} />}
        {step === 'codes' && <RecoveryCodes codes={codes} onDone={onDone} />}
      </MgmtAuthCard>
    </ManagementLayout>
  );
}
