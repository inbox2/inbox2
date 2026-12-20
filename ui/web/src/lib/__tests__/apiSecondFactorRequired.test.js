// @vitest-environment jsdom
import { describe, it, expect, vi, beforeEach, afterEach } from 'vitest';

// A 403 `second_factor_required` is the gate asking for a code or a first
// factor. It raises its own event and leaves the session alone: a 401 is the
// only thing that signs a person out.

vi.mock('../tauri', () => ({ isTauri: () => false }));
vi.mock('../secretStore', () => ({ getSecret: vi.fn(() => Promise.resolve(null)), setSecret: vi.fn(), clearSecret: vi.fn() }));

const { default: api, SESSION_EXPIRED_EVENT } = await import('../api');
const { SECOND_FACTOR_REQUIRED_EVENT, SECOND_FACTOR_REQUIRED } = await import('../secondFactorRequired');

const answer = (status, body) => vi.fn(() => Promise.resolve({ ok: false, status, text: () => Promise.resolve(JSON.stringify(body)) }));
const refusal = { errors: [{ message: 'Confirm your second factor to continue.' }], status: 403, code: 'second_factor_required' };

let expired, required;
beforeEach(() => {
  expired = vi.fn();
  required = vi.fn();
  window.addEventListener(SESSION_EXPIRED_EVENT, expired);
  window.addEventListener(SECOND_FACTOR_REQUIRED_EVENT, required);
  api.token = 'session-token';
});
afterEach(() => {
  window.removeEventListener(SESSION_EXPIRED_EVENT, expired);
  window.removeEventListener(SECOND_FACTOR_REQUIRED_EVENT, required);
  vi.unstubAllGlobals();
});

describe('403 second_factor_required', () => {
  it('raises the second-factor event, keeps the token and does not sign out', async () => {
    vi.stubGlobal('fetch', answer(403, refusal));
    await expect(api.get('/orgs/org_orchard/members')).rejects.toMatchObject({ status: 403, code: SECOND_FACTOR_REQUIRED });
    expect(required).toHaveBeenCalledTimes(1);
    expect(expired).not.toHaveBeenCalled();
    expect(api.token).toBe('session-token');
  });

  it('stays quiet for the calls that settle it, so the handler cannot loop', async () => {
    vi.stubGlobal('fetch', answer(403, refusal));
    await expect(api.secondFactor()).rejects.toMatchObject({ status: 403 });
    await expect(api.verifySecondFactor({ code: '123456' }, 'pending-token')).rejects.toMatchObject({ status: 403 });
    expect(required).not.toHaveBeenCalled();
  });

  it('sends the pending token of a sign-in as the bearer, and an ordinary 403 raises nothing', async () => {
    const fetch = answer(403, { errors: [{ message: 'Forbidden' }], status: 403 });
    vi.stubGlobal('fetch', fetch);
    await expect(api.verifySecondFactor({ code: '123456' }, 'pending-token')).rejects.toMatchObject({ status: 403 });
    expect(fetch.mock.calls[0][1].headers.Authorization).toBe('Bearer pending-token');
    await expect(api.get('/account')).rejects.toMatchObject({ status: 403 });
    expect(required).not.toHaveBeenCalled();
    expect(api.token).toBe('session-token');
  });
});
