import log from './log';

// Managing the calendars of a Google account on the desktop (the engine's
// `calendar_*` commands). The sidebar offers none of this for another account.

export const TASK = {
  CREATE: 'create', SUBSCRIBE: 'subscribe', RENAME: 'rename', COLOUR: 'colour', DELETE: 'delete',
};

/** A failed engine call as `{ message, reconnect }`. The engine's errors are strings. */
export function manageError(e) {
  const text = String(e?.message || e);
  // A grant from before calendar management existed: only a reconnect fixes it.
  return text.startsWith('insufficient_scope:')
    ? { message: 'Reconnect this Google account to manage its calendars.', reconnect: true }
    : { message: text, reconnect: false };
}

/** Runs one provider call; resolves to null, or to the error to show. */
export async function runCalendar(call) {
  try {
    await call(await import('./providers'));
    return null;
  } catch (e) {
    log.warn('Calendar', `calendar change failed: ${e?.message || e}`);
    return manageError(e);
  }
}
