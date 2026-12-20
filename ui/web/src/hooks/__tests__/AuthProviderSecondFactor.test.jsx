// @vitest-environment jsdom
//
// The second factor in the provider: the code step of a password sign-in, the
// setup screen an owner or admin gets in place of the app, and the 403
// `second_factor_required` that shows a screen and never signs the person out.
import { describe, it, expect, vi, beforeEach } from 'vitest';
import { createElement, useContext, act } from 'react';
import { createRoot } from 'react-dom/client';

const api = {
  ready: Promise.resolve(null),
  token: 'stored-token',
  getAccount: vi.fn(),
  patch: vi.fn(() => Promise.resolve({})),
  setToken: vi.fn(),
  login: vi.fn(),
  logout: vi.fn(() => Promise.resolve()),
  secondFactor: vi.fn(),
  verifySecondFactor: vi.fn(),
  totpEnroll: vi.fn(),
  totpVerify: vi.fn(),
};
vi.mock('../../lib/api', () => ({
  default: api,
  CLOUD_AUTH_TOKEN: 'cloud_auth_token',
  SESSION_EXPIRED_EVENT: 'inbox2:session-expired',
  TOKEN_ADOPTED_EVENT: 'inbox2:token-adopted',
}));
vi.mock('../../lib/secretStore', () => ({ getSecret: vi.fn(() => Promise.resolve(null)) }));
vi.mock('../../lib/pushSync', () => ({ default: { onForceLogout: vi.fn(), ensureSessionListener: vi.fn(), _dropChannel: vi.fn() } }));
vi.mock('../../lib/orgLiveMail', () => ({ default: { reset: vi.fn(), syncOrgs: vi.fn(), onDomainChanged: vi.fn(() => () => {}) } }));
vi.mock('../../lib/mxMirror', () => ({ default: { reset: vi.fn(), watch: vi.fn() } }));
vi.mock('../../lib/cable', () => ({ pauseCable: vi.fn(), resumeCable: vi.fn() }));
vi.mock('../../stores/sealedStore', () => ({ default: { getState: () => ({ clear: vi.fn() }) } }));
vi.mock('../../lib/disk/engine/conversions', () => ({ clearAllConversions: vi.fn() }));
vi.mock('../../lib/diskFinder', () => ({ diskFinder: { signOut: vi.fn(() => Promise.resolve()) } }));
vi.mock('../../lib/tauri', async (original) => ({ ...(await original()), isTauri: () => false }));
vi.mock('../../lib/log', () => ({ default: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() } }));

const { default: AuthProvider, AuthContext } = await import('../AuthProvider');

globalThis.IS_REACT_ACT_ENVIRONMENT = true;
const factor = (over = {}) => ({ enrolled: false, methods: [], required: false, satisfied: false, recovery_codes_remaining: 0, ...over });
const account = (second_factor) => ({ account: { id: 'usr_me', username: 'me', second_factor }, organizations: [] });
const CODES = Array.from({ length: 10 }, (_, i) => `orchard-${i}`);
const roots = [];

async function renderAuth() {
  const ref = { current: null };
  const Probe = () => { ref.current = useContext(AuthContext); return createElement('div', { id: 'app' }, 'the app'); };
  const host = document.createElement('div');
  document.body.appendChild(host);
  const root = createRoot(host);
  roots.push(root);
  await act(async () => { root.render(createElement(AuthProvider, null, createElement(Probe))); });
  return ref;
}
// The gate is a lazy chunk: give it a few turns to load and paint.
// Waits until the page stops changing: a fixed pause failed once on a loaded machine.
const settle = () => act(async () => {
  let last = null;
  for (let i = 0; i < 40; i += 1) {
    await new Promise((r) => setTimeout(r, 50));
    if (document.body.innerHTML === last) return;
    last = document.body.innerHTML;
  }
});
const app = () => document.getElementById('app');
const heading = () => document.querySelector('h1')?.textContent;
const button = (label) => [...document.querySelectorAll('button')].find((b) => b.textContent.trim() === label);
const click = (el) => act(async () => { el.click(); });
const type = (value) => act(() => {
  const input = document.querySelector('input:not([type="checkbox"])');
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
  input.dispatchEvent(new Event('input', { bubbles: true }));
});

