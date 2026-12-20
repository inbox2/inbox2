// The server's code on a 403 from the second-factor gate: the session is fine,
// it owes a code or a first factor. api.js raises the event, AuthProvider
// listens and shows the right screen. It is never a sign-out.
export const SECOND_FACTOR_REQUIRED = 'second_factor_required';
export const SECOND_FACTOR_REQUIRED_EVENT = 'inbox2:second-factor-required';
