import ExternalLink from '../ExternalLink'
import { PRIVACY_URL, GOOGLE_USER_DATA_POLICY_URL } from '../../lib/legalLinks'
import styles from './GoogleSignIn.module.css'

/**
 * Google's own sign-in button (Sign in with Google branding guidelines): the
 * standard G on a neutral button, with the exact wording. The colours and the
 * mark are Google's and stay fixed in every theme.
 */
export function GoogleSignInButton({ onClick, disabled }) {
  return (
    <button type="button" className={styles.button} onClick={onClick} disabled={disabled}>
      <svg className={styles.mark} viewBox="0 0 48 48" aria-hidden="true">
        <path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z" />
        <path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z" />
        <path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z" />
        <path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z" />
      </svg>
      Continue with Google
    </button>
  )
}

/**
 * What a person reads before Google's consent screen opens: what inbox2 reads
 * and changes, what stays on the device, what reaches inbox2's servers. The
 * Limited Use sentence is Google's wording and must stay word for word.
 */
export default function GoogleDisclosure({ onContinue, onBack, error }) {
  return (
    <div className={styles.disclosure}>
      <h2 className={styles.title}>Connect your Google account</h2>
      {error && <p className={styles.error} role="alert">{error}</p>}
      <p className={styles.text}>
        You let inbox2 read and change your mail, your calendar events and your calendars. Your
        mail stays on this device.
      </p>
      <p className={styles.text}>
        inbox2&apos;s servers receive your Gmail address, so new mail reaches you at once. Your
        Google sign-in tokens pass through them when Google issues or renews them. They also
        receive the start and end of your busy times, and sender addresses for sender pictures. On
        iPhone they receive the sender, subject and first line of each new message for the
        lock-screen card. When you load pictures in a message, the picture addresses pass through
        inbox2&apos;s servers.
      </p>
      <p className={styles.text}>
        inbox2&apos;s use and transfer of information received from Google APIs to any other app
        will adhere to the{' '}
        <ExternalLink href={GOOGLE_USER_DATA_POLICY_URL} className={styles.link}>Google API Services User Data Policy</ExternalLink>,
        including the Limited Use requirements.
      </p>
      <p className={styles.text}>
        <ExternalLink href={PRIVACY_URL} className={styles.link}>Privacy policy</ExternalLink>
      </p>
      <div className={styles.actions}>
        <GoogleSignInButton onClick={onContinue} />
        <button type="button" className={styles.back} onClick={onBack}>Back</button>
      </div>
    </div>
  )
}