beforeEach(async () => {
  await act(async () => { roots.splice(0).forEach((r) => r.unmount()); });
  vi.clearAllMocks();
  document.body.innerHTML = '';
  localStorage.clear();
  api.token = 'stored-token';
  api.getAccount.mockResolvedValue(account(factor({ satisfied: true })));
});

describe('sign-in second step', () => {
  const pending = { requires_2fa: true, requires_passkey: false, user_id: 'usr_me', second_factor_token: 'pending-token' };

  it('a password sign-in that owes a code stores nothing, then the code makes the pending token the session', async () => {
    api.getAccount.mockRejectedValueOnce(Object.assign(new Error('Unauthorized'), { status: 401 }));
    const auth = await renderAuth();
    api.login.mockResolvedValue(pending);
    let result;
    await act(async () => { result = await auth.current.login('me', 'lantern-pass'); });
    expect(result).toEqual({ secondFactor: true });
    expect(api.setToken).not.toHaveBeenCalledWith('pending-token');
    expect(auth.current.user).toBe(null);

    api.verifySecondFactor.mockResolvedValue({});
    await act(async () => { await auth.current.verifySecondFactor({ code: '123456' }); });
    expect(api.verifySecondFactor).toHaveBeenCalledWith({ code: '123456' }, 'pending-token');
    expect(api.setToken).toHaveBeenCalledWith('pending-token');
    expect(auth.current.user.username).toBe('me');
  });

  it('takes a recovery code the same way', async () => {
    const auth = await renderAuth();
    api.login.mockResolvedValue(pending);
    await act(async () => { await auth.current.login('me', 'lantern-pass'); });
    api.verifySecondFactor.mockResolvedValue({});
    await act(async () => { await auth.current.verifySecondFactor({ recovery_code: 'orchard-1' }); });
    expect(api.verifySecondFactor).toHaveBeenCalledWith({ recovery_code: 'orchard-1' }, 'pending-token');
    expect(api.setToken).toHaveBeenCalledWith('pending-token');
  });

  it('a wrong code rejects and leaves the person signed out, with the pending token still good for the next try', async () => {
    api.getAccount.mockRejectedValueOnce(Object.assign(new Error('Unauthorized'), { status: 401 }));
    const auth = await renderAuth();
    api.login.mockResolvedValue(pending);
    await act(async () => { await auth.current.login('me', 'lantern-pass'); });
    vi.clearAllMocks();
    api.verifySecondFactor.mockRejectedValueOnce(Object.assign(new Error('Invalid code'), { status: 422 }));
    await act(async () => { await expect(auth.current.verifySecondFactor({ code: '000000' })).rejects.toThrow('Invalid code'); });
    expect(api.setToken).not.toHaveBeenCalled();
    expect(auth.current.user).toBe(null);
    api.verifySecondFactor.mockResolvedValue({});
    await act(async () => { await auth.current.verifySecondFactor({ code: '123456' }); });
    expect(api.verifySecondFactor).toHaveBeenLastCalledWith({ code: '123456' }, 'pending-token');
  });
});

