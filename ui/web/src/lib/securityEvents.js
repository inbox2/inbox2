// Sign-in and security activity: the label for each kind the server records
// (api/app/models/security_event.rb KINDS; the test reads that file, so a new
// kind without a label fails there).
export const SECURITY_EVENT_LABELS = {
  sign_in: 'Signed in',
  sign_in_failed: 'Sign-in failed',
  sign_out: 'Signed out',
  password_changed: 'Password changed',
  password_reset: 'Password reset',
  second_factor_enrolled: 'Second factor set up',
  second_factor_verified: 'Second factor confirmed',
  second_factor_failed: 'Second factor failed',
  second_factor_removed: 'Second factor removed',
  second_factor_reset: 'Second factor reset by an owner',
  api_key_created: 'API key created',
  api_key_revoked: 'API key revoked',
  device_linked: 'Device linked',
  mail_client_password_created: 'Mail client password created',
  account_deleted: 'Account deleted',
  owner_changed: 'Owner changed',
  role_changed: 'Role changed',
  oauth_connected: 'Account connected',
  oauth_disconnected: 'Account disconnected',
};

export const securityEventLabel = (kind) => SECURITY_EVENT_LABELS[kind] || kind;

// "Chrome on macOS" from a user agent. Order matters: Edge and Opera carry
// "Chrome", Chrome carries "Safari", iPhones carry "Mac OS X".
// ponytail: a short list of patterns; anything else shows as "Unknown device".
const APPS = [
  [/inbox2|tauri/i, 'inbox2 app'], [/Edg\//, 'Edge'], [/OPR\//, 'Opera'], [/Firefox\//, 'Firefox'],
  [/Chrome\//, 'Chrome'], [/Safari\//, 'Safari'], [/okhttp/i, 'Android app'], [/CFNetwork|Darwin/, 'Apple app'],
];
const SYSTEMS = [
  [/iPhone/, 'iPhone'], [/iPad/, 'iPad'], [/Android/, 'Android'], [/Windows/, 'Windows'],
  [/Mac OS X|Macintosh|Darwin/, 'macOS'], [/Linux/, 'Linux'],
];
export function deviceText(userAgent) {
  const ua = userAgent || '';
  const app = APPS.find(([re]) => re.test(ua))?.[1];
  const system = SYSTEMS.find(([re]) => re.test(ua))?.[1];
  if (app && system) return `${app} on ${system}`;
  return app || system || 'Unknown device';
}
