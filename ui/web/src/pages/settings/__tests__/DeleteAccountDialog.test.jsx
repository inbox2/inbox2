// @vitest-environment jsdom
//
// Deleting the account: the password goes in the body, a provider sign-in sends
// none, and the server's refusals are shown as they come.
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import { createElement, act } from 'react';
import { createRoot } from 'react-dom/client';

const request = vi.fn();
vi.mock('../../../lib/api', () => ({ default: { request: (...a) => request(...a) } }));

import DeleteAccountDialog from '../DeleteAccountDialog';

globalThis.IS_REACT_ACT_ENVIRONMENT = true;

let root, host, onDeleted, onSignInAgain;
const button = (label) => [...document.querySelectorAll('button')].find(b => b.textContent === label);
const click = (el) => act(async () => { el.click(); });
const refusal = (message, code) => Object.assign(new Error(message), { data: { errors: [{ message, code }] } });

function type(value) {
  const input = document.querySelector('input[type="password"]');
  act(() => {
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(input, value);
    input.dispatchEvent(new Event('input', { bubbles: true }));
  });
}

beforeEach(() => {
  host = document.createElement('div');
  document.body.appendChild(host);
  root = createRoot(host);
  onDeleted = vi.fn();
  onSignInAgain = vi.fn();
  request.mockReset();
  act(() => root.render(createElement(DeleteAccountDialog, { onDeleted, onSignInAgain, onCancel: () => {} })));
});

afterEach(() => {
  act(() => root.unmount());
  host.remove();
});

describe('DeleteAccountDialog', () => {
  it('sends the password and reports the delete', async () => {
    request.mockResolvedValue(null);
    type('orchard-lantern-42');
    await click(button('Delete account'));
    expect(request).toHaveBeenCalledWith('DELETE', '/account', { current_password: 'orchard-lantern-42' });
    expect(onDeleted).toHaveBeenCalled();
  });

  it('offers "Sign in again" when a provider sign-in is too old', async () => {
    request.mockRejectedValue(refusal('Sign in again to delete your account', 'reauthentication_required'));
    await click(button('Delete account'));
    expect(request).toHaveBeenCalledWith('DELETE', '/account', null);
    expect(onDeleted).not.toHaveBeenCalled();
    expect(document.body.textContent).toContain('Sign in again to delete your account');
    await click(button('Sign in again'));
    expect(onSignInAgain).toHaveBeenCalled();
  });

  it('shows the sole-owner refusal as the server wrote it', async () => {
    request.mockRejectedValue(refusal('Shipyard has no other owner. Make someone else an owner first.', 'sole_owner'));
    type('orchard-lantern-42');
    await click(button('Delete account'));
    expect(document.body.textContent).toContain('Shipyard has no other owner. Make someone else an owner first.');
    expect(button('Sign in again')).toBeUndefined();
    expect(onDeleted).not.toHaveBeenCalled();
  });
});
