import { describe, it, expect } from 'vitest';
import { looksLikeNewsletter, isPending, UNSUB_STATUS } from '../unsubscribe';

describe('unsubscribe', () => {
  it('offers the action only on mail with an unsubscribe footer', () => {
    expect(looksLikeNewsletter('<a href="https://orchard.test/u">Unsubscribe</a>')).toBe(true);
    expect(looksLikeNewsletter('Wil je deze mails niet meer? Uitschrijven kan hier.')).toBe(true);
    expect(looksLikeNewsletter('See you at the shipyard tomorrow.')).toBe(false);
    expect(looksLikeNewsletter(null)).toBe(false);
  });

  it('counts a subscription as finished once it stops changing', () => {
    expect(isPending(UNSUB_STATUS.QUEUED)).toBe(true);
    expect(isPending(UNSUB_STATUS.WORKING)).toBe(true);
    for (const s of [UNSUB_STATUS.DONE, UNSUB_STATUS.MANUAL, UNSUB_STATUS.FAILED, UNSUB_STATUS.SKIPPED]) {
      expect(isPending(s)).toBe(false);
    }
  });
});
