// The shortest new password the server takes (signup, invite, reset, change).
// Signing in has no such rule: older, shorter passwords still work there.
export const PASSWORD_MIN_LENGTH = 12;
export const PASSWORD_HINT = `At least ${PASSWORD_MIN_LENGTH} characters`;