describe('required setup', () => {
  it('is not shown when no factor is required, or when the session has one', async () => {
    api.getAccount.mockResolvedValue(account(factor({ required: false })));
    await renderAuth();
    await settle();
    expect(app()).not.toBe(null);

    await act(async () => { roots.splice(0).forEach((r) => r.unmount()); });
    document.body.innerHTML = '';
    localStorage.clear();
    // Google, Microsoft and SSO sign-ins come back as satisfied with nothing enrolled.
    api.getAccount.mockResolvedValue(account(factor({ required: true, satisfied: true })));
    await renderAuth();
    await settle();
    expect(app()).not.toBe(null);
  });

  it('replaces the app for an owner or admin with no factor, and holds the recovery codes until they are saved', async () => {
    api.getAccount.mockResolvedValue(account(factor({ required: true })));
    await renderAuth();
    await settle();
    expect(app()).toBe(null);
    expect(heading()).toBe('Set up a second factor');
    expect(button('Sign out')).toBeDefined();

    api.totpEnroll.mockResolvedValue({ secret: 'JBSWY3DPEHPK3PXP', provisioning_uri: 'otpauth://totp/x', qr_svg: '<svg xmlns="http://www.w3.org/2000/svg"/>' });
    await click(button('Use an authenticator app'));
    expect(document.body.textContent).toContain('JBSWY3DPEHPK3PXP');
    expect(document.querySelector('img[alt^="QR code"]').getAttribute('src')).toMatch(/^data:image\/svg\+xml/);

    api.totpVerify.mockResolvedValue({ enabled: true, recovery_codes: CODES, second_factor: factor({ enrolled: true, methods: ['totp'], required: true, satisfied: true }) });
    type('123456');
    await click(button('Turn on'));
    expect(api.totpVerify).toHaveBeenCalledWith('123456');
    expect(heading()).toBe('Save your recovery codes');
    expect(document.querySelectorAll('li')).toHaveLength(10);
    expect(button('Continue').disabled).toBe(true);
    expect(app()).toBe(null);

    api.getAccount.mockResolvedValue(account(factor({ enrolled: true, methods: ['totp'], required: true, satisfied: true, recovery_codes_remaining: 10 })));
    await click(document.querySelector('input[type="checkbox"]'));
    await click(button('Continue'));
    await settle();
    expect(app()).not.toBe(null);
  });

  it('keeps Sign out working on the setup screen', async () => {
    api.getAccount.mockResolvedValue(account(factor({ required: true })));
    const auth = await renderAuth();
    await settle();
    await click(button('Sign out'));
    await settle();
    expect(api.logout).toHaveBeenCalled();
    expect(auth.current.user).toBe(null);
    expect(app()).not.toBe(null); // the routes take over (the login page)
  });
});

describe('403 second_factor_required', () => {
  const raise = () => act(async () => {
    window.dispatchEvent(new CustomEvent('inbox2:second-factor-required'));
    await new Promise((r) => setTimeout(r, 60));
  });

  it('asks for the code in place of the app and does not sign the person out', async () => {
    const auth = await renderAuth();
    api.secondFactor.mockResolvedValue({ second_factor: factor({ enrolled: true, methods: ['totp'], required: true }) });
    await raise();
    await raise(); // a second refusal while the screen is up asks nothing more
    expect(api.secondFactor).toHaveBeenCalledTimes(1);
    expect(heading()).toBe('Confirm your sign-in');
    expect(app()).toBe(null);
    expect(api.setToken).not.toHaveBeenCalled();
    expect(document.querySelector('[role="alertdialog"]')).toBe(null);
    expect(auth.current.user.username).toBe('me');

    api.verifySecondFactor.mockResolvedValue({});
    type('123456');
    await click(button('Continue'));
    await settle();
    expect(api.verifySecondFactor).toHaveBeenCalledWith({ code: '123456' }, undefined);
    expect(app()).not.toBe(null);
  });

  it('shows the setup screen when the account has no factor yet', async () => {
    await renderAuth();
    api.secondFactor.mockResolvedValue({ second_factor: factor({ required: true }) });
    await raise();
    expect(heading()).toBe('Set up a second factor');
    expect(api.setToken).not.toHaveBeenCalled();
  });

  it('keeps a stored session whose first request is refused this way', async () => {
    api.getAccount.mockRejectedValue(Object.assign(new Error('Confirm your second factor to continue.'), { status: 403, code: 'second_factor_required' }));
    await renderAuth();
    expect(api.setToken).not.toHaveBeenCalled();
  });
});
